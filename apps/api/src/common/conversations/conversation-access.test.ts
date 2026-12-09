import { describe, expect, it, vi } from 'vitest';
import {
  assertConversationVisible,
  canSeeConversation,
} from './conversation-access.util';
import { cleanDepartmentName } from '../../account/controllers/departments.controller';

/**
 * ⚠️ This table IS the rule in migration 117's can_see_conversation().
 * Changing one without the other makes the API and RLS disagree: a chat
 * the inbox hides could still be replied to (or the reverse).
 */
const ME = 'me';
const SALES = 'sales';
const SUPPORT = 'support';

const cases: [
  string,
  { role: string; inboxScope: string; departmentId: string | null },
  { departmentId: string | null; assignedAgentId: string | null },
  boolean,
][] = [
  [
    'owner sees everything',
    { role: 'owner', inboxScope: 'assigned', departmentId: null },
    { departmentId: SUPPORT, assignedAgentId: 'x' },
    true,
  ],
  [
    'admin sees everything',
    { role: 'admin', inboxScope: 'department', departmentId: SALES },
    { departmentId: SUPPORT, assignedAgentId: 'x' },
    true,
  ],
  [
    "scope 'all' (the default) sees everything",
    { role: 'agent', inboxScope: 'all', departmentId: null },
    { departmentId: SUPPORT, assignedAgentId: 'x' },
    true,
  ],
  [
    'department: own department',
    { role: 'agent', inboxScope: 'department', departmentId: SALES },
    { departmentId: SALES, assignedAgentId: null },
    true,
  ],
  [
    'department: the shared queue',
    { role: 'agent', inboxScope: 'department', departmentId: SALES },
    { departmentId: null, assignedAgentId: null },
    true,
  ],
  [
    'department: another department',
    { role: 'agent', inboxScope: 'department', departmentId: SALES },
    { departmentId: SUPPORT, assignedAgentId: 'x' },
    false,
  ],
  [
    'department: but assigned to me',
    { role: 'agent', inboxScope: 'department', departmentId: SALES },
    { departmentId: SUPPORT, assignedAgentId: ME },
    true,
  ],
  [
    'assigned: mine',
    { role: 'agent', inboxScope: 'assigned', departmentId: SALES },
    { departmentId: SUPPORT, assignedAgentId: ME },
    true,
  ],
  [
    'assigned: unassigned queue is hidden',
    { role: 'agent', inboxScope: 'assigned', departmentId: SALES },
    { departmentId: null, assignedAgentId: null },
    false,
  ],
  [
    "assigned: own department but someone else's",
    { role: 'agent', inboxScope: 'assigned', departmentId: SALES },
    { departmentId: SALES, assignedAgentId: 'x' },
    false,
  ],
  [
    'viewer with department scope',
    { role: 'viewer', inboxScope: 'department', departmentId: SALES },
    { departmentId: SUPPORT, assignedAgentId: null },
    false,
  ],
];

describe('canSeeConversation (mirror of can_see_conversation, migration 117)', () => {
  it.each(cases)('%s', (_n, member, conv, expected) => {
    expect(canSeeConversation(member, conv, ME)).toBe(expected);
  });
});

describe('assertConversationVisible', () => {
  function prisma(
    conv: {
      department_id: string | null;
      assigned_agent_id: string | null;
    } | null,
    member: { inbox_scope: string; department_id: string | null } | null,
  ) {
    return {
      conversations: { findFirst: vi.fn().mockResolvedValue(conv) },
      account_members: { findUnique: vi.fn().mockResolvedValue(member) },
    };
  }
  const agent = { accountId: 'acc', userId: ME, role: 'agent' };

  it('scopes the lookup to the caller’s workspace', async () => {
    const p = prisma(
      { department_id: null, assigned_agent_id: null },
      { inbox_scope: 'all', department_id: null },
    );
    await assertConversationVisible(p as never, agent, 'c1');
    expect(p.conversations.findFirst.mock.calls[0][0]).toMatchObject({
      where: { id: 'c1', account_id: 'acc' },
    });
  });

  it('answers 404, not 403, for a hidden chat', async () => {
    const p = prisma(
      { department_id: SUPPORT, assigned_agent_id: 'x' },
      { inbox_scope: 'department', department_id: SALES },
    );
    await expect(
      assertConversationVisible(p as never, agent, 'c1'),
    ).rejects.toMatchObject({ status: 404 });
  });

  it('answers 404 for another workspace’s chat', async () => {
    const p = prisma(null, { inbox_scope: 'all', department_id: null });
    await expect(
      assertConversationVisible(p as never, agent, 'c1'),
    ).rejects.toMatchObject({ status: 404 });
  });

  it('treats a member row without scope as the default, all', async () => {
    const p = prisma({ department_id: SUPPORT, assigned_agent_id: null }, null);
    await expect(
      assertConversationVisible(p as never, agent, 'c1'),
    ).resolves.toBeUndefined();
  });

  it('does nothing without an id (contact_id sends create their own chat)', async () => {
    const p = prisma(null, null);
    await assertConversationVisible(p as never, agent, undefined);
    expect(p.conversations.findFirst).not.toHaveBeenCalled();
  });
});

describe('cleanDepartmentName', () => {
  it('trims and collapses spaces', () => {
    expect(cleanDepartmentName('  Customer   Support ')).toBe(
      'Customer Support',
    );
  });
  it('refuses empty, too long and non-strings', () => {
    expect(cleanDepartmentName('   ')).toBeNull();
    expect(cleanDepartmentName('x'.repeat(61))).toBeNull();
    expect(cleanDepartmentName(42)).toBeNull();
  });
});
