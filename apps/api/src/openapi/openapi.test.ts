/* eslint-disable @typescript-eslint/no-unsafe-member-access */
import { describe, expect, it } from 'vitest';
import {
  authFromGuards,
  buildOpenApi,
  joinPath,
  toOpenApiPath,
} from './openapi.util';

describe('OpenAPI from route metadata', () => {
  it('joins controller and handler paths', () => {
    expect(joinPath('account', 'members/:userId')).toBe(
      '/account/members/:userId',
    );
    expect(joinPath('', '')).toBe('/');
    expect(joinPath(['v1/me'], '/')).toBe('/v1/me');
  });

  it('turns :params into {params}', () => {
    expect(toOpenApiPath('/a/:id/b/:n')).toEqual({
      path: '/a/{id}/b/{n}',
      params: ['id', 'n'],
    });
  });

  it('classifies the credential, internal before anything else', () => {
    expect(authFromGuards(['SupabaseAuthGuard'])).toBe('supabase');
    expect(authFromGuards(['SupabaseUserGuard'])).toBe('supabase_user');
    expect(authFromGuards(['ApiKeyGuard'])).toBe('api_key');
    expect(authFromGuards(['InternalDispatchGuard'])).toBe('internal');
    expect(authFromGuards([], '/ai/internal/ai-reply')).toBe('internal');
    expect(authFromGuards([], '/webhooks/razorpay')).toBe('public');
    expect(authFromGuards([], '/international')).toBe('public');
  });

  it('states role and scope, and leaves bodies open', () => {
    const doc = buildOpenApi(
      [
        {
          method: 'put',
          path: '/account/members/:userId/scope',
          controller: 'D',
          handler: 'setScope',
          auth: 'supabase',
          role: 'admin',
        },
        {
          method: 'post',
          path: '/v1/messages',
          controller: 'M',
          handler: 'send',
          auth: 'api_key',
          scope: 'messages:send',
        },
        {
          method: 'all',
          path: '/x',
          controller: 'X',
          handler: 'any',
          auth: 'public',
        },
      ],
      { title: 't', version: '1' },
    );
    const put = doc.paths['/account/members/{userId}/scope'].put as Record<
      string,
      any
    >;
    expect(put.description).toContain("'admin'");
    expect(put.parameters[0]).toMatchObject({
      name: 'userId',
      in: 'path',
      required: true,
    });
    expect(put.requestBody.content['application/json'].schema).toEqual({
      type: 'object',
    });
    expect(
      (doc.paths['/v1/messages'].post as Record<string, any>).security,
    ).toEqual([{ apiKey: [] }]);
    // ALL is not an OpenAPI verb: dropped rather than mislabelled.
    expect(doc.paths['/x']).toBeUndefined();
  });
});
