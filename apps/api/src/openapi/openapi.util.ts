/**
 * OpenAPI from Nest's own route metadata — no @nestjs/swagger, no DTO
 * decorators. What it can know, it states exactly: every route, its method,
 * its path parameters, which credential it takes, and the role or API scope
 * it demands. What it cannot know (request and response bodies: this API
 * validates by hand, not by DTO class) it leaves open rather than guessing.
 * docs/mobile-api-map.md says which body each mobile call sends.
 */

export type Auth =
  'supabase' | 'supabase_user' | 'api_key' | 'internal' | 'public';

export interface RouteInfo {
  method: string; // lower-case HTTP verb
  path: string; // Nest form, e.g. /account/members/:userId
  controller: string;
  handler: string;
  auth: Auth;
  role?: string;
  scope?: string;
}

const VERBS = ['get', 'post', 'put', 'delete', 'patch', 'options', 'head'];

/** Nest's RequestMethod enum order. ALL (5) and SEARCH are not exported. */
export const REQUEST_METHODS = [
  'get',
  'post',
  'put',
  'delete',
  'patch',
  'all',
  'options',
  'head',
];

export function joinPath(prefix: string | string[], path: string | string[]) {
  const first = (v: string | string[]) => (Array.isArray(v) ? (v[0] ?? '') : v);
  const parts = [first(prefix), first(path)]
    .map((p) => p.replace(/^\/+|\/+$/g, ''))
    .filter(Boolean);
  return '/' + parts.join('/');
}

/** /a/:id/b → /a/{id}/b, and the parameter names in order. */
export function toOpenApiPath(path: string): {
  path: string;
  params: string[];
} {
  const params: string[] = [];
  const out = path.replace(/:([A-Za-z0-9_]+)\??/g, (_m, name: string) => {
    params.push(name);
    return `{${name}}`;
  });
  return { path: out, params };
}

/**
 * The ai-reply bridge checks its secret inside the handler rather than in
 * a guard, so every `/internal` route is classed by path as well.
 */
export function authFromGuards(guardNames: string[], path = ''): Auth {
  if (
    guardNames.includes('InternalDispatchGuard') ||
    /(^|\/)internal(\/|$)/.test(path)
  ) {
    return 'internal';
  }
  if (guardNames.includes('ApiKeyGuard')) return 'api_key';
  if (guardNames.includes('SupabaseAuthGuard')) return 'supabase';
  if (guardNames.includes('SupabaseUserGuard')) return 'supabase_user';
  return 'public';
}

const SECURITY: Record<Auth, Record<string, string[]>[]> = {
  supabase: [{ supabaseJwt: [] }, { supabaseCookie: [] }],
  supabase_user: [{ supabaseJwt: [] }, { supabaseCookie: [] }],
  api_key: [{ apiKey: [] }],
  internal: [{ internalSecret: [] }],
  public: [],
};

function tagFor(path: string): string {
  const seg = path.split('/').filter(Boolean);
  if (seg[0] === 'v1') return `v1/${seg[1] ?? ''}`;
  return seg[0] ?? 'root';
}

export function buildOpenApi(
  routes: RouteInfo[],
  info: { title: string; version: string },
) {
  const paths: Record<string, Record<string, unknown>> = {};
  const sorted = [...routes]
    .filter((r) => VERBS.includes(r.method))
    .sort((a, b) =>
      a.path === b.path
        ? a.method.localeCompare(b.method)
        : a.path.localeCompare(b.path),
    );
  for (const r of sorted) {
    const { path, params } = toOpenApiPath(r.path);
    const notes = [
      r.auth === 'supabase'
        ? 'Signed-in member of the active workspace.'
        : r.auth === 'supabase_user'
          ? 'Signed-in user; no workspace needed.'
          : r.auth === 'api_key'
            ? 'Public API key.'
            : r.auth === 'internal'
              ? 'Server-to-server only (x-internal-secret). Not for clients.'
              : 'No credential: webhooks verify their own signature; public pages and health checks.',
      r.role ? `Requires the '${r.role}' role or higher.` : null,
      r.scope ? `Requires the '${r.scope}' API key scope.` : null,
    ].filter(Boolean);
    const op: Record<string, unknown> = {
      operationId: `${r.controller}.${r.handler}`,
      tags: [tagFor(path)],
      description: notes.join(' '),
      security: SECURITY[r.auth],
      responses: {
        '200': { description: 'Success' },
        ...(r.auth !== 'public'
          ? { '401': { description: 'Missing or invalid credential' } }
          : {}),
        ...(r.role || r.scope
          ? { '403': { description: 'Role or scope not sufficient' } }
          : {}),
      },
    };
    if (params.length) {
      op.parameters = params.map((name) => ({
        name,
        in: 'path',
        required: true,
        schema: { type: 'string' },
      }));
    }
    if (['post', 'put', 'patch'].includes(r.method)) {
      op.requestBody = {
        required: false,
        content: { 'application/json': { schema: { type: 'object' } } },
      };
    }
    (paths[path] ??= {})[r.method] = op;
  }
  return {
    openapi: '3.0.3',
    info: {
      ...info,
      description:
        'Generated from the NestJS route table by `npm run openapi` in apps/api. ' +
        'Bodies are not described: the API validates by hand. See docs/public-api.md ' +
        'for the public v1 API and docs/mobile-api-map.md for the mobile app.',
    },
    components: {
      securitySchemes: {
        supabaseJwt: { type: 'http', scheme: 'bearer', bearerFormat: 'JWT' },
        supabaseCookie: {
          type: 'apiKey',
          in: 'cookie',
          name: 'sb-access-token',
        },
        apiKey: {
          type: 'http',
          scheme: 'bearer',
          description: 'Converse360 API key',
        },
        internalSecret: {
          type: 'apiKey',
          in: 'header',
          name: 'x-internal-secret',
        },
      },
    },
    paths,
  };
}
