import { describe, expect, it } from 'vitest';
import { canSuspend } from './account-audit.util';

describe('canSuspend', () => {
  it('never suspends yourself or the owner', () => {
    expect(canSuspend('owner', 'agent', true).ok).toBe(false);
    expect(canSuspend('admin', 'owner', false).ok).toBe(false);
  });
  it('only the owner suspends an admin', () => {
    expect(canSuspend('admin', 'admin', false).ok).toBe(false);
    expect(canSuspend('owner', 'admin', false).ok).toBe(true);
  });
  it('admins suspend agents and viewers; agents suspend nobody', () => {
    expect(canSuspend('admin', 'agent', false).ok).toBe(true);
    expect(canSuspend('admin', 'viewer', false).ok).toBe(true);
    expect(canSuspend('agent', 'viewer', false).ok).toBe(false);
  });
});
