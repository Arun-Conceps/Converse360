import {
  Body,
  Controller,
  Delete,
  Get,
  HttpStatus,
  Param,
  Patch,
  Post,
  Put,
  Res,
  UseGuards,
} from '@nestjs/common';
import type { Response } from 'express';
import { PrismaService } from '../../prisma/prisma.service';
import { SupabaseAuthGuard } from '../../auth/guards/supabase-auth.guard';
import { CurrentAccount } from '../../auth/decorators/current-account.decorator';
import { RequireRole } from '../../auth/decorators/require-role.decorator';
import type { SupabaseAccountContext } from '../../auth/types/account-context.type';
import { recordAccountAudit } from '../account-audit.util';
import {
  INBOX_SCOPES,
  type InboxScope,
} from '../../common/conversations/conversation-access.util';

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Trimmed, 1–60 characters, or null. Mirrors departments_name_len. */
export function cleanDepartmentName(raw: unknown): string | null {
  if (typeof raw !== 'string') return null;
  const t = raw.trim().replace(/\s+/g, ' ');
  return t.length >= 1 && t.length <= 60 ? t : null;
}

/**
 * Departments and inbox scope (migration 117, C2.0 handoff M02/A01).
 *
 * Anyone in the workspace may LIST departments (the chat screen offers
 * "move to department"); only admins create, rename, delete or change a
 * member's scope. Every write is audited. The visibility rule itself lives
 * in SQL (`can_see_conversation`) and its TypeScript twin
 * (`conversation-access.util.ts`) — nothing here decides who sees what.
 */
@Controller('account')
@UseGuards(SupabaseAuthGuard)
export class DepartmentsController {
  constructor(private readonly prisma: PrismaService) {}

  /** GET /account/departments — with how many members and open chats each has. */
  @Get('departments')
  async list(@CurrentAccount() account: SupabaseAccountContext) {
    const [rows, members, chats] = await Promise.all([
      this.prisma.departments.findMany({
        where: { account_id: account.accountId },
        orderBy: { name: 'asc' },
        select: { id: true, name: true, created_at: true },
      }),
      this.prisma.account_members.groupBy({
        by: ['department_id'],
        where: { account_id: account.accountId, department_id: { not: null } },
        _count: { _all: true },
      }),
      this.prisma.conversations.groupBy({
        by: ['department_id'],
        where: {
          account_id: account.accountId,
          department_id: { not: null },
          status: { not: 'closed' },
        },
        _count: { _all: true },
      }),
    ]);
    const m = new Map(members.map((x) => [x.department_id, x._count._all]));
    const c = new Map(chats.map((x) => [x.department_id, x._count._all]));
    return {
      departments: rows.map((r) => ({
        ...r,
        members: m.get(r.id) ?? 0,
        open_conversations: c.get(r.id) ?? 0,
      })),
    };
  }

  @Post('departments')
  @RequireRole('admin')
  async create(
    @CurrentAccount() account: SupabaseAccountContext,
    @Body() body: { name?: unknown },
    @Res() res: Response,
  ) {
    const name = cleanDepartmentName(body?.name);
    if (!name) {
      return res
        .status(HttpStatus.BAD_REQUEST)
        .json({ error: 'A department name is 1 to 60 characters.' });
    }
    if (await this.nameTaken(account.accountId, name)) {
      return res
        .status(HttpStatus.CONFLICT)
        .json({ error: `There is already a department called "${name}".` });
    }
    const d = await this.prisma.departments.create({
      data: { account_id: account.accountId, name },
      select: { id: true, name: true, created_at: true },
    });
    await recordAccountAudit(this.prisma, {
      accountId: account.accountId,
      actorUserId: account.userId,
      action: 'department.created',
      summary: `Department "${name}" created`,
      detail: { department_id: d.id },
    });
    return res.status(HttpStatus.CREATED).json(d);
  }

  @Patch('departments/:id')
  @RequireRole('admin')
  async rename(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('id') id: string,
    @Body() body: { name?: unknown },
    @Res() res: Response,
  ) {
    const name = cleanDepartmentName(body?.name);
    if (!UUID_RE.test(id) || !name) {
      return res
        .status(HttpStatus.BAD_REQUEST)
        .json({ error: 'A department name is 1 to 60 characters.' });
    }
    const current = await this.find(account.accountId, id);
    if (!current) {
      return res
        .status(HttpStatus.NOT_FOUND)
        .json({ error: 'Department not found' });
    }
    if (await this.nameTaken(account.accountId, name, id)) {
      return res
        .status(HttpStatus.CONFLICT)
        .json({ error: `There is already a department called "${name}".` });
    }
    await this.prisma.departments.update({ where: { id }, data: { name } });
    await recordAccountAudit(this.prisma, {
      accountId: account.accountId,
      actorUserId: account.userId,
      action: 'department.renamed',
      summary: `Department "${current.name}" renamed to "${name}"`,
      detail: { department_id: id },
    });
    return res.status(HttpStatus.OK).json({ id, name });
  }

  /**
   * DELETE /account/departments/:id — members and chats in it fall back to
   * no department (FK ON DELETE SET NULL): chats join the shared queue,
   * and a department-scoped member then sees only that queue and their own
   * chats until an admin places them again. Nothing becomes invisible to
   * admins.
   */
  @Delete('departments/:id')
  @RequireRole('admin')
  async remove(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('id') id: string,
    @Res() res: Response,
  ) {
    if (!UUID_RE.test(id)) {
      return res.status(HttpStatus.BAD_REQUEST).json({ error: 'Invalid id' });
    }
    const current = await this.find(account.accountId, id);
    if (!current) {
      return res
        .status(HttpStatus.NOT_FOUND)
        .json({ error: 'Department not found' });
    }
    await this.prisma.departments.delete({ where: { id } });
    await recordAccountAudit(this.prisma, {
      accountId: account.accountId,
      actorUserId: account.userId,
      action: 'department.deleted',
      summary: `Department "${current.name}" deleted`,
      detail: { department_id: id },
    });
    return res.status(HttpStatus.OK).json({ ok: true });
  }

  /**
   * PUT /account/members/:userId/scope { department_id?, inbox_scope? }
   * Keys left out keep their value; department_id null clears it.
   */
  @Put('members/:userId/scope')
  @RequireRole('admin')
  async setScope(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('userId') userId: string,
    @Body() body: { department_id?: unknown; inbox_scope?: unknown },
    @Res() res: Response,
  ) {
    if (!UUID_RE.test(userId)) {
      return res
        .status(HttpStatus.BAD_REQUEST)
        .json({ error: 'Invalid user id' });
    }
    const target = await this.prisma.account_members.findUnique({
      where: {
        account_id_user_id: { account_id: account.accountId, user_id: userId },
      },
      select: { role: true, department_id: true, inbox_scope: true },
    });
    if (!target) {
      return res
        .status(HttpStatus.NOT_FOUND)
        .json({ error: 'Member not found' });
    }

    let scope = target.inbox_scope as InboxScope;
    if (body?.inbox_scope !== undefined) {
      if (!INBOX_SCOPES.includes(body.inbox_scope as InboxScope)) {
        return res.status(HttpStatus.BAD_REQUEST).json({
          error: "inbox_scope must be 'all', 'department' or 'assigned'",
        });
      }
      scope = body.inbox_scope as InboxScope;
    }

    let departmentId = target.department_id;
    if (body?.department_id !== undefined) {
      if (body.department_id === null || body.department_id === '') {
        departmentId = null;
      } else if (
        typeof body.department_id !== 'string' ||
        !UUID_RE.test(body.department_id) ||
        !(await this.find(account.accountId, body.department_id))
      ) {
        return res
          .status(HttpStatus.BAD_REQUEST)
          .json({ error: 'Pick a department from this workspace.' });
      } else {
        departmentId = body.department_id;
      }
    }

    if (scope === 'department' && !departmentId) {
      return res.status(HttpStatus.BAD_REQUEST).json({
        error: 'Put them in a department before limiting them to it.',
      });
    }

    await this.prisma.account_members.update({
      where: {
        account_id_user_id: { account_id: account.accountId, user_id: userId },
      },
      data: {
        department_id: departmentId,
        inbox_scope: scope,
        updated_at: new Date(),
      },
    });
    await recordAccountAudit(this.prisma, {
      accountId: account.accountId,
      actorUserId: account.userId,
      action: 'member.scope_changed',
      targetUserId: userId,
      summary: `Inbox: ${scope}; department: ${departmentId ?? 'none'}`,
      detail: {
        from: {
          inbox_scope: target.inbox_scope,
          department_id: target.department_id,
        },
        to: { inbox_scope: scope, department_id: departmentId },
        // Owners and admins see every chat whatever this says.
        effective:
          target.role === 'owner' || target.role === 'admin' ? 'all' : scope,
      },
    });
    return res.status(HttpStatus.OK).json({
      ok: true,
      department_id: departmentId,
      inbox_scope: scope,
    });
  }

  private find(accountId: string, id: string) {
    return this.prisma.departments.findFirst({
      where: { id, account_id: accountId },
      select: { id: true, name: true },
    });
  }

  private async nameTaken(accountId: string, name: string, exceptId?: string) {
    const hit = await this.prisma.departments.findFirst({
      where: {
        account_id: accountId,
        name: { equals: name, mode: 'insensitive' },
        ...(exceptId ? { id: { not: exceptId } } : {}),
      },
      select: { id: true },
    });
    return !!hit;
  }
}
