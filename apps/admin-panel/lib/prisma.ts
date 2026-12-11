import 'server-only';

import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '@prisma/client';

import { databaseUrl } from '@/lib/env';

/**
 * The panel's Prisma client.
 *
 * Schema comes from `@repo/database` (packages/database) — the same one the
 * NestJS api is typed against, so there is exactly one definition of the
 * database in this monorepo. Only the connection setup is per-app, because the
 * lifecycles differ: Nest binds a client to a module, Next.js has to survive
 * hot reloads without opening a new pool on every edit.
 */

const globalForPrisma = globalThis as unknown as {
  adminPrisma?: PrismaClient;
};

function createClient(): PrismaClient {
  return new PrismaClient({
    adapter: new PrismaPg({ connectionString: databaseUrl() }),
  });
}

function client(): PrismaClient {
  // One pool per process, and it survives hot reloads in dev.
  globalForPrisma.adminPrisma ??= createClient();
  return globalForPrisma.adminPrisma;
}

/**
 * Created on FIRST USE, not on import.
 *
 * `next build` imports every route to collect its configuration, and an
 * eager client read DATABASE_URL at that moment, so the Docker build failed
 * ("Failed to collect configuration for /export/clients") wherever the
 * database URL is — correctly — only supplied at run time through
 * docker-compose's env_file. A missing URL still fails loudly, on the first
 * query instead of during the build.
 */
export const prisma: PrismaClient = new Proxy({} as PrismaClient, {
  get(_target, prop) {
    const c = client();
    const value = Reflect.get(c, prop, c);
    return typeof value === 'function' ? value.bind(c) : value;
  },
});
