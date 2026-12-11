/**
 * Normalise a dynamic segment's filter before it is stored.
 *
 * `contact_matches_segment_rule()` (migration 076) matches a tag rule on
 * the tag's ID and answers FALSE for anything that is not a uuid. A filter
 * written with a tag NAME — the natural thing for an integrator to send —
 * therefore saved fine and matched nobody, and "0 recipients" reads as an
 * empty audience rather than a bug (mobile QA cycle 2, C2-02). The same
 * silence hid a tag id from another workspace.
 *
 * So a tag rule's value is resolved here: an id must be a tag of this
 * workspace; a name is looked up (case-insensitive) and replaced by its
 * id; anything else is refused with a sentence naming the tag. Other
 * fields pass through untouched — SQL remains the authority on them.
 */

export interface TagLookup {
  /** Tags of the workspace, for resolving names and checking ids. */
  listTags(): Promise<{ id: string; name: string }[]>;
}

export class SegmentFilterError extends Error {}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function normaliseSegmentFilter(
  filter: unknown,
  tags: TagLookup,
): Promise<Record<string, unknown>> {
  if (filter === null || filter === undefined) return {};
  if (typeof filter !== 'object' || Array.isArray(filter)) {
    throw new SegmentFilterError('filter must be an object');
  }
  const f = { ...(filter as Record<string, unknown>) };

  if (f.match !== undefined && f.match !== 'all' && f.match !== 'any') {
    throw new SegmentFilterError('filter.match must be "all" or "any"');
  }
  if (f.rules === undefined) return f;
  if (!Array.isArray(f.rules)) {
    throw new SegmentFilterError('filter.rules must be an array');
  }

  // `operator` is the natural spelling and SQL reads only `op`, so a rule
  // written with it was dropped as incomplete and the segment matched
  // nobody (C2-02, 1.6.2 retest). Rename it rather than refuse it.
  f.rules = (f.rules as unknown[]).map((raw): unknown => {
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return raw;
    const { operator, ...rule } = raw as Record<string, unknown>;
    if (operator === undefined) return raw;
    return rule.op === undefined ? { ...rule, op: operator } : rule;
  });

  const needsTags = (f.rules as unknown[]).some(
    (r) =>
      r && typeof r === 'object' && (r as { field?: unknown }).field === 'tag',
  );
  if (!needsTags) return f;

  const all = await tags.listTags();
  const byId = new Map(all.map((t) => [t.id.toLowerCase(), t.id]));
  const byName = new Map(all.map((t) => [t.name.trim().toLowerCase(), t.id]));

  f.rules = (f.rules as unknown[]).map((raw): unknown => {
    if (!raw || typeof raw !== 'object') return raw;
    const rule = raw as Record<string, unknown>;
    if (rule.field !== 'tag') return rule;
    const value = typeof rule.value === 'string' ? rule.value.trim() : '';
    if (!value) return rule; // incomplete: SQL drops it, by design
    const id = UUID.test(value)
      ? byId.get(value.toLowerCase())
      : byName.get(value.toLowerCase());
    if (!id) {
      throw new SegmentFilterError(
        UUID.test(value)
          ? `No tag with id ${value} in this workspace`
          : `No tag named "${value}" in this workspace`,
      );
    }
    return { ...rule, value: id };
  });
  return f;
}
