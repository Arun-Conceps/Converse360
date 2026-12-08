import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';

/**
 * Customer-side support tickets (C2.0 handoff: "Support tickets — all
 * roles"). Writes into the SAME `support_tickets` table the admin panel's
 * support desk works from (migration 098), with `source = 'mobile'` or
 * `'portal'`, so a ticket filed from the phone lands in the desk queue
 * with its SLA clock already running.
 *
 * ⚠️ That table is RLS-on with ZERO policies and rights revoked from
 * anon/authenticated: it is only reachable through this service, which is
 * why every read here is pinned to the caller's account by hand.
 *
 * ⚠️ What the customer sees of a ticket is deliberately narrower than what
 * the desk sees. Staff comments are INTERNAL notes on the desk, so they
 * are never returned; only the creation, status moves, the resolution and
 * the customer's own comments are. Diagnostics are not returned either.
 */

export const CUSTOMER_CATEGORIES = [
  'onboarding',
  'meta_channel',
  'messaging',
  'templates',
  'ai',
  'billing',
  'api_integration',
  'account',
  'other',
] as const;
export type CustomerCategory = (typeof CUSTOMER_CATEGORIES)[number];

export const CUSTOMER_SEVERITIES = [
  'low',
  'normal',
  'high',
  'critical',
] as const;
export type CustomerSeverity = (typeof CUSTOMER_SEVERITIES)[number];

const OPEN = ['open', 'in_progress', 'waiting_customer', 'escalated'];

/** Mirrors DEFAULT_SETTINGS.sla in apps/admin-panel/lib/settings.ts. */
const DEFAULT_SLA: Record<
  CustomerSeverity,
  { firstResponseMinutes: number; resolutionMinutes: number }
> = {
  critical: { firstResponseMinutes: 30, resolutionMinutes: 4 * 60 },
  high: { firstResponseMinutes: 2 * 60, resolutionMinutes: 24 * 60 },
  normal: { firstResponseMinutes: 8 * 60, resolutionMinutes: 3 * 24 * 60 },
  low: { firstResponseMinutes: 24 * 60, resolutionMinutes: 7 * 24 * 60 },
};

/** Cap on simultaneously open tickets per workspace — a flood guard. */
export const MAX_OPEN_TICKETS = 20;

/** Pure: read one severity's targets from the stored settings blob. */
export function slaTarget(
  stored: unknown,
  severity: CustomerSeverity,
): { firstResponseMinutes: number; resolutionMinutes: number } {
  const fallback = DEFAULT_SLA[severity];
  const row =
    stored && typeof stored === 'object'
      ? (stored as Record<string, unknown>)[severity]
      : undefined;
  const r = (row && typeof row === 'object' ? row : {}) as Record<
    string,
    unknown
  >;
  const pos = (v: unknown, d: number) =>
    typeof v === 'number' && Number.isFinite(v) && v > 0 ? Math.round(v) : d;
  return {
    firstResponseMinutes: pos(
      r.firstResponseMinutes,
      fallback.firstResponseMinutes,
    ),
    resolutionMinutes: pos(r.resolutionMinutes, fallback.resolutionMinutes),
  };
}

/** Pure: which desk events a customer may see. */
export function isCustomerVisible(e: { kind: string; data: unknown }): boolean {
  if (e.kind === 'created' || e.kind === 'status' || e.kind === 'resolution') {
    return true;
  }
  if (e.kind === 'comment') {
    const d = (e.data ?? {}) as Record<string, unknown>;
    return d.from === 'customer' || d.visibility === 'customer';
  }
  return false;
}

export interface TicketContext {
  app_version?: string;
  platform?: string;
  screen?: string;
}

/** Only these keys, only short strings: no tokens, no free-form blobs. */
function cleanContext(raw: unknown): Record<string, string> {
  const out: Record<string, string> = {};
  if (!raw || typeof raw !== 'object') return out;
  for (const key of ['app_version', 'platform', 'screen'] as const) {
    const v = (raw as Record<string, unknown>)[key];
    if (typeof v === 'string' && v.trim()) out[key] = v.trim().slice(0, 60);
  }
  return out;
}

@Injectable()
export class SupportTicketsService {
  constructor(private readonly prisma: PrismaService) {}

  private async requesterLabel(userId: string): Promise<string> {
    const p = await this.prisma.profile.findFirst({
      where: { userId },
      select: { fullName: true, email: true },
    });
    const name = p?.fullName?.trim();
    const email = p?.email?.trim();
    if (name && email) return `${name} <${email}>`;
    return email || name || userId;
  }

  async list(accountId: string) {
    const rows = await this.prisma.support_tickets.findMany({
      where: { account_id: accountId },
      orderBy: { created_at: 'desc' },
      take: 100,
      select: {
        number: true,
        subject: true,
        category: true,
        severity: true,
        status: true,
        source: true,
        requester: true,
        first_response_due_at: true,
        resolution_due_at: true,
        first_responded_at: true,
        resolved_at: true,
        created_at: true,
        updated_at: true,
      },
    });
    return rows.map((r) => ({ ...r, number: Number(r.number) }));
  }

  async get(accountId: string, number: number) {
    const t = await this.prisma.support_tickets.findFirst({
      where: { account_id: accountId, number: BigInt(number) },
      select: {
        id: true,
        number: true,
        subject: true,
        description: true,
        category: true,
        severity: true,
        status: true,
        source: true,
        requester: true,
        resolution: true,
        first_response_due_at: true,
        resolution_due_at: true,
        first_responded_at: true,
        resolved_at: true,
        created_at: true,
        updated_at: true,
      },
    });
    if (!t) throw new NotFoundException({ error: 'Ticket not found.' });
    const events = await this.prisma.support_ticket_events.findMany({
      where: { ticket_id: t.id },
      orderBy: { created_at: 'asc' },
      select: {
        kind: true,
        body: true,
        from_value: true,
        to_value: true,
        data: true,
        actor: true,
        created_at: true,
      },
    });
    const { id: ticketId, ...ticket } = t;
    void ticketId; // the internal uuid never leaves the API
    return {
      ticket: { ...ticket, number: Number(t.number) },
      events: events.filter(isCustomerVisible).map((e) => ({
        kind: e.kind,
        body: e.body,
        from_value: e.from_value,
        to_value: e.to_value,
        // Staff identities stay on the desk; the customer sees "Support".
        by:
          e.kind === 'comment' &&
          ((e.data ?? {}) as Record<string, unknown>).from === 'customer'
            ? e.actor
            : 'Converse360 support',
        created_at: e.created_at,
      })),
    };
  }

  async create(
    accountId: string,
    accountName: string,
    userId: string,
    input: {
      subject?: unknown;
      description?: unknown;
      category?: unknown;
      severity?: unknown;
      source?: unknown;
      context?: unknown;
    },
  ) {
    const subject =
      typeof input.subject === 'string' ? input.subject.trim() : '';
    if (!subject) throw new BadRequestException({ error: 'Add a subject.' });
    if (subject.length > 200) {
      throw new BadRequestException({
        error: 'Keep the subject under 200 characters.',
      });
    }
    const description =
      typeof input.description === 'string' ? input.description.trim() : '';
    if (description.length > 8000) {
      throw new BadRequestException({
        error: 'The description is too long (8,000 characters).',
      });
    }
    const category = (CUSTOMER_CATEGORIES as readonly string[]).includes(
      input.category as string,
    )
      ? (input.category as CustomerCategory)
      : 'other';
    const severity = (CUSTOMER_SEVERITIES as readonly string[]).includes(
      input.severity as string,
    )
      ? (input.severity as CustomerSeverity)
      : 'normal';
    const source = input.source === 'portal' ? 'portal' : 'mobile';
    const context = cleanContext(input.context);

    const open = await this.prisma.support_tickets.count({
      where: { account_id: accountId, status: { in: OPEN } },
    });
    if (open >= MAX_OPEN_TICKETS) {
      throw new ConflictException({
        error: `This workspace already has ${open} open tickets. Add to one of those, or wait for one to close.`,
      });
    }

    const settings = await this.prisma.admin_settings.findUnique({
      where: { key: 'sla' },
      select: { value: true },
    });
    const target = slaTarget(settings?.value, severity);
    const now = new Date();
    const requester = await this.requesterLabel(userId);

    const created = await this.prisma.$transaction(async (tx) => {
      const ticket = await tx.support_tickets.create({
        data: {
          account_id: accountId,
          account_name: accountName,
          subject,
          description: description || null,
          source,
          category,
          severity,
          tier: category === 'billing' ? 'billing' : 'L1',
          status: 'open',
          requester,
          first_response_due_at: new Date(
            now.getTime() + target.firstResponseMinutes * 60_000,
          ),
          resolution_due_at: new Date(
            now.getTime() + target.resolutionMinutes * 60_000,
          ),
          created_by: requester,
          created_at: now,
          updated_at: now,
        },
        select: { id: true, number: true },
      });
      await tx.support_ticket_events.create({
        data: {
          ticket_id: ticket.id,
          kind: 'created',
          body: description || null,
          data: { from: 'customer', user_id: userId, context },
          actor: requester,
        },
      });
      return ticket;
    });
    return { number: Number(created.number) };
  }

  async comment(
    accountId: string,
    userId: string,
    number: number,
    body: unknown,
  ) {
    const text = typeof body === 'string' ? body.trim() : '';
    if (!text)
      throw new BadRequestException({ error: 'Write a message first.' });
    if (text.length > 4000) {
      throw new BadRequestException({
        error: 'Keep it under 4,000 characters.',
      });
    }
    const t = await this.prisma.support_tickets.findFirst({
      where: { account_id: accountId, number: BigInt(number) },
      select: { id: true, status: true },
    });
    if (!t) throw new NotFoundException({ error: 'Ticket not found.' });
    if (t.status === 'closed') {
      throw new ConflictException({
        error: 'This ticket is closed. Open a new one and mention its number.',
      });
    }
    const actor = await this.requesterLabel(userId);
    // A customer reply to a ticket waiting on them, or to one marked
    // resolved, hands it back to the desk.
    const reopen = t.status === 'waiting_customer' || t.status === 'resolved';
    await this.prisma.$transaction(async (tx) => {
      await tx.support_ticket_events.create({
        data: {
          ticket_id: t.id,
          kind: 'comment',
          body: text,
          data: { from: 'customer', user_id: userId },
          actor,
        },
      });
      if (reopen) {
        await tx.support_tickets.update({
          where: { id: t.id },
          data: { status: 'open', resolved_at: null, updated_at: new Date() },
        });
        await tx.support_ticket_events.create({
          data: {
            ticket_id: t.id,
            kind: 'status',
            from_value: t.status,
            to_value: 'open',
            data: { from: 'customer', user_id: userId },
            actor,
          },
        });
      } else {
        await tx.support_tickets.update({
          where: { id: t.id },
          data: { updated_at: new Date() },
        });
      }
    });
    return { ok: true, reopened: reopen };
  }
}
