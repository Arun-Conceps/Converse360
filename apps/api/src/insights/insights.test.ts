import { describe, expect, it } from 'vitest';
import { summariseCsat, windowDays } from './insights.service';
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
