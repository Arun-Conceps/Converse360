import { Body, Controller, Get, Post, UseGuards } from '@nestjs/common';
import { SupabaseAuthGuard } from '../../auth/guards/supabase-auth.guard';
import { RequireRole } from '../../auth/decorators/require-role.decorator';
import { CurrentAccount } from '../../auth/decorators/current-account.decorator';
import type { SupabaseAccountContext } from '../../auth/types/account-context.type';
import { AutopayService } from '../services/autopay.service';

/**
 * Settings → Plan & billing → Autopay switch (web and the Flutter app).
 *
 * Owner-only for the same reason as every plan payment route: the
 * workspace's subscription row is `accounts.owner_user_id`'s, and the
 * service resolves it from there rather than from the caller.
 */
@Controller('subscription/razorpay/autopay')
@UseGuards(SupabaseAuthGuard)
export class AutopayController {
  constructor(private readonly autopay: AutopayService) {}

  /** GET — the switch's current position and what it would charge. */
  @Get()
  @RequireRole('owner')
  state(@CurrentAccount() account: SupabaseAccountContext) {
    return this.autopay.getState(account.accountId);
  }

  /** POST enable — create the mandate; the client then has it authorised. */
  @Post('enable')
  @RequireRole('owner')
  enable(
    @CurrentAccount() account: SupabaseAccountContext,
    @Body() body: { billingCycle?: string },
  ) {
    return this.autopay.enable(account.accountId, body?.billingCycle);
  }

  /** POST verify — Razorpay Checkout's signed success callback (web). */
  @Post('verify')
  @RequireRole('owner')
  verify(
    @CurrentAccount() account: SupabaseAccountContext,
    @Body()
    body: { subscriptionId?: string; paymentId?: string; signature?: string },
  ) {
    return this.autopay.verify(account.accountId, body ?? {});
  }

  /** POST disable — back to manual pay; the paid period is kept. */
  @Post('disable')
  @RequireRole('owner')
  disable(@CurrentAccount() account: SupabaseAccountContext) {
    return this.autopay.disable(account.accountId);
  }
}
