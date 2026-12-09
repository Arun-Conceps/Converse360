import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { PrismaService } from '../../prisma/prisma.service';
import { EntitlementService } from '../../subscription/services/entitlement.service';
import { BroadcastQueueService } from '../../queue/broadcast-queue.service';
import {
  DashboardBroadcastService,
  type ApprovalMode,
  type CampaignPolicy,
} from './dashboard-broadcast.service';
import { recordAccountAudit } from '../../account/account-audit.util';
import { spendRefusal } from './campaign-preflight.util';

/**
 * Campaign approval (migration 112, C2.0 handoff C03).
 *
 * A broadcast created while approval is required sits in
 * 'pending_approval'. Approving it is the moment it is CHARGED and
 * RELEASED — the plan checks run again here, not at creation, because
 * the quota may have moved while it waited.
 *
 * ⚠️ Every transition is a conditional UPDATE on the current status, so
 * two approvers tapping at once release it once.
 */
@Injectable()
export class BroadcastApprovalService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly broadcasts: DashboardBroadcastService,
    private readonly entitlements: EntitlementService,
    private readonly queue: BroadcastQueueService,
  ) {}

  getMode(accountId: string): Promise<ApprovalMode> {
    return this.broadcasts.approvalMode(accountId);
  }

  getPolicy(accountId: string): Promise<CampaignPolicy> {
    return this.broadcasts.campaignPolicy(accountId);
  }

  async setPolicy(
    accountId: string,
    userId: string,
    policy: CampaignPolicy,
  ): Promise<CampaignPolicy> {
    const data = {
      approval_mode: policy.mode,
      approval_above_recipients: policy.approvalAboveRecipients,
      max_recipients: policy.maxRecipients,
      message_rate_minor:
        policy.messageRateMinor == null
          ? null
          : BigInt(policy.messageRateMinor),
      rate_currency: policy.rateCurrency,
      max_spend_minor:
        policy.maxSpendMinor == null ? null : BigInt(policy.maxSpendMinor),
      updated_by: userId,
    };
    await this.prisma.campaign_policies.upsert({
      where: { account_id: accountId },
      create: { account_id: accountId, ...data },
      update: { ...data, updated_at: new Date() },
    });
    await recordAccountAudit(this.prisma, {
      accountId,
      actorUserId: userId,
      action: 'campaign_policy.updated',
      summary:
        `Approval: ${policy.mode}; approval above: ${policy.approvalAboveRecipients ?? 'none'}; ` +
        `max per campaign: ${policy.maxRecipients ?? 'none'}; ` +
        `rate: ${policy.messageRateMinor ?? 'default'} ${policy.rateCurrency}; ` +
        `max spend: ${policy.maxSpendMinor ?? 'none'}`,
      detail: { ...policy },
    });
    return policy;
  }

  /** Waiting broadcasts, newest first, with who submitted them. */
  async listPending(accountId: string) {
    const rows = await this.prisma.broadcasts.findMany({
      where: { account_id: accountId, status: 'pending_approval' },
      orderBy: { created_at: 'desc' },
      take: 100,
      select: {
        id: true,
        name: true,
        template_name: true,
        total_recipients: true,
        scheduled_at: true,
        created_at: true,
        user_id: true,
        objective: true,
        estimated_cost_minor: true,
        cost_currency: true,
        spend_cap_minor: true,
        requested_approver_id: true,
      },
    });
    const people = await this.prisma.profile.findMany({
      where: { userId: { in: [...new Set(rows.map((r) => r.user_id))] } },
      select: { userId: true, fullName: true, email: true },
    });
    const nameOf = new Map(
      people.map((p) => [p.userId, p.fullName || p.email || 'Teammate']),
    );
    return rows.map((r) => ({
      ...r,
      // BigInt does not survive JSON.stringify.
      estimated_cost_minor:
        r.estimated_cost_minor == null ? null : Number(r.estimated_cost_minor),
      spend_cap_minor:
        r.spend_cap_minor == null ? null : Number(r.spend_cap_minor),
      submitted_by_name: nameOf.get(r.user_id) ?? 'Teammate',
    }));
  }

  async history(accountId: string, broadcastId: string) {
    const rows = await this.prisma.broadcast_approvals.findMany({
      where: { account_id: accountId, broadcast_id: broadcastId },
      orderBy: { created_at: 'asc' },
      select: {
        decision: true,
        actor_user_id: true,
        reason: true,
        created_at: true,
      },
    });
    const people = await this.prisma.profile.findMany({
      where: {
        userId: {
          in: rows.map((r) => r.actor_user_id).filter((x): x is string => !!x),
        },
      },
      select: { userId: true, fullName: true, email: true },
    });
    const nameOf = new Map(
      people.map((p) => [p.userId, p.fullName || p.email || 'Teammate']),
    );
    return rows.map((r) => ({
      ...r,
      actor_name: r.actor_user_id
        ? (nameOf.get(r.actor_user_id) ?? 'Teammate')
        : null,
    }));
  }

  private async loadPending(accountId: string, id: string) {
    const b = await this.prisma.broadcasts.findFirst({
      where: { id, account_id: accountId },
      select: {
        id: true,
        status: true,
        user_id: true,
        scheduled_at: true,
        total_recipients: true,
        template_name: true,
        template_language: true,
        estimated_cost_minor: true,
        cost_currency: true,
        spend_cap_minor: true,
      },
    });
    if (!b) throw new NotFoundException({ error: 'Broadcast not found.' });
    if (b.status !== 'pending_approval') {
      throw new ConflictException({
        error: 'This broadcast is not waiting for approval.',
      });
    }
    return b;
  }

  async approve(
    accountId: string,
    actorUserId: string,
    id: string,
  ): Promise<{ status: 'queued' | 'scheduled' }> {
    const b = await this.loadPending(accountId, id);
    const mode = await this.getMode(accountId);
    if (mode === 'everyone' && b.user_id === actorUserId) {
      throw new ForbiddenException({
        error:
          'Separation of duties is on: another admin has to approve a campaign you created.',
      });
    }

    // The template and the spend ceiling may also have moved: a template
    // Meta paused overnight, or an admin who lowered the limit.
    const templateProblem = await this.broadcasts.templateProblem(
      accountId,
      b.template_name,
      b.template_language,
    );
    if (templateProblem) {
      throw new ConflictException({ error: templateProblem });
    }
    if (b.estimated_cost_minor != null) {
      const policy = await this.getPolicy(accountId);
      const overSpend = spendRefusal({
        estimateMinor: Number(b.estimated_cost_minor),
        currency: b.cost_currency || policy.rateCurrency,
        spendCapMinor:
          b.spend_cap_minor == null ? null : Number(b.spend_cap_minor),
        maxSpendMinor: policy.maxSpendMinor,
      });
      if (overSpend) throw new ConflictException({ error: overSpend });
    }

    // The plan may have moved while it waited: check both quotas again.
    const quota = await this.entitlements.checkLimit(
      accountId,
      'broadcasts',
      1,
    );
    if (!quota.allowed) {
      throw new ForbiddenException({
        error: this.entitlements.refusalMessage('broadcasts', quota),
      });
    }
    await this.broadcasts.assertCanSendBroadcast(
      accountId,
      b.total_recipients ?? 0,
    );

    // A schedule that passed while it waited is sent now rather than
    // refused: the approver is approving the message, not the minute.
    const future =
      b.scheduled_at && b.scheduled_at.getTime() > Date.now() + 60_000;
    const next = future ? 'scheduled' : 'queued';
    const moved = await this.prisma.broadcasts.updateMany({
      where: { id, account_id: accountId, status: 'pending_approval' },
      data: {
        status: next,
        scheduled_at: future ? b.scheduled_at : null,
        updated_at: new Date(),
      },
    });
    if (moved.count !== 1) {
      throw new ConflictException({
        error: 'Someone else already decided this one.',
      });
    }

    await this.prisma.broadcast_approvals.create({
      data: {
        account_id: accountId,
        broadcast_id: id,
        decision: 'approved',
        actor_user_id: actorUserId,
      },
    });
    if (!future) await this.queue.enqueueBroadcast(id);
    await this.entitlements.recordUsage(accountId, 'broadcasts');
    return { status: next };
  }

  async reject(
    accountId: string,
    actorUserId: string,
    id: string,
    reason: string | null,
  ): Promise<void> {
    await this.loadPending(accountId, id);
    const moved = await this.prisma.broadcasts.updateMany({
      where: { id, account_id: accountId, status: 'pending_approval' },
      data: { status: 'rejected', updated_at: new Date() },
    });
    if (moved.count !== 1) {
      throw new ConflictException({
        error: 'Someone else already decided this one.',
      });
    }
    await this.prisma.broadcast_approvals.create({
      data: {
        account_id: accountId,
        broadcast_id: id,
        decision: 'rejected',
        actor_user_id: actorUserId,
        reason: reason?.trim().slice(0, 500) || null,
      },
    });
  }

  /**
   * Pause a campaign that is queued or sending (migration 115).
   *
   * Recipient jobs check the broadcast's status before every send and
   * skip unless it is 'queued' or 'sending', so after this UPDATE nothing
   * new goes out. Messages already handed to Meta in that instant cannot
   * be recalled — at most one per worker slot. Pending recipients stay
   * 'pending', which is exactly what resume continues from.
   */
  async pause(accountId: string, actorUserId: string, id: string) {
    const moved = await this.prisma.broadcasts.updateMany({
      where: {
        id,
        account_id: accountId,
        status: { in: ['queued', 'sending'] },
      },
      data: { status: 'paused', paused_at: new Date(), updated_at: new Date() },
    });
    if (moved.count !== 1) {
      await this.assertExists(accountId, id);
      throw new ConflictException({
        error: 'Only a campaign that is sending can be paused.',
      });
    }
    await this.log(accountId, id, 'paused', actorUserId);
  }

  /** Continue a paused campaign from the recipients still pending. */
  async resume(accountId: string, actorUserId: string, id: string) {
    const moved = await this.prisma.broadcasts.updateMany({
      where: { id, account_id: accountId, status: 'paused' },
      // 'sending', not 'queued': the orchestrator accepts both and does
      // not walk a resumed broadcast backwards.
      data: { status: 'sending', paused_at: null, updated_at: new Date() },
    });
    if (moved.count !== 1) {
      await this.assertExists(accountId, id);
      throw new ConflictException({ error: 'This campaign is not paused.' });
    }
    await this.log(accountId, id, 'resumed', actorUserId);
    // The orchestrator re-reads pending recipients; if none are left it
    // finalises the broadcast itself.
    await this.queue.enqueueBroadcast(id);
  }

  private async assertExists(accountId: string, id: string) {
    const b = await this.prisma.broadcasts.findFirst({
      where: { id, account_id: accountId },
      select: { id: true },
    });
    if (!b) throw new NotFoundException({ error: 'Broadcast not found.' });
  }

  private async log(
    accountId: string,
    broadcastId: string,
    decision: 'paused' | 'resumed',
    actorUserId: string,
  ) {
    await this.prisma.broadcast_approvals.create({
      data: {
        account_id: accountId,
        broadcast_id: broadcastId,
        decision,
        actor_user_id: actorUserId,
      },
    });
  }

  /** Logged after a successful withdraw of a pending broadcast. */
  async logCancelled(accountId: string, actorUserId: string, id: string) {
    await this.prisma.broadcast_approvals.create({
      data: {
        account_id: accountId,
        broadcast_id: id,
        decision: 'cancelled',
        actor_user_id: actorUserId,
      },
    });
  }
}
