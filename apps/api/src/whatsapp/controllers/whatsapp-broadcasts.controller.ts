import {
  Controller,
  Get,
  Post,
  Param,
  ParseUUIDPipe,
  Body,
  Res,
  HttpStatus,
  UseGuards,
  Logger,
  Put,
  ForbiddenException,
  BadRequestException,
} from '@nestjs/common';
import type { Response } from 'express';
import { RequiresEntitlement } from '../../subscription/guards/entitlement.guard';
import { SupabaseAuthGuard } from '../../auth/guards/supabase-auth.guard';
import { CurrentAccount } from '../../auth/decorators/current-account.decorator';
import { RequireRole } from '../../auth/decorators/require-role.decorator';
import type { SupabaseAccountContext } from '../../auth/types/account-context.type';
import { PrismaService } from '../../prisma/prisma.service';
import {
  DashboardBroadcastService,
  type AudienceConfig,
  type VariableMapping,
} from '../services/dashboard-broadcast.service';
import { BroadcastScheduleService } from '../queues/broadcast-schedule.service';
import { BroadcastApprovalService } from '../services/broadcast-approval.service';
import {
  canApproveCampaigns,
  canCreateCampaigns,
  loadCapabilities,
} from '../../account/capabilities.util';
import type {
  ApprovalMode,
  CampaignPolicy,
} from '../services/dashboard-broadcast.service';

import {
  DEFAULT_MESSAGE_RATE_MINOR,
  OBJECTIVES,
  cleanMinor,
  cleanObjective,
} from '../services/campaign-preflight.util';

const APPROVAL_MODES: ApprovalMode[] = ['off', 'agents', 'everyone'];
const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function policyJson(p: CampaignPolicy) {
  return {
    approval_mode: p.mode,
    approval_above_recipients: p.approvalAboveRecipients,
    max_recipients: p.maxRecipients,
    message_rate_minor: p.messageRateMinor ?? DEFAULT_MESSAGE_RATE_MINOR,
    message_rate_is_default: p.messageRateMinor == null,
    rate_currency: p.rateCurrency,
    max_spend_minor: p.maxSpendMinor,
  };
}

/**
 * Dashboard broadcast endpoints (the New Broadcast wizard):
 * - POST /whatsapp/broadcasts     → resolve audience, create broadcast +
 *   recipients, queue background delivery; returns 202 immediately
 * - GET  /whatsapp/broadcasts/:id → status + counts, polled by the
 *   wizard's progress bar (refresh-safe: counts live in the DB)
 *
 * Distinct from POST /whatsapp/broadcast (singular), the legacy
 * synchronous phone-list fan-out kept for API compatibility.
 */
@Controller('whatsapp')
@UseGuards(SupabaseAuthGuard)
export class WhatsappBroadcastsController {
  private readonly logger = new Logger(WhatsappBroadcastsController.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly broadcasts: DashboardBroadcastService,
    private readonly schedule: BroadcastScheduleService,
    private readonly approvals: BroadcastApprovalService,
  ) {}

  /**
   * The C2.0 permission matrix (migration 114): campaigns are created by
   * Management or a granted Campaign Manager — agents NOT by default — and
   * approved by Management or a granted approver. Labels never grant
   * access; this check does.
   */
  private async assertCan(
    what: 'create' | 'approve',
    account: SupabaseAccountContext,
  ): Promise<void> {
    const caps = await loadCapabilities(
      this.prisma,
      account.accountId,
      account.userId,
    );
    const ok =
      what === 'create'
        ? canCreateCampaigns(account.role, caps)
        : canApproveCampaigns(account.role, caps);
    if (!ok) {
      throw new ForbiddenException({
        error:
          what === 'create'
            ? 'Creating campaigns needs the Campaign Manager permission. Ask an admin to grant it.'
            : 'Approving campaigns needs an admin or the Campaign approver permission.',
        code: 'missing_capability',
      });
    }
  }

  // ---- Campaign approval (migration 112) --------------------------------
  // Under `broadcast-approvals/` rather than `broadcasts/...` so a static
  // segment can never be captured by `broadcasts/:id`.

  /** GET /whatsapp/broadcast-approvals/policy — any member may read it. */
  @Get('broadcast-approvals/policy')
  async getPolicy(@CurrentAccount() account: SupabaseAccountContext) {
    return policyJson(await this.approvals.getPolicy(account.accountId));
  }

  /**
   * PUT /whatsapp/broadcast-approvals/policy — admin+.
   * { approval_mode, approval_above_recipients?, max_recipients? }
   * A limit sent as null clears it; one left out keeps its value.
   */
  @Put('broadcast-approvals/policy')
  @RequireRole('admin')
  async setPolicy(
    @CurrentAccount() account: SupabaseAccountContext,
    @Body()
    body: {
      approval_mode?: string;
      approval_above_recipients?: unknown;
      max_recipients?: unknown;
      message_rate_minor?: unknown;
      rate_currency?: unknown;
      max_spend_minor?: unknown;
    },
    @Res() res: Response,
  ) {
    const current = await this.approvals.getPolicy(account.accountId);
    const mode = (body?.approval_mode ?? current.mode) as ApprovalMode;
    if (!APPROVAL_MODES.includes(mode)) {
      return res
        .status(HttpStatus.BAD_REQUEST)
        .json({ error: "approval_mode must be 'off', 'agents' or 'everyone'" });
    }
    const limit = (v: unknown, keep: number | null): number | null | 'bad' => {
      if (v === undefined) return keep;
      if (v === null || v === '') return null;
      const n = Number(v);
      return Number.isInteger(n) && n >= 1 && n <= 10_000_000 ? n : 'bad';
    };
    const above = limit(
      body?.approval_above_recipients,
      current.approvalAboveRecipients,
    );
    const max = limit(body?.max_recipients, current.maxRecipients);
    if (above === 'bad' || max === 'bad') {
      return res.status(HttpStatus.BAD_REQUEST).json({
        error: 'Limits must be whole numbers of at least 1, or empty.',
      });
    }
    const money = (v: unknown, keep: number | null) =>
      v === undefined ? keep : cleanMinor(v);
    const rate = money(body?.message_rate_minor, current.messageRateMinor);
    const maxSpend = money(body?.max_spend_minor, current.maxSpendMinor);
    if (rate === 'bad' || maxSpend === 'bad') {
      return res.status(HttpStatus.BAD_REQUEST).json({
        error:
          'Amounts must be whole minor units (paise), at least 1, or empty.',
      });
    }
    const currency =
      body?.rate_currency === undefined
        ? current.rateCurrency
        : typeof body.rate_currency === 'string'
          ? body.rate_currency.toUpperCase()
          : '';
    if (!/^[A-Z]{3}$/.test(currency)) {
      return res
        .status(HttpStatus.BAD_REQUEST)
        .json({ error: 'rate_currency must be a 3-letter currency code.' });
    }
    const saved = await this.approvals.setPolicy(
      account.accountId,
      account.userId,
      {
        mode,
        approvalAboveRecipients: above,
        maxRecipients: max,
        messageRateMinor: rate,
        rateCurrency: currency,
        maxSpendMinor: maxSpend,
      },
    );
    return res.status(HttpStatus.OK).json(policyJson(saved));
  }

  /** GET /whatsapp/broadcast-approvals/approvers — who step 5 may ask. */
  @Get('broadcast-approvals/approvers')
  async approvers(@CurrentAccount() account: SupabaseAccountContext) {
    return {
      approvers: await this.broadcasts.approverCandidates(
        account.accountId,
        account.userId,
      ),
    };
  }

  /** GET /whatsapp/broadcast-approvals/pending — the approval queue. */
  @Get('broadcast-approvals/pending')
  async pending(@CurrentAccount() account: SupabaseAccountContext) {
    return { broadcasts: await this.approvals.listPending(account.accountId) };
  }

  /** GET /whatsapp/broadcast-approvals/:id — the decision log of one. */
  @Get('broadcast-approvals/:id')
  async approvalHistory(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('id', ParseUUIDPipe) id: string,
  ) {
    return { events: await this.approvals.history(account.accountId, id) };
  }

  /** POST /whatsapp/broadcast-approvals/:id/approve — admin+ or a
   *  campaign_approver (migration 114). */
  @Post('broadcast-approvals/:id/approve')
  @RequireRole('agent')
  async approve(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('id', ParseUUIDPipe) id: string,
  ) {
    await this.assertCan('approve', account);
    const r = await this.approvals.approve(
      account.accountId,
      account.userId,
      id,
    );
    return { id, status: r.status };
  }

  /** POST /whatsapp/broadcast-approvals/:id/reject — admin+ or a
   *  campaign_approver (migration 114). */
  @Post('broadcast-approvals/:id/reject')
  @RequireRole('agent')
  async reject(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() body: { reason?: string },
  ) {
    await this.assertCan('approve', account);
    await this.approvals.reject(
      account.accountId,
      account.userId,
      id,
      typeof body?.reason === 'string' ? body.reason : null,
    );
    return { id, status: 'rejected' };
  }

  /**
   * POST /whatsapp/broadcasts/preflight — the wizard's eligibility count,
   * cost estimate and blockers, computed exactly as POST /broadcasts
   * would and writing nothing.
   */
  @Post('broadcasts/preflight')
  @RequireRole('agent')
  async preflight(
    @CurrentAccount() account: SupabaseAccountContext,
    @Body()
    body: {
      audience?: AudienceConfig;
      template_name?: string;
      template_language?: string;
      spend_cap_minor?: unknown;
    },
  ) {
    await this.assertCan('create', account);
    const cap = cleanMinor(body?.spend_cap_minor);
    if (cap === 'bad') {
      throw new BadRequestException({
        error: 'spend_cap_minor must be a whole number of minor units.',
      });
    }
    const p = await this.broadcasts.preflight(
      account.accountId,
      account.userId,
      {
        audience: body?.audience,
        templateName: body?.template_name ?? null,
        templateLanguage: body?.template_language ?? null,
        spendCapMinor: cap,
        creatorRole: account.role,
      },
    );
    return {
      matched: p.matched,
      excluded_no_phone: p.excludedNoPhone,
      excluded_opted_out: p.excludedOptedOut,
      duplicates_removed: p.duplicatesRemoved,
      eligible: p.eligible,
      rate_minor: p.rateMinor,
      currency: p.currency,
      estimated_cost_minor: p.estimatedCostMinor,
      spend_refusal: p.spendRefusal,
      max_recipients: p.maxRecipients,
      over_max_recipients: p.overMaxRecipients,
      needs_approval: p.needsApproval,
      template_problem: p.templateProblem,
      sender: p.sender
        ? {
            phone_number_id: p.sender.phoneNumberId,
            status: p.sender.status,
            quality_rating: p.sender.qualityRating,
            messaging_limit_tier: p.sender.messagingLimitTier,
          }
        : null,
    };
  }

  @Post('broadcasts')
  @RequiresEntitlement('broadcasts')
  @RequireRole('agent')
  async create(
    @CurrentAccount() account: SupabaseAccountContext,
    @Body()
    body: {
      name?: string;
      template_name?: string;
      template_language?: string;
      audience?: AudienceConfig;
      variables?: Record<string, VariableMapping>;
      header_media_url?: string;
      header_text?: string;
      header_location?: {
        latitude: string;
        longitude: string;
        name?: string;
        address?: string;
      };
      button_params?: Record<string, string>;
      /** ISO-8601 instant. Omit to send now. */
      scheduled_at?: string | null;
      /** Migration 115 (all optional). */
      objective?: unknown;
      spend_cap_minor?: unknown;
      approver_id?: unknown;
    },
    @Res() res: Response,
  ) {
    await this.assertCan('create', account);
    const objective = cleanObjective(body?.objective);
    const spendCap = cleanMinor(body?.spend_cap_minor);
    if (objective === 'bad' || spendCap === 'bad') {
      return res.status(HttpStatus.BAD_REQUEST).json({
        error:
          objective === 'bad'
            ? `objective must be one of: ${OBJECTIVES.join(', ')}`
            : 'spend_cap_minor must be a whole number of minor units.',
      });
    }
    const approverId =
      typeof body?.approver_id === 'string' && UUID_RE.test(body.approver_id)
        ? body.approver_id
        : null;
    const scheduledAt = body?.scheduled_at ? new Date(body.scheduled_at) : null;
    const { id, totalRecipients, status } =
      await this.broadcasts.createAndQueue(account.accountId, account.userId, {
        name: body?.name ?? '',
        templateName: body?.template_name ?? '',
        templateLanguage: body?.template_language ?? null,
        audience: body?.audience as AudienceConfig,
        variables: body?.variables ?? {},
        headerMediaUrl: body?.header_media_url ?? null,
        headerText: body?.header_text ?? null,
        headerLocation: body?.header_location ?? null,
        buttonParams: body?.button_params ?? null,
        scheduledAt,
        creatorRole: account.role,
        objective,
        spendCapMinor: spendCap,
        requestedApproverId: approverId,
      });

    // 'queued' matches what was actually written: the recipients exist
    // and the orchestrator has the broadcast, but nothing has been sent.
    return res.status(HttpStatus.ACCEPTED).json({
      id,
      status,
      total_recipients: totalRecipients,
    });
  }

  /** POST /whatsapp/broadcasts/:id/cancel - only while still 'scheduled'. */
  @Post('broadcasts/:id/cancel')
  @RequireRole('agent')
  async cancel(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Res() res: Response,
  ) {
    await this.assertCan('create', account);
    const before = await this.prisma.broadcasts.findFirst({
      where: { id, account_id: account.accountId },
      select: { status: true },
    });
    const ok = await this.schedule.cancel(account.accountId, id);
    if (ok && before?.status === 'pending_approval') {
      await this.approvals.logCancelled(account.accountId, account.userId, id);
    }
    if (!ok) {
      const exists = await this.prisma.broadcasts.findFirst({
        where: { id, account_id: account.accountId },
        select: { id: true },
      });
      if (!exists) {
        return res
          .status(HttpStatus.NOT_FOUND)
          .json({ error: 'Broadcast not found.' });
      }
      return res.status(HttpStatus.CONFLICT).json({
        error:
          'Only a campaign that has not started, or is paused, can be cancelled. Pause a running one first.',
      });
    }
    return res.status(HttpStatus.OK).json({ id, status: 'cancelled' });
  }

  /** POST /whatsapp/broadcasts/:id/pause — stop sending; resumable. */
  @Post('broadcasts/:id/pause')
  @RequireRole('agent')
  async pause(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('id', ParseUUIDPipe) id: string,
  ) {
    await this.assertCanOperate(account);
    await this.approvals.pause(account.accountId, account.userId, id);
    return { id, status: 'paused' };
  }

  /** POST /whatsapp/broadcasts/:id/resume — continue a paused campaign. */
  @Post('broadcasts/:id/resume')
  @RequireRole('agent')
  async resume(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('id', ParseUUIDPipe) id: string,
  ) {
    await this.assertCanOperate(account);
    await this.approvals.resume(account.accountId, account.userId, id);
    return { id, status: 'sending' };
  }

  /** Pausing is an operator action: whoever may create OR approve. */
  private async assertCanOperate(account: SupabaseAccountContext) {
    const caps = await loadCapabilities(
      this.prisma,
      account.accountId,
      account.userId,
    );
    if (
      !canCreateCampaigns(account.role, caps) &&
      !canApproveCampaigns(account.role, caps)
    ) {
      throw new ForbiddenException({
        error:
          'Pausing campaigns needs the Campaign Manager or approver permission.',
        code: 'missing_capability',
      });
    }
  }

  @Get('broadcasts/:id')
  async getStatus(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Res() res: Response,
  ) {
    const broadcast = await this.prisma.broadcasts.findFirst({
      where: { id, account_id: account.accountId },
      select: {
        id: true,
        status: true,
        total_recipients: true,
        sent_count: true,
        delivered_count: true,
        read_count: true,
        replied_count: true,
        failed_count: true,
      },
    });
    if (!broadcast) {
      return res
        .status(HttpStatus.NOT_FOUND)
        .json({ error: 'Broadcast not found' });
    }
    return res.status(HttpStatus.OK).json({ broadcast });
  }
}
