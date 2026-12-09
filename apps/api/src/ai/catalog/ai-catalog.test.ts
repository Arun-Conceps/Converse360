import { describe, expect, it } from 'vitest';
import { aliasLabel, catalogStatus, toCatalogEntries } from './ai-catalog.util';

const row = (o: Record<string, unknown> = {}) => ({
  alias: 'converse-01',
  position: 1,
  name: 'Listen',
  tagline: 'Intent and active listening',
  description: null,
  is_active: true,
  plans: [] as string[],
  tool_policy: 'read_only',
  // Columns the projection must drop even if a caller passes them in.
  provider: 'gemini',
  model: 'secret-model',
  notes: 'internal',
  ...o,
});

describe('AI catalog projection', () => {
  it('labels aliases the way the product names them', () => {
    expect(aliasLabel('converse-06')).toBe('Converse 06');
  });

  it('grades availability: off, plan-gated, open', () => {
    expect(catalogStatus({ is_active: false, plans: [] }, 'GROWTH')).toBe(
      'coming_soon',
    );
    expect(catalogStatus({ is_active: true, plans: [] }, null)).toBe(
      'available',
    );
    expect(
      catalogStatus({ is_active: true, plans: ['GROWTH'] }, 'GROWTH'),
    ).toBe('available');
    expect(
      catalogStatus({ is_active: true, plans: ['GROWTH'] }, 'STARTER'),
    ).toBe('upgrade');
    expect(catalogStatus({ is_active: true, plans: ['GROWTH'] }, null)).toBe(
      'upgrade',
    );
  });

  it('never returns the backing provider or model', () => {
    const [e] = toCatalogEntries([row()], 'GROWTH');
    expect(JSON.stringify(e)).not.toMatch(/gemini|secret-model|internal/);
    expect(Object.keys(e).sort()).toEqual([
      'alias',
      'description',
      'label',
      'name',
      'status',
      'tagline',
      'tool_policy',
    ]);
  });

  it('keeps catalogue order', () => {
    const out = toCatalogEntries(
      [row({ alias: 'converse-02', position: 2, name: 'Think' }), row()],
      null,
    );
    expect(out.map((e) => e.name)).toEqual(['Listen', 'Think']);
  });
});
