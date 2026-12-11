import {
  BadRequestException,
  ConflictException,
  Injectable,
  Logger,
  NotFoundException,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { PrismaService } from '../prisma/prisma.service';
import { ChannelSenderService } from '../common/messaging/channel-sender.service';

/**
 * Service metrics the C2.0 mobile app shows (M01/M03/A03): response time
 * and CSAT. Both are DERIVED from rows that already exist — there is no
 * counter to drift.
 *
 * RESPONSE TIME — definition, stated wherever it is shown:
 *   A customer "turn" starts with an inbound message whose previous
 *   message in that conversation was not inbound. Its response time is the
 *   gap to the first later reply by a person or the AI bot. A turn with no
 *   reply yet is "waiting", not slow, and is excluded from the averages.
 *   The window counts turns that STARTED inside it. Clock is 24×7.
 *
 * ⚠️ Prisma bypasses RLS, so every query below is pinned to account_id.
 */

export const RESPONSE_TARGET_MINUTES = 15;
export const AVAILABILITY = ['online', 'away', 'busy', 'offline'] as const;
export type Availability = (typeof AVAILABILITY)[number];

/** Pure: clamp the requested window. */
export function windowDays(raw: unknown, fallback = 7): number {
  const n = typeof raw === 'string' ? parseInt(raw, 10) : Number(raw);
  if (!Number.isFinite(n) || n < 1) return fallback;
  return Math.min(Math.round(n), 90);
}

/** A metrics window: [since, until). */
export interface MetricsWindow {
  since: Date;
  until: Date;
  days: number;
}

const DAY = 86_400_000;

/**
 * Pure: the window a request asks for. `from`/`to` (YYYY-MM-DD, `to`
 * inclusive) win over `days`, so a custom range on the phone's Analytics
 * screen gets the same window for service quality as for every other
 * figure (mobile QA cycle 2, C2-09 — CSAT said "(30 d)" under a custom
 * range). Dates are read as UTC midnights; the phone sends the dates it
 * shows. `since`/`until` (ISO instants, `until` exclusive) take priority:
 * the phone sends its own local midnights. A range ends no later than now
 * and spans at most 366 days.
 */
export function metricsWindow(
  q: {
    days?: unknown;
    from?: unknown;
    to?: unknown;
    since?: unknown;
    until?: unknown;
  },
  fallbackDays: number,
  now = new Date(),
): MetricsWindow {
  const date = (v: unknown): Date | null => {
    if (typeof v !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return null;
    const d = new Date(`${v}T00:00:00Z`);
    return Number.isNaN(d.getTime()) || d.toISOString().slice(0, 10) !== v
      ? null
      : d;
  };
  const instant = (v: unknown): Date | null => {
    if (typeof v !== 'string' || !/^\d{4}-\d{2}-\d{2}T/.test(v)) return null;
    const d = new Date(v);
    return Number.isNaN(d.getTime()) ? null : d;
  };
  // Instants win: the phone sends its own local midnights, so a range in
  // IST is not shifted by five and a half hours.
  let since = instant(q.since);
  let until = instant(q.until);
  if (!since || !until) {
    const from = date(q.from);
    const to = date(q.to);
    since = from;
    until = to ? new Date(to.getTime() + DAY) : null;
  }
  if (since && until && since < until) {
    if (until > now) until = now;
    if (until.getTime() - since.getTime() > 366 * DAY) {
      since = new Date(until.getTime() - 366 * DAY);
    }
    if (since < until) {
      const days = Math.max(
        1,
        Math.ceil((until.getTime() - since.getTime()) / DAY),
      );
      return { since, until, days };
    }
  }
  const days = windowDays(q.days, fallbackDays);
  return { since: new Date(now.getTime() - days * DAY), until: now, days };
}

/** Pure: CSAT summary from scores (1..5). "Satisfied" = 4 or 5. */
export function summariseCsat(scores: number[]) {
  const rated = scores.length;
  if (rated === 0) return { rated, avg_score: null, csat_pct: null };
  const sum = scores.reduce((a, b) => a + b, 0);
  const satisfied = scores.filter((s) => s >= 4).length;
  return {
    rated,
    avg_score: Math.round((sum / rated) * 10) / 10,
    csat_pct: Math.round((satisfied / rated) * 100),
  };
}

const CSAT_BUTTONS = [
  { score: 5, title: '😀 Great' },
  { score: 3, title: '😐 Okay' },
  { score: 1, title: '🙁 Poor' },
];

@Injectable()
export class InsightsService {
  private readonly logger = new Logger(InsightsService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly sender: ChannelSenderService,
  ) {}

  private async names(ids: string[]): Promise<Map<string, string>> {
    if (ids.length === 0) return new Map();
    const people = await this.prisma.profile.findMany({
      where: { userId: { in: ids } },
      select: { userId: true, fullName: true, email: true },
    });
    return new Map(
      people.map((p) => [p.userId, p.fullName || p.email || 'Teammate']),
    );
  }

  async responseTimes(accountId: string, w: MetricsWindow) {
    const { since, until, days } = w;
    // Look back one extra day so the turn that STARTS at the window edge
    // still sees the message before it.
    const lookback = new Date(since.getTime() - 86_400_000);

    type Row = {
      asked_at: Date;
      replied_at: Date | null;
      reply_type: string | null;
      reply_user: string | null;
    };
    const rows = await this.prisma.$queryRaw<Row[]>(Prisma.sql`
      WITH m AS (
        SELECT x.conversation_id, x.created_at, x.sender_type,
               LAG(x.sender_type) OVER (
                 PARTITION BY x.conversation_id ORDER BY x.created_at
               ) AS prev_type
          FROM messages x
          JOIN conversations c ON c.id = x.conversation_id
         WHERE c.account_id = ${accountId}::uuid
           AND x.created_at >= ${lookback}
           AND x.created_at < ${until}
           AND x.deleted_at IS NULL
      ),
      turns AS (
        SELECT conversation_id, created_at AS asked_at
          FROM m
         WHERE sender_type IN ('customer', 'contact')
           AND (prev_type IS NULL OR prev_type NOT IN ('customer', 'contact'))
           AND created_at >= ${since}
      )
      SELECT t.asked_at, r.created_at AS replied_at,
             r.sender_type AS reply_type, r.sender_id::text AS reply_user
        FROM turns t
        LEFT JOIN LATERAL (
          SELECT y.created_at, y.sender_type, y.sender_id
            FROM messages y
           WHERE y.conversation_id = t.conversation_id
             AND y.created_at > t.asked_at
             AND y.sender_type IN ('agent', 'bot')
             AND y.deleted_at IS NULL
           ORDER BY y.created_at
           LIMIT 1
        ) r ON true
       LIMIT 20000
    `);

    const minutes: number[] = [];
    const perAgent = new Map<string, number[]>();
    let byBot = 0;
    let waiting = 0;
    for (const r of rows) {
      if (!r.replied_at) {
        waiting++;
        continue;
      }
      const m = (r.replied_at.getTime() - r.asked_at.getTime()) / 60_000;
      minutes.push(m);
      if (r.reply_type === 'bot') byBot++;
      else if (r.reply_user) {
        const list = perAgent.get(r.reply_user) ?? [];
        list.push(m);
        perAgent.set(r.reply_user, list);
      }
    }
    const median = (xs: number[]) => {
      if (xs.length === 0) return null;
      const s = [...xs].sort((a, b) => a - b);
      const mid = Math.floor(s.length / 2);
      const v = s.length % 2 ? s[mid] : (s[mid - 1] + s[mid]) / 2;
      return Math.round(v * 10) / 10;
    };
    const avg = minutes.length
      ? Math.round((minutes.reduce((a, b) => a + b, 0) / minutes.length) * 10) /
        10
      : null;
    const within = minutes.filter((m) => m <= RESPONSE_TARGET_MINUTES).length;
    const nameOf = await this.names([...perAgent.keys()]);

    return {
      window_days: days,
      window_from: since.toISOString(),
      window_to: until.toISOString(),
      target_minutes: RESPONSE_TARGET_MINUTES,
      turns: rows.length,
      answered: minutes.length,
      waiting,
      answered_by_bot: byBot,
      median_minutes: median(minutes),
      avg_minutes: avg,
      within_target_pct: minutes.length
        ? Math.round((within / minutes.length) * 100)
        : null,
      by_agent: [...perAgent.entries()]
        .map(([userId, xs]) => ({
          user_id: userId,
          // QA-33: no profile at all means the account is gone (or never
          // existed): say so, as the app's own lists do.
          name: nameOf.get(userId) ?? 'Former teammate',
          replies: xs.length,
          median_minutes: median(xs),
        }))
        .sort((a, b) => b.replies - a.replies),
      definition:
        'A turn starts when a customer writes after anything that was not ' +
        'their own message. Response time is the gap to the first reply by ' +
        'a teammate or the AI bot. Unanswered turns are counted as waiting ' +
        'and left out of the averages. 24×7 clock.',
    };
  }

  async csat(accountId: string, w: MetricsWindow) {
    const { since, until, days } = w;
    const rows = await this.prisma.conversation_csat.findMany({
      where: {
        account_id: accountId,
        requested_at: { gte: since, lt: until },
      },
      select: { score: true, agent_user_id: true },
    });
    const scored = rows.filter((r) => r.score != null);
    const perAgent = new Map<string, number[]>();
    for (const r of scored) {
      if (!r.agent_user_id) continue;
      const l = perAgent.get(r.agent_user_id) ?? [];
      l.push(r.score!);
      perAgent.set(r.agent_user_id, l);
    }
    const nameOf = await this.names([...perAgent.keys()]);
    return {
      window_days: days,
      window_from: since.toISOString(),
      window_to: until.toISOString(),
      requested: rows.length,
      ...summariseCsat(scored.map((r) => r.score!)),
      by_agent: [...perAgent.entries()].map(([userId, xs]) => ({
        user_id: userId,
        name: nameOf.get(userId) ?? 'Former teammate',
        ...summariseCsat(xs),
      })),
      definition:
        'Customers rate a conversation when a teammate asks them to ' +
        '(Great = 5, Okay = 3, Poor = 1). CSAT is the share of ratings that ' +
        'are 4 or 5. Ratings are counted by when they were asked for.',
    };
  }

  /** Latest rating request of one conversation, for the chat screen. */
  async csatForConversation(accountId: string, conversationId: string) {
    const row = await this.prisma.conversation_csat.findFirst({
      where: { account_id: accountId, conversation_id: conversationId },
      orderBy: { requested_at: 'desc' },
      select: { requested_at: true, score: true, rated_at: true },
    });
    return { latest: row };
  }

  async requestCsat(accountId: string, userId: string, conversationId: string) {
    const c = await this.prisma.conversations.findFirst({
      where: { id: conversationId, account_id: accountId },
      select: {
        id: true,
        contact_id: true,
        channel: true,
        assigned_agent_id: true,
        last_inbound_at: true,
      },
    });
    if (!c) throw new NotFoundException({ error: 'Conversation not found.' });
    if (!c.contact_id) {
      throw new BadRequestException({
        error: 'This conversation has no contact.',
      });
    }
    // WhatsApp only lets a free-form message through inside 24 hours of
    // the customer's last message. Saying so beats a Meta error.
    if (
      (c.channel ?? 'whatsapp') === 'whatsapp' &&
      (!c.last_inbound_at ||
        Date.now() - c.last_inbound_at.getTime() > 24 * 3_600_000)
    ) {
      throw new ConflictException({
        error:
          "The customer's 24-hour reply window is closed, so WhatsApp will not deliver a rating request.",
      });
    }
    const recent = await this.prisma.conversation_csat.findFirst({
      where: {
        conversation_id: c.id,
        account_id: accountId,
        score: null,
        requested_at: { gte: new Date(Date.now() - 24 * 3_600_000) },
      },
      select: { id: true },
    });
    if (recent) {
      throw new ConflictException({
        error: 'A rating was already asked for in the last 24 hours.',
      });
    }

    const row = await this.prisma.conversation_csat.create({
      data: {
        account_id: accountId,
        conversation_id: c.id,
        contact_id: c.contact_id,
        agent_user_id: c.assigned_agent_id ?? userId,
        requested_by: userId,
      },
      select: { id: true },
    });
    try {
      await this.sender.sendButtons({
        accountId,
        conversationId: c.id,
        contactId: c.contact_id,
        bodyText:
          'Thanks for chatting with us! How did we do today? Tap one to rate this conversation.',
        buttons: CSAT_BUTTONS.map((b) => ({
          id: `c360csat:${row.id}:${b.score}`,
          title: b.title,
        })),
      });
    } catch (err) {
      // Nothing reached the customer, so there is nothing to wait for.
      await this.prisma.conversation_csat.delete({ where: { id: row.id } });
      this.logger.warn(`csat request failed: ${String(err)}`);
      throw new ConflictException({
        error:
          err instanceof Error && err.message
            ? `Could not send the rating request: ${err.message}`
            : 'Could not send the rating request.',
      });
    }
    return { id: row.id, status: 'sent' };
  }

  async setAvailability(accountId: string, userId: string, value: unknown) {
    if (!(AVAILABILITY as readonly string[]).includes(value as string)) {
      throw new BadRequestException({
        error: "availability must be 'online', 'away', 'busy' or 'offline'",
      });
    }
    const r = await this.prisma.account_members.updateMany({
      where: { account_id: accountId, user_id: userId },
      data: {
        availability: value as Availability,
        availability_at: new Date(),
      },
    });
    if (r.count !== 1)
      throw new NotFoundException({ error: 'Membership not found.' });
    return { availability: value };
  }

  async getAvailability(accountId: string, userId: string) {
    const m = await this.prisma.account_members.findFirst({
      where: { account_id: accountId, user_id: userId },
      select: { availability: true, availability_at: true },
    });
    return m ?? { availability: 'online', availability_at: null };
  }
}
