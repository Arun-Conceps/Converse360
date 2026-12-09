import { Logger } from '@nestjs/common';
import type { PrismaService } from '../prisma/prisma.service';

const logger = new Logger('AccountAudit');

export type AccountAuditAction =
  | 'member.role_changed'
  | 'member.removed'
  | 'member.suspended'
  | 'member.reactivated'
  | 'member.capabilities_changed'
  | 'member.scope_changed'
  | 'department.created'
  | 'department.renamed'
  | 'department.deleted'
  | 'campaign_policy.updated';

/**
 * Append one event to `account_audit_events` (migration 113).
 *
 * Written AFTER the change it describes, like the admin panel's
 * recordAudit(). Best effort: a failed audit write is logged loudly but does
 * not undo a change that has already happened.
 */
export async function recordAccountAudit(
  prisma: PrismaService,
  e: {
    accountId: string;
    actorUserId: string;
    action: AccountAuditAction;
    summary: string;
    targetUserId?: string | null;
    detail?: Record<string, unknown>;
  },
): Promise<void> {
  try {
    await prisma.account_audit_events.create({
      data: {
        account_id: e.accountId,
        actor_user_id: e.actorUserId,
        action: e.action,
        target_user_id: e.targetUserId ?? null,
        summary: e.summary.slice(0, 500),
        detail: (e.detail ?? {}) as object,
      },
    });
  } catch (err) {
    logger.error(`audit write failed for ${e.action}: ${String(err)}`);
  }
}

/** Pure: may `actorRole` suspend a member holding `targetRole`? */
export function canSuspend(
  actorRole: string,
  targetRole: string,
  isSelf: boolean,
): { ok: true } | { ok: false; error: string } {
  if (isSelf) return { ok: false, error: 'You cannot suspend yourself.' };
  if (targetRole === 'owner') {
    return { ok: false, error: 'The owner cannot be suspended.' };
  }
  if (targetRole === 'admin' && actorRole !== 'owner') {
    return { ok: false, error: 'Only the owner can suspend an admin.' };
  }
  if (actorRole !== 'owner' && actorRole !== 'admin') {
    return {
      ok: false,
      error: 'Only admins and the owner can suspend people.',
    };
  }
  return { ok: true };
}
