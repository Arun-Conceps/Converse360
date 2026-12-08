import type { PrismaService } from '../prisma/prisma.service';

/**
 * C2.0 three-role model (migration 114). The base role still decides
 * everything RLS decides; these grants add the two campaign permissions the
 * handoff separates from it. Pure helpers + one loader, so the rule lives in
 * exactly one place for every route that needs it.
 *
 *   Management       = owner / admin
 *   Agent            = agent (viewer = read-only agent)
 *   Campaign Manager = anyone holding `campaign_manager`
 */
export const CAPABILITIES = ['campaign_manager', 'campaign_approver'] as const;
export type Capability = (typeof CAPABILITIES)[number];

const isManagement = (role: string) => role === 'owner' || role === 'admin';

/** Create, schedule, cancel a campaign. Agents: no by default. */
export function canCreateCampaigns(
  role: string,
  caps: readonly string[],
): boolean {
  if (role === 'viewer') return false;
  return isManagement(role) || caps.includes('campaign_manager');
}

/** Approve or reject a campaign waiting for approval. */
export function canApproveCampaigns(
  role: string,
  caps: readonly string[],
): boolean {
  if (role === 'viewer') return false;
  return isManagement(role) || caps.includes('campaign_approver');
}

/** Pure: keep only known capability names, de-duplicated. */
export function cleanCapabilities(raw: unknown): Capability[] | null {
  if (!Array.isArray(raw)) return null;
  const out = new Set<Capability>();
  for (const v of raw) {
    if (!(CAPABILITIES as readonly string[]).includes(v as string)) return null;
    out.add(v as Capability);
  }
  return [...out];
}

export async function loadCapabilities(
  prisma: PrismaService,
  accountId: string,
  userId: string,
): Promise<string[]> {
  const m = await prisma.account_members.findUnique({
    where: { account_id_user_id: { account_id: accountId, user_id: userId } },
    select: { capabilities: true },
  });
  return m?.capabilities ?? [];
}
