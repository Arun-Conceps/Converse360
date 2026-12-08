import {
  Body,
  Controller,
  Get,
  Param,
  ParseIntPipe,
  Post,
  UseGuards,
} from '@nestjs/common';
import { SupabaseAuthGuard } from '../auth/guards/supabase-auth.guard';
import { CurrentAccount } from '../auth/decorators/current-account.decorator';
import type { SupabaseAccountContext } from '../auth/types/account-context.type';
import { SupportTicketsService } from './support-tickets.service';

/**
 * /support/tickets — every role may file and follow a ticket (C2.0
 * handoff). Viewers included: "something is broken" is not a privilege.
 */
@Controller('support/tickets')
@UseGuards(SupabaseAuthGuard)
export class SupportTicketsController {
  constructor(private readonly tickets: SupportTicketsService) {}

  @Get()
  async list(@CurrentAccount() account: SupabaseAccountContext) {
    return { tickets: await this.tickets.list(account.accountId) };
  }

  @Post()
  async create(
    @CurrentAccount() account: SupabaseAccountContext,
    @Body() body: Record<string, unknown>,
  ) {
    return this.tickets.create(
      account.accountId,
      account.account?.name ?? '',
      account.userId,
      body ?? {},
    );
  }

  @Get(':number')
  async get(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('number', ParseIntPipe) number: number,
  ) {
    return this.tickets.get(account.accountId, number);
  }

  @Post(':number/comments')
  async comment(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('number', ParseIntPipe) number: number,
    @Body() body: { body?: unknown },
  ) {
    return this.tickets.comment(
      account.accountId,
      account.userId,
      number,
      body?.body,
    );
  }
}
