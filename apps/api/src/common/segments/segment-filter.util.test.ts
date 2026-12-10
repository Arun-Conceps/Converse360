import { describe, expect, it } from 'vitest';
import {
  normaliseSegmentFilter,
  SegmentFilterError,
} from './segment-filter.util';

const VIP = '11111111-1111-4111-8111-111111111111';
const HOT = '22222222-2222-4222-8222-222222222222';
const tags = {
  listTags: () =>
    Promise.resolve([
      { id: VIP, name: 'VIP' },
      { id: HOT, name: 'Hot lead' },
    ]),
};

describe('normaliseSegmentFilter (C2-02)', () => {
  it('replaces a tag NAME with its id, case-insensitively', async () => {
    const out = await normaliseSegmentFilter(
      { match: 'any', rules: [{ field: 'tag', op: 'has', value: 'hot LEAD' }] },
      tags,
    );
    expect(out.rules).toEqual([{ field: 'tag', op: 'has', value: HOT }]);
  });

  it('keeps an id of this workspace', async () => {
    const out = await normaliseSegmentFilter(
      { rules: [{ field: 'tag', op: 'not_has', value: VIP.toUpperCase() }] },
      tags,
    );
    expect(out.rules).toEqual([{ field: 'tag', op: 'not_has', value: VIP }]);
  });

  it('refuses an unknown name and a foreign id rather than matching nobody', async () => {
    await expect(
      normaliseSegmentFilter(
        { rules: [{ field: 'tag', op: 'has', value: 'Modular kitchen' }] },
        tags,
      ),
    ).rejects.toThrow(SegmentFilterError);
    await expect(
      normaliseSegmentFilter(
        {
          rules: [
            {
              field: 'tag',
              op: 'has',
              value: '33333333-3333-4333-8333-333333333333',
            },
          ],
        },
        tags,
      ),
    ).rejects.toThrow(/No tag with id/);
  });

  it('leaves other fields and incomplete tag rules alone', async () => {
    const rules = [
      { field: 'source', op: 'is', value: 'whatsapp' },
      { field: 'tag', op: 'has', value: '' },
    ];
    const out = await normaliseSegmentFilter({ rules }, tags);
    expect(out.rules).toEqual(rules);
  });

  it('rejects a malformed filter', async () => {
    await expect(normaliseSegmentFilter([], tags)).rejects.toThrow();
    await expect(
      normaliseSegmentFilter({ match: 'some' }, tags),
    ).rejects.toThrow();
    await expect(normaliseSegmentFilter({ rules: {} }, tags)).rejects.toThrow();
  });
});
