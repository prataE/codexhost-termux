import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const app = path.join(process.argv[2], "app");
const upstream = "BytePioneer-AI/codex-host";
const channel = "prataE/codexhost-termux";
const notesPrefix = String.raw`github\.com\/BytePioneer-AI\/codex-host\/releases\/tag\/`;
const channelNotes = notesPrefix.replace(upstream.replace("/", "\\/"), channel.replace("/", "\\/"));

// v0.44+ minifies function and local names. Identify the update sites by the
// adjacent option reads, not by their generated identifiers. Never patch all
// platform checks: unrelated code (notably npm) needs the real Android platform.
const pending = new Set(["createHostUpdateCoordinator", "resolveInstalledUpdateContext",
  "createConsoleUpdates", "host repositories", "console repositories"]);
let splitContext = false;
let contextHelpers = 0;
const normalize = '((p, o) => p === "android" && (o.architecture ?? process.arch) === "arm64" ? "linux" : p)';

// v0.62.2 also reads the original platform when validating the installed target.
function updateContextHelper(source) {
  const pattern = /([\w$]+)\s*=\s*(([\w$]+)\.platform\s*\?\?\s*process\.platform)(?=,\s*[\w$]+\s*=\s*\3\.architecture\s*\?\?\s*process\.arch;\s*if\s*\(![\w$]+\(\3\.hostRuntimePath,\s*\1\)\)\s*throw new Error\("Host Runtime path must be absolute"\))/g;
  return source.replace(pattern, (_, variable, platform, options) => {
    if (++contextHelpers > 1) throw Error("Duplicate installed update context helper");
    return variable + "=" + normalize + "(" + platform + ", " + options + ")";
  });
}

function updatePlatform(source, name) {
  const next = String.raw`(?:,\s*|;\s*const\s+)[\w$]+\s*=\s*\1\.`;
  const suffix = name === "resolveInstalledUpdateContext"
    ? "(" + next + String.raw`architecture\s*\?\?\s*process\.arch)?;\s*if\s*\(![\w$]+\.isAbsolute\(\1\.hostRuntimePath\)`
    : next + String.raw`manager\s*\?\?\s*[\w$]+\(\{\s*platform(?::\s*[\w$]+)?(?:\s*,\s*(?:environment(?::\s*[\w$]+)?|\.\.\.\1\.environment\?\{environment:\1\.environment\}:\{\}))?\s*\}\)` + next + "npmRelease\\b";
  const pattern = new RegExp(String.raw`([\w$]+)\.platform\s*\?\?\s*process\.platform(?=${suffix})`, "g");
  const matches = [...source.matchAll(pattern)];
  if (!matches.length) return source;
  if (matches.length !== 1 || !pending.delete(name)) throw Error("Duplicate " + name);
  const [{ index, 0: platform, 1: options }] = matches;
  if (name === "resolveInstalledUpdateContext") splitContext = !matches[0][2];
  return source.slice(0, index) + normalize + "(" + platform + ", " + options + ")" + source.slice(index + platform.length);
}

function once(source, original, replacement) {
  if (source.split(original).length !== 2) throw Error("Unexpected release bundle at " + original);
  return source.replace(original, replacement);
}

function* bundles(directory) {
  for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
    const file = path.join(directory, entry.name);
    if (entry.isDirectory() && entry.name !== "node_modules") yield* bundles(file);
    if (entry.isFile() && /\.(?:js|mjs)$/.test(entry.name)) yield file;
  }
}

const required = new Set(["host bundles", "console-server.mjs", "web-modules/server.mjs",
  "renderer-extension.js", "console-web.js", "web/codexhost-settings.js"]);
let changed = 0;
for (const file of bundles(app)) {
  const name = path.relative(app, file).split(path.sep).join("/");
  const original = fs.readFileSync(file, "utf8");
  let source = original;
  const host = /^host-(?:runtime|chunk-[^/]+)\.mjs$/.test(name);
  if (host || name === "console-server.mjs") {
    const endpoints = [
      '"https://api.github.com/repos/' + upstream + '/releases/latest"',
      '"repos/' + upstream + '/releases/latest"',
      '"https://github.com/' + upstream + '/releases/download/"',
    ];
    if (host) {
      endpoints.push("https://api.github.com/repos/" + upstream + "/releases/tags/");
      source = updatePlatform(source, "createHostUpdateCoordinator");
      source = updatePlatform(source, "resolveInstalledUpdateContext");
      source = updateContextHelper(source);
    } else {
      source = updatePlatform(source, "createConsoleUpdates");
    }
    const repositories = host ? "host repositories" : "console repositories";
    // Manifest builds declare GitHub and CNB defaults together.
    const defaults = source.includes(".githubRepo??")
      ? [...source.matchAll(/([\w$]+)="BytePioneer-AI\/codex-host",([\w$]+)="BytePioneer-AI\/codex-host"/g)]
      : [];
    if (defaults.length) {
      // Upstream mirrors serve unpatched binaries. Disable automatic selection.
      if (defaults.length !== 1 || !pending.delete(repositories)) {
        throw Error("Missing unique release repositories in " + name);
      }
      const [[pair, github, cnb]] = defaults;
      if (!source.includes(".githubRepo??" + github + ",") ||
          !source.includes("https://github.com/${" + github + "}/releases/download/")) {
        throw Error("Unexpected GitHub update source in " + name);
      }
      source = once(source, pair, pair.replace(upstream, channel));
      const mirror = "===" + github + "?" + cnb + ":null";
      if (!source.includes(mirror)) throw Error("Missing mirror selection in " + name);
      source = source.replace(/[\w$]+===[\w$]+\?[\w$]+:null/g,
        expression => expression.endsWith(mirror) ? "null" : expression);
      const choice = /\.cnbMirror!==void 0\?!0:[\w$]+===[\w$]+/g;
      const choices = [...source.matchAll(choice)];
      if (choices.length !== 1 || !choices[0][0].endsWith("===" + github)) {
        throw Error("Unexpected update discovery in " + name);
      }
      source = source.replace(choice, ".cnbMirror!==void 0?!0:!1");
      if (source.includes("r2Mirror")) {
        const option = String.raw`[\w$]+\s*\.\s*r2Mirror`;
        const disabled = String.raw`(?:!\s*1|false)`;
        const r2 = new RegExp(
          String.raw`([\w$]+\s*=\s*)[\w$]+(?:\.[\w$]+)*\s*===\s*([\w$]+)\s*&&\s*` +
          String.raw`(?:${option}\s*!==\s*${disabled}|${disabled}\s*!==\s*${option})(?=\s*[,;)])`, "g");
        const selections = [...source.matchAll(r2)];
        // v0.52 has four gates plus a host-only tagged release lookup.
        if (selections.length < (host ? 5 : 4) || selections.some(match => match[2] !== github)) {
          throw Error("Unexpected R2 mirror selection in " + name);
        }
        source = source.replace(r2, "$1!1");
        // Only option forwarding and the guarded manifest URL read may remain.
        const remaining = source
          .replace(/\.\.\.([\w$]+)\.r2Mirror!==void 0\?\{r2Mirror:\1\.r2Mirror\}:\{\}/g, "")
          .replace(/&&([\w$]+)\.r2Mirror&&\1\.r2Mirror\.manifestUrl\?\1\.r2Mirror\.manifestUrl:/g, "")
          .replace(/,r2Mirror:(?:!0|[\w$]+)(?=[,}])/g, "");
        if (remaining.includes("r2Mirror")) throw Error("Remaining R2 selection in " + name);
      }
    } else if (!source.includes(".githubRepo??") && source.includes(endpoints[0])) {
      if (!pending.delete(repositories)) throw Error("Duplicate " + repositories);
      for (const url of endpoints) source = once(source, url, url.replace(upstream, channel));
    }
  }
  if (source.includes(notesPrefix)) {
    source = source.replaceAll(notesPrefix, channelNotes);
    required.delete(host ? "host bundles" : name);
  }
  if (source !== original) {
    fs.writeFileSync(file, source);
    if (file.endsWith(".mjs")) execFileSync(process.execPath, ["--check", file]);
    changed++;
  }
}
if (pending.size) throw Error("Missing update sites: " + [...pending].join(", "));
if (contextHelpers !== Number(splitContext)) throw Error("Unexpected installed update context helper count: " + contextHelpers);
if (required.size) throw Error("Missing release URL checks in " + [...required].join(", "));
console.log("Applied Termux update channel to " + changed + " bundles.");
