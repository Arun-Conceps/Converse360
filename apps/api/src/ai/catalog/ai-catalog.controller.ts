import { Controller, Get, UseGuards } from '@nestjs/common';
import { SupabaseAuthGuard } from '../../auth/guards/supabase-auth.guard';
import { CurrentAccount } from '../../auth/decorators/current-account.decorator';
import type { SupabaseAccountContext } from '../../auth/types/account-context.type';
import { PrismaService } from '../../prisma/prisma.service';
import { RUNTIME_NOTE, toCatalogEntries } from './ai-catalog.util';

@Controller('ai')
@UseGuards(SupabaseAuthGuard)
export class AiCatalogController {
  constructor(private readonly prisma: PrismaService) {}

  /**
   * GET /ai/catalog — the Converse 01–06 personas, as any member may see
   * them. The select below IS the redaction: provider/model columns are
   * never read, so they cannot be returned by accident.
   */
  @Get('catalog')
  async catalog(@CurrentAccount() account: SupabaseAccountContext) {
    const [rows, owner] = await Promise.all([
      this.prisma.ai_model_catalog.findMany({
        select: {
          alias: true,
          position: true,
          name: true,
          tagline: true,
          description: true,
          is_active: true,
          plans: true,
          tool_policy: true,
        },
      }),
      // The plan is the WORKSPACE's: resolved through its owner, like
      // every other entitlement (see owned-account.util.ts).
      this.prisma.account.findUnique({
        where: { id: account.accountId },
        select: { ownerUserId: true },
      }),
    ]);
    const sub = owner?.ownerUserId
      ? await this.prisma.user_subscriptions.findUnique({
          where: { user_id: owner.ownerUserId },
          select: { subscription_plans: { select: { name: true } } },
        })
      : null;
    return {
      models: toCatalogEntries(rows, sub?.subscription_plans?.name ?? null),
      runtime_note: RUNTIME_NOTE,
    };
  }
}
