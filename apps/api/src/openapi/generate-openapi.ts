/**
 * `npm run openapi` (apps/api): writes docs/openapi.json.
 *
 * Boots the module graph in PREVIEW mode — Nest resolves the graph but
 * instantiates no provider, so no database, Redis or Meta credential is
 * touched — then reads each controller's route metadata.
 */
import 'reflect-metadata';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { NestFactory } from '@nestjs/core';
import {
  GUARDS_METADATA,
  METHOD_METADATA,
  PATH_METADATA,
} from '@nestjs/common/constants';
import { AppModule } from '../app.module';
import { REQUIRE_ROLE_KEY } from '../auth/decorators/require-role.decorator';
import { REQUIRE_SCOPE_KEY } from '../auth/decorators/require-scope.decorator';
import {
  REQUEST_METHODS,
  authFromGuards,
  buildOpenApi,
  joinPath,
  type RouteInfo,
} from './openapi.util';

type Ctor = { name: string; prototype: Record<string, unknown> };
type Container = {
  getModules(): Map<
    string,
    { controllers: Map<unknown, { metatype: Ctor | null }> }
  >;
};

function guardNames(target: object): string[] {
  const g = (Reflect.getMetadata(GUARDS_METADATA, target) ?? []) as Array<{
    name?: string;
  }>;
  return g.map((x) => x?.name ?? '');
}

/** apps/api, wherever the build put this file (dist/src/openapi today). */
function findApiRoot(from: string): string {
  let dir = from;
  for (let i = 0; i < 6; i++) {
    const f = resolve(dir, 'package.json');
    if (
      existsSync(f) &&
      (JSON.parse(readFileSync(f, 'utf8')) as { name?: string }).name === 'api'
    ) {
      return dir;
    }
    dir = resolve(dir, '..');
  }
  throw new Error('apps/api not found above ' + from);
}

async function main() {
  const app = await NestFactory.create(AppModule, {
    preview: true,
    logger: false,
  });
  const container = (app as unknown as { container: Container }).container;
  const routes: RouteInfo[] = [];
  const seen = new Set<Ctor>();
  for (const mod of container.getModules().values()) {
    for (const wrapper of mod.controllers.values()) {
      const cls = wrapper.metatype;
      if (!cls || seen.has(cls)) continue;
      seen.add(cls);
      const prefix = (Reflect.getMetadata(PATH_METADATA, cls) ?? '') as
        string | string[];
      const classGuards = guardNames(cls);
      for (const key of Object.getOwnPropertyNames(cls.prototype)) {
        const fn = cls.prototype[key];
        if (key === 'constructor' || typeof fn !== 'function') continue;
        const path = Reflect.getMetadata(PATH_METADATA, fn) as
          string | string[] | undefined;
        const m = Reflect.getMetadata(METHOD_METADATA, fn) as
          number | undefined;
        if (path === undefined || m === undefined) continue;
        const full = joinPath(prefix, path);
        routes.push({
          method: REQUEST_METHODS[m] ?? 'get',
          path: full,
          controller: cls.name,
          handler: key,
          auth: authFromGuards([...classGuards, ...guardNames(fn)], full),
          role: (Reflect.getMetadata(REQUIRE_ROLE_KEY, fn) ??
            Reflect.getMetadata(REQUIRE_ROLE_KEY, cls)) as string | undefined,
          scope: (Reflect.getMetadata(REQUIRE_SCOPE_KEY, fn) ??
            Reflect.getMetadata(REQUIRE_SCOPE_KEY, cls)) as string | undefined,
        });
      }
    }
  }
  await app.close();
  const apiRoot = findApiRoot(__dirname);
  const pkg = JSON.parse(
    readFileSync(resolve(apiRoot, 'package.json'), 'utf8'),
  ) as { version?: string };
  const doc = buildOpenApi(routes, {
    title: 'Converse360 API',
    version: pkg.version ?? '0.0.0',
  });
  const out = resolve(apiRoot, '../../docs/openapi.json');
  writeFileSync(out, JSON.stringify(doc, null, 2) + '\n');
  console.log(
    `${routes.length} routes, ${Object.keys(doc.paths).length} paths -> ${out}`,
  );
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
