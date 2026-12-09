/* eslint-disable @typescript-eslint/no-unsafe-assignment,
   @typescript-eslint/no-unsafe-member-access --
   vi.fn() mock.calls are untyped; these tests read the Prisma args back. */
import { describe, expect, it, vi } from 'vitest';
import {
  DEFAULT_MESSAGE_RATE_MINOR,
  cleanMinor,
  cleanObjective,
  dedupeByPhone,
  estimateCostMinor,
  spendRefusal,
  templateBlocker,
} from './campaign-preflight.util';
import { BroadcastApprovalService } from './broadcast-approval.service';

describe('campaign preflight arithmetic (migration 115)', () => {
  it('estimates recipients × rate, falling back to the default rate', () => {
    expect(estimateCostMinor(1000, 80)).toBe(80_000);
    expect(estimateCostMinor(10, null)).toBe(10 * DEFAULT_MESSAGE_RATE_MINOR);
    expect(estimateCostMinor(-5, 80)).toBe(0);
  });

  it('refuses above the author cap before the workspace ceiling', () => {
    const base = { estimateMinor: 50_000, currency: 'INR' };
    expect(
      spendRefusal({ ...base, spendCapMinor: 40_000, maxSpendMinor: 10_000 }),
    ).toMatch(/your spend cap of INR 400.00/);
    expect(
      spendRefusal({ ...base, spendCapMinor: null, maxSpendMinor: 10_000 }),
    ).toMatch(/workspace limit of INR 100.00/);
    expect(
      spendRefusal({ ...base, spendCapMinor: 50_000, maxSpendMinor: null }),
    ).toBeNull();
  });

  it('accepts only whole positive minor units', () => {
    expect(cleanMinor(undefined)).toBeNull();
    expect(cleanMinor('')).toBeNull();
    expect(cleanMinor(500)).toBe(500);
    expect(cleanMinor('500')).toBe(500);
    expect(cleanMinor(0)).toBe('bad');
    expect(cleanMinor(4.5)).toBe('bad');
    expect(cleanMinor('ten')).toBe('bad');
  });

  it('accepts only known objectives', () => {
    expect(cleanObjective('promotion')).toBe('promotion');
    expect(cleanObjective(null)).toBeNull();
    expect(cleanObjective('spam')).toBe('bad');
  });

  it('keeps one contact per handset', () => {
    const { kept, duplicates } = dedupeByPhone([
      { id: 'a', phone: '+91 98765 43210' },
      { id: 'b', phone: '919876543210' },
      { id: 'c', phone: '+14155550100' },
    ]);
    expect(kept.map((k) => k.id)).toEqual(['a', 'c']);
    expect(duplicates).toBe(1);
  });

  it('lets only an APPROVED template through', () => {
    expect(templateBlocker('APPROVED')).toBeNull();
    expect(templateBlocker('approved')).toBeNull();
    expect(templateBlocker('PENDING')).toMatch(/waiting/);
    expect(templateBlocker('PAUSED')).toMatch(/paused/);
    expect(templateBlocker('DRAFT')).toMatch(/not been approved/);
  });
});

describe('pause / resume', () => {
  function make(count: number) {
    const prisma = {
      broadcasts: {
        updateMany: vi.fn().mockResolvedValue({ count }),
        findFirst: vi.fn().mockResolvedValue({ id: 'b1' }),
      },
      broadcast_approvals: { create: vi.fn().mockResolvedValue({}) },
    };
    const queue = { enqueueBroadcast: vi.fn().mockResolvedValue(undefined) };
    const svc = new BroadcastApprovalService(
      prisma as never,
      {} as never,
      {} as never,
      queue as never,
    );
    return { svc, prisma, queue };
  }

  it('pauses only a queued or sending campaign, scoped to the account', async () => {
    const { svc, prisma } = make(1);
    await svc.pause('acc', 'u1', 'b1');
    expect(prisma.broadcasts.updateMany.mock.calls[0][0].where).toEqual({
      id: 'b1',
      account_id: 'acc',
      status: { in: ['queued', 'sending'] },
    });
    expect(
      prisma.broadcast_approvals.create.mock.calls[0][0].data.decision,
    ).toBe('paused');
  });

  it('refuses to pause something that is not sending', async () => {
    const { svc, prisma } = make(0);
    await expect(svc.pause('acc', 'u1', 'b1')).rejects.toMatchObject({
      response: { error: expect.stringMatching(/sending can be paused/) },
    });
    expect(prisma.broadcast_approvals.create).not.toHaveBeenCalled();
  });

  it('resumes into sending and re-runs the orchestrator', async () => {
    const { svc, prisma, queue } = make(1);
    await svc.resume('acc', 'u1', 'b1');
    expect(prisma.broadcasts.updateMany.mock.calls[0][0]).toMatchObject({
      where: { id: 'b1', account_id: 'acc', status: 'paused' },
      data: { status: 'sending', paused_at: null },
    });
    expect(queue.enqueueBroadcast).toHaveBeenCalledWith('b1');
  });

  it('does not enqueue when nothing was paused', async () => {
    const { svc, queue } = make(0);
    await expect(svc.resume('acc', 'u1', 'b1')).rejects.toMatchObject({
      response: { error: expect.stringMatching(/not paused/) },
    });
    expect(queue.enqueueBroadcast).not.toHaveBeenCalled();
  });
});
