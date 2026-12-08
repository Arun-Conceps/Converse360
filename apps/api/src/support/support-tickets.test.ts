import { describe, expect, it } from 'vitest';
import { isCustomerVisible, slaTarget } from './support-tickets.service';

describe('slaTarget', () => {
  it('falls back to the desk defaults', () => {
    expect(slaTarget(undefined, 'normal')).toEqual({
      firstResponseMinutes: 480,
      resolutionMinutes: 4320,
    });
  });
  it('reads stored targets and ignores junk', () => {
    expect(
      slaTarget(
        { high: { firstResponseMinutes: 60, resolutionMinutes: -1 } },
        'high',
      ),
    ).toEqual({ firstResponseMinutes: 60, resolutionMinutes: 1440 });
  });
});

describe('isCustomerVisible', () => {
  it('hides internal staff comments and diagnostics', () => {
    expect(isCustomerVisible({ kind: 'comment', data: {} })).toBe(false);
    expect(isCustomerVisible({ kind: 'diagnostic', data: {} })).toBe(false);
    expect(isCustomerVisible({ kind: 'assign', data: {} })).toBe(false);
  });
  it('shows status, resolution and the customer’s own comments', () => {
    expect(isCustomerVisible({ kind: 'status', data: {} })).toBe(true);
    expect(isCustomerVisible({ kind: 'resolution', data: {} })).toBe(true);
    expect(
      isCustomerVisible({ kind: 'comment', data: { from: 'customer' } }),
    ).toBe(true);
  });
});
