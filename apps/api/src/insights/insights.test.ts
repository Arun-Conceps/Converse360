import { describe, expect, it } from 'vitest';
import { metricsWindow, summariseCsat, windowDays } from './insights.service';
import { needsApproval } from '../whatsapp/services/dashboard-broadcast.service';

describe('windowDays', () => {
  it('clamps to 1..90 with a fallback', () => {
    expect(windowDays(undefined, 7)).toBe(7);
    expect(windowDays('0', 7)).toBe(7);
    expect(windowDays('30')).toBe(30);
    expect(windowDays('400')).toBe(90);
  });
});

describe('summariseCsat', () => {
  it('reports nothing rather than zero when nobody rated', () => {
    expect(summariseCsat([])).toEqual({
      rated: 0,
      avg_score: null,
      csat_pct: null,
    });
  });
  it('counts 4 and 5 as satisfied', () => {
    expect(summariseCsat([5, 3, 1, 5])).toEqual({
      rated: 4,
      avg_score: 3.5,
      csat_pct: 50,
    });
  });
});

describe('needsApproval', () => {
  it('off never holds a broadcast', () => {
    expect(needsApproval('off', 'agent')).toBe(false);
  });
  it('agents mode holds agents and viewers, not admins', () => {
    expect(needsApproval('agents', 'agent')).toBe(true);
    expect(needsApproval('agents', 'admin')).toBe(false);
    expect(needsApproval('agents', 'owner')).toBe(false);
  });
  it('everyone mode holds every role', () => {
    expect(needsApproval('everyone', 'owner')).toBe(true);
  });
});

describe('needsApproval spend threshold (migration 113)', () => {
  const policy = {
    mode: 'off' as const,
    approvalAboveRecipients: 1000,
    maxRecipients: null,
  };
  it('holds a large campaign from ANY role, even with approval off', () => {
    expect(needsApproval(policy, 'owner', 1001)).toBe(true);
  });
  it('lets a campaign at or under the threshold through', () => {
    expect(needsApproval(policy, 'agent', 1000)).toBe(false);
  });
});

describe('metricsWindow (C2-09: service quality follows a custom range)', () => {
  const now = new Date('2026-12-10T09:00:00Z');

  it('uses from/to, with `to` inclusive', () => {
    const w = metricsWindow({ from: '2026-11-01', to: '2026-11-30' }, 7, now);
    expect(w.since.toISOString()).toBe('2026-11-01T00:00:00.000Z');
    expect(w.until.toISOString()).toBe('2026-12-01T00:00:00.000Z');
    expect(w.days).toBe(30);
  });

  it('never ends after now', () => {
    const w = metricsWindow({ from: '2026-12-01', to: '2026-12-31' }, 7, now);
    expect(w.until).toEqual(now);
  });

  it('falls back to days when the range is missing, malformed or reversed', () => {
    for (const q of [
      { days: '30' },
      { from: '2026-13-45', to: '2026-12-01', days: '30' },
      { from: '2026-12-05', to: '2026-12-01', days: '30' },
    ]) {
      const w = metricsWindow(q, 7, now);
      expect(w.days).toBe(30);
      expect(w.until).toEqual(now);
    }
  });

  it('prefers since/until instants (the phone local midnights)', () => {
    const w = metricsWindow(
      {
        since: '2026-10-31T18:30:00.000Z',
        until: '2026-11-30T18:30:00.000Z',
        from: '2020-01-01',
        to: '2020-01-02',
      },
      7,
      now,
    );
    expect(w.since.toISOString()).toBe('2026-10-31T18:30:00.000Z');
    expect(w.until.toISOString()).toBe('2026-11-30T18:30:00.000Z');
    expect(w.days).toBe(30);
  });

  it('caps a range at 366 days', () => {
    const w = metricsWindow({ from: '2020-01-01', to: '2026-12-01' }, 7, now);
    expect(w.until.getTime() - w.since.getTime()).toBe(366 * 86_400_000);
  });
});
