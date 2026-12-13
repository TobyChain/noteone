#!/usr/bin/env node
/**
 * Bundle the NoteOne server into a self-contained directory for packaging
 * inside the macOS .app:
 *
 *   bundle/
 *     server.mjs            — esbuild single-file bundle (ESM, node platform)
 *     mcp.mjs               — bundled stdio MCP proxy for the local REST API
 *     node_modules/         — only @electric-sql/* (PGlite WASM assets can't be inlined)
 *     drizzle/              — migration files (applied on first embedded boot)
 *     public/               — /wechat config page
 *     config.schema.json    — newlore config schema
 *     data/                 — pipeline data assets (ccf_conferences.yaml)
 *
 * Usage: node scripts/bundle.mjs
 */
import { build } from "esbuild";
import { cpSync, mkdirSync, rmSync } from "fs";
import { fileURLToPath } from "url";
import { dirname, join } from "path";

const ROOT = dirname(dirname(fileURLToPath(import.meta.url)));
const OUT = join(ROOT, "bundle");

rmSync(OUT, { recursive: true, force: true });
mkdirSync(OUT, { recursive: true });

const buildOptions = {
  bundle: true,
  platform: "node",
  format: "esm",
  target: "node20",
  external: ["@electric-sql/pglite", "@electric-sql/pglite-pgvector"],
  // Express and several dependencies are CJS; provide require() for ESM bundles.
  banner: {
    js: "import { createRequire } from 'node:module'; const require = createRequire(import.meta.url);",
  },
  logLevel: "info",
};

await Promise.all([
  build({
    ...buildOptions,
    entryPoints: [join(ROOT, "src/index.ts")],
    outfile: join(OUT, "server.mjs"),
  }),
  build({
    ...buildOptions,
    entryPoints: [join(ROOT, "src/mcp-api.ts")],
    outfile: join(OUT, "mcp.mjs"),
  }),
]);

// PGlite (WASM + extension tarballs) must stay as real packages on disk.
for (const pkg of ["@electric-sql/pglite", "@electric-sql/pglite-pgvector"]) {
  cpSync(join(ROOT, "node_modules", pkg), join(OUT, "node_modules", pkg), { recursive: true });
}

cpSync(join(ROOT, "drizzle"), join(OUT, "drizzle"), { recursive: true });
cpSync(join(ROOT, "public"), join(OUT, "public"), { recursive: true });
cpSync(join(ROOT, ".newlore/config.schema.json"), join(OUT, "config.schema.json"));
cpSync(join(ROOT, "src/services/newlore/pipeline/data"), join(OUT, "data"), { recursive: true });
cpSync(join(ROOT, "src/services/notty/resources"), join(OUT, "notty-resources"), { recursive: true });

console.log(`bundle ready at ${OUT}`);
