#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";

const targetArg = process.argv[2];
if (!targetArg) {
  console.error("Usage: node scripts/patch-playwright.mjs <release-root-or-coreBundle.js>");
  process.exit(1);
}

const bundlePath = fs.statSync(targetArg).isDirectory()
  ? path.join(targetArg, "app/web-modules/node_modules/playwright-core/lib/coreBundle.js")
  : targetArg;

if (!fs.existsSync(bundlePath)) {
  console.log(`[patch-playwright] Skipped (file not found): ${bundlePath}`);
  process.exit(0);
}

const original = fs.readFileSync(bundlePath, "utf8");

// Target the three Linux-only cache/session directory checks in playwright-core's coreBundle.js
// so Termux's native Node (process.platform === "android") resolves XDG_CACHE_HOME / ~/.cache.
const patterns = [
  {
    name: "defaultCacheDirectory",
    from: /((?:defaultCacheDirectory\d*\s*=\s*\(\(\)\s*=>|function computeDefaultCacheDirectory\d*\(\))\s*\{\r?\n\s*)if \(process\.platform === "linux"\)/g,
    to: '$1if (process.platform === "linux" || process.platform === "android")',
  },
  {
    name: "PWTEST_DAEMON_SESSION_DIR",
    from: /(let localCacheDir;\r?\n\s*)if \(process\.platform === "linux"\)/g,
    to: '$1if (process.platform === "linux" || process.platform === "android")',
  },
];

let patched = original;
let totalReplacements = 0;

for (const { name, from, to } of patterns) {
  let count = 0;
  patched = patched.replace(from, (...args) => {
    count += 1;
    const prefix = args[1];
    return to.replace("$1", prefix);
  });
  totalReplacements += count;
  if (count > 0) {
    console.log(`[patch-playwright] Patched ${count} occurrence(s) for ${name}`);
  }
}

if (patched === original) {
  const alreadyPatched = (
    original.match(/process\.platform === "linux" \|\| process\.platform === "android"/g) || []
  ).length;
  if (alreadyPatched > 0) {
    console.log(`[patch-playwright] Already patched (${alreadyPatched} android check(s) present).`);
    process.exit(0);
  }
  console.error(
    `[patch-playwright] No matching patterns found in ${bundlePath}. Upstream bundle format may have changed.`
  );
  process.exit(2);
}

fs.writeFileSync(bundlePath, patched, "utf8");
console.log(`[patch-playwright] Done (${totalReplacements} replacement(s)): ${bundlePath}`);
