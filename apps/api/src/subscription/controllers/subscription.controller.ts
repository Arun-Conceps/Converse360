import {
  Controller,
  Get,
  HttpStatus,
  HttpException,
  UseGuards,
} from '@nestjs/common';
import { SupabaseAuthGuard } from '../../auth/guards/supabase-auth.guard';
import { CurrentAccount } from '../../auth/decorators/current-account.decorator';
import type { SupabaseAccountContext } from '../../auth/types/account-context.type';
import { SubscriptionService } from '../services/subscription.service';
import { PrismaService } from '../../prisma/prisma.service';
import { RequireRole } from '../../auth/decorators/require-role.decorator';
import { listBillingHistory } from '../billing-payments.util';

@Controller('subscription')
@UseGuards(SupabaseAuthGuard)
export class SubscriptionController {
  constructor(
    private readonly subscriptionService: SubscriptionService,
    private readonly prisma: PrismaService,
  ) {}

  /**
   * GET /subscription/payments — this WORKSPACE's receipts: plan payments
   * (migration 118, recorded from the day it shipped) and AI credit
   * top-ups. Owner and admin: an amount already paid is not a secret from
   * the people who run the workspace, but it is from agents.
   */
  @Get('payments')
  @RequireRole('admin')
  async getPayments(@CurrentAccount() account: SupabaseAccountContext) {
    return {
      payments: await listBillingHistory(this.prisma, account.accountId),
    };
  }

  /**
   * GET /api/subscription
   * Returns current user's subscription details + plan limits.
   */
  @Get()
  async getSubscription(@CurrentAccount() account: SupabaseAccountContext) {
    try {
      const subscription = await this.subscriptionService.getUserSubscription(
        account.userId,
      );
      return { subscription };
    } catch (error) {
      throw new HttpException(
        'Failed to fetch subscription',
        HttpStatus.INTERNAL_SERVER_ERROR,
      );
    }
  }

  /**
   * GET /api/subscription/plans
   * Every selectable plan, cheapest first, straight from the table.
   *
   * The pricing page and the signup wizard both render from this rather
   * than from a hardcoded table in the web app, so a price edited in the
   * admin panel is live immediately instead of at the next deploy.
   */
  @Get('plans')
  async getPlans() {
    try {
      const plans = await this.subscriptionService.listSelectablePlans();
      return { plans };
    } catch (error) {
      throw new HttpException(
        'Failed to fetch plans',
        HttpStatus.INTERNAL_SERVER_ERROR,
      );
    }
  }
}
