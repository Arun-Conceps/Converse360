import { describe, expect, it } from 'vitest';
import {
  canApproveCampaigns,
  canCreateCampaigns,
  cleanCapabilities,
} from './capabilities.util';

describe('C2.0 campaign permissions', () => {
  it('management creates and approves without a grant', () => {
    expect(canCreateCampaigns('owner', [])).toBe(true);
    expect(canApproveCampaigns('admin', [])).toBe(true);
  });
  it('an agent creates campaigns only when granted Campaign Manager', () => {
    expect(canCreateCampaigns('agent', [])).toBe(false);
    expect(canCreateCampaigns('agent', ['campaign_manager'])).toBe(true);
    expect(canApproveCampaigns('agent', ['campaign_manager'])).toBe(false);
    expect(canApproveCampaigns('agent', ['campaign_approver'])).toBe(true);
  });
  it('a viewer never creates or approves, whatever it holds', () => {
    expect(canCreateCampaigns('viewer', ['campaign_manager'])).toBe(false);
    expect(canApproveCampaigns('viewer', ['campaign_approver'])).toBe(false);
  });
  it('rejects unknown capability names outright', () => {
    expect(cleanCapabilities(['campaign_manager', 'campaign_manager'])).toEqual(
      ['campaign_manager'],
    );
    expect(cleanCapabilities(['owner'])).toBeNull();
    expect(cleanCapabilities('campaign_manager')).toBeNull();
  });
});
