import { NotFoundException } from '@nestjs/common';
import type { PrismaService } from '../../prisma/prisma.service';

/**
 * Who may see a conversation (migration 117) — the TypeScript twin of the
 * SQL function `can_see_conversation()`, which backs the conversations RLS
 * policies. apps/api connects through Prisma, which bypasses RLS, so every
 * route that takes a conversation id from an agent checks this too.
 * ⚠️ The two must agree; both are pinned by tests.
 */
export type InboxScope = 'all' | 'department' | 'assigned';
export const INBOX_SCOPES: readonly InboxScope[] = [
  'all',
  'department',
  'assigned',
];

export function canSeeConversation(
  member: { role: string; inboxScope: string; departmentId: string | null },
  conversation: { departmentId: string | null; assignedAgentId: string | null },
  userId: string,
): boolean {
  if (member.role === 'owner' || member.role === 'admin') return true;
  if (member.inboxScope === 'all') return true;
  if (conversation.assignedAgentId === userId) return true;
  if (member.inboxScope === 'department') {
    // NULL department = the shared queue every department works from.
    return (
      conversation.departmentId === null ||
      conversation.departmentId === member.departmentId
    );
  }
  return false;
}

/**
 * 404 — never 403 — when the caller may not see it, so a scoped agent
 * cannot learn that a conversation id exists by probing.
 */
export async function assertConversationVisible(
  prisma: PrismaService,
  account: { accountId: string; userId: string; role: string },
  conversationId: string | null | undefined,
): Promise<void> {
  if (!conversationId) return;
  const [conv, member] = await Promise.all([
    prisma.conversations.findFirst({
      where: { id: conversationId, account_id: account.accountId },
      select: { department_id: true, assigned_agent_id: true },
    }),
    prisma.account_members.findUnique({
      where: {
        account_id_user_id: {
          account_id: account.accountId,
          user_id: account.userId,
        },
      },
      select: { inbox_scope: true, department_id: true },
    }),
  ]);
  if (
    !conv ||
    !canSeeConversation(
      {
        role: account.role,
        inboxScope: member?.inbox_scope ?? 'all',
        departmentId: member?.department_id ?? null,
      },
      {
        departmentId: conv.department_id,
        assignedAgentId: conv.assigned_agent_id,
      },
      account.userId,
    )
  ) {
    throw new NotFoundException({ error: 'Conversation not found' });
  }
}
