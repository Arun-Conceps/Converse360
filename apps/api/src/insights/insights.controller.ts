import {
  Body,
  Controller,
  Get,
  Param,
  ParseUUIDPipe,
  Post,
  Put,
  Query,
  UseGuards,
} from '@nestjs/common';
import { SupabaseAuthGuard } from '../auth/guards/supabase-auth.guard';
import { CurrentAccount } from '../auth/decorators/current-account.decorator';
import { RequireRole } from '../auth/decorators/require-role.decorator';
import type { SupabaseAccountContext } from '../auth/types/account-context.type';
import { InsightsService, windowDays } from './insights.service';
import { PrismaService } from '../prisma/prisma.service';
import { assertConversationVisible } from '../common/conversations/conversation-access.util';

/**
 * Service metrics and agent presence for the C2.0 mobile app.
 *
 *   GET  /insights/response-times?days=7   — any member (own + team view)
 *   GET  /insights/csat?days=30            — any member
 *   GET  /insights/csat/conversations/:id  — latest rating of one thread
 *   POST /insights/csat/request            — agent+, sends the 3-button ask
 *   GET  /insights/availability            — the caller's own status
 *   PUT  /insights/availability            — set it (any member)
 */
@Controller('insights')
@UseGuards(SupabaseAuthGuard)
export class InsightsController {
  constructor(
    private readonly insights: InsightsService,
    private readonly prisma: PrismaService,
  ) {}

  @Get('response-times')
  responseTimes(
    @CurrentAccount() account: SupabaseAccountContext,
    @Query('days') days?: string,
  ) {
    return this.insights.responseTimes(account.accountId, windowDays(days, 7));
  }

  @Get('csat')
  csat(
    @CurrentAccount() account: SupabaseAccountContext,
    @Query('days') days?: string,
  ) {
    return this.insights.csat(account.accountId, windowDays(days, 30));
  }

  @Get('csat/conversations/:id')
  csatForConversation(
    @CurrentAccount() account: SupabaseAccountContext,
    @Param('id', ParseUUIDPipe) id: string,
  ) {
    return this.insights.csatForConversation(account.accountId, id);
  }

  @Post('csat/request')
  @RequireRole('agent')
  async requestCsat(
    @CurrentAccount() account: SupabaseAccountContext,
    @Body() body: { conversation_id?: string },
  ) {
    await assertConversationVisible(
      this.prisma,
      account,
      String(body?.conversation_id ?? '') || null,
    );
    return this.insights.requestCsat(
      account.accountId,
      account.userId,
      String(body?.conversation_id ?? ''),
    );
  }

  @Get('availability')
  getAvailability(@CurrentAccount() account: SupabaseAccountContext) {
    return this.insights.getAvailability(account.accountId, account.userId);
  }

  @Put('availability')
  setAvailability(
    @CurrentAccount() account: SupabaseAccountContext,
    @Body() body: { availability?: string },
  ) {
    return this.insights.setAvailability(
      account.accountId,
      account.userId,
      body?.availability,
    );
  }
}
