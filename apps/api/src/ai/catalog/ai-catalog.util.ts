/**
 * The customer-facing face of `ai_model_catalog` (migration 098): the
 * "Converse 01 Listen … 06 Flow" personas.
 *
 * ⚠️ PROVIDER, MODEL, FALLBACKS, PROMPT VERSION AND NOTES NEVER LEAVE THE
 * SERVER. The aliases exist so a customer chooses a persona, not a vendor;
 * the backing model is ours to move. This projection is the only shape the
 * table is served in.
 *
 * ⚠️ The agent runtime does NOT read this table yet (see CLAUDE.md), so a
 * persona being "available" is a catalogue fact, not a routing one. The
 * response says so in `runtime_note` and the app repeats it.
 */
export interface CatalogRow {
  alias: string;
  position: number;
  name: string;
  tagline: string;
  description: string | null;
  is_active: boolean;
  plans: string[];
  tool_policy: string;
}

export interface CatalogEntry {
  alias: string;
  /** "Converse 01" — the number is part of the product name. */
  label: string;
  name: string;
  tagline: string;
  description: string | null;
  /** live = switched on by Converse360 AND included in this plan. */
  status: 'available' | 'upgrade' | 'coming_soon';
  /** none | read_only | permissioned — what it may DO, in plain terms. */
  tool_policy: string;
}

export const RUNTIME_NOTE =
  'Your agents currently run on the model set under Provider & credits. ' +
  'Choosing a Converse persona per agent is coming.';

export function aliasLabel(alias: string): string {
  const n = /^converse-(\d{2})$/.exec(alias)?.[1];
  return n ? `Converse ${n}` : alias;
}

export function catalogStatus(
  row: Pick<CatalogRow, 'is_active' | 'plans'>,
  planName: string | null,
): CatalogEntry['status'] {
  if (!row.is_active) return 'coming_soon';
  if (row.plans.length === 0) return 'available';
  return planName && row.plans.includes(planName) ? 'available' : 'upgrade';
}

export function toCatalogEntries(
  rows: CatalogRow[],
  planName: string | null,
): CatalogEntry[] {
  return [...rows]
    .sort((a, b) => a.position - b.position)
    .map((r) => ({
      alias: r.alias,
      label: aliasLabel(r.alias),
      name: r.name,
      tagline: r.tagline,
      description: r.description,
      status: catalogStatus(r, planName),
      tool_policy: r.tool_policy,
    }));
}
