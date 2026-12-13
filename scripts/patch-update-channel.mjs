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
function updatePlatform(source, name) {
  const next = String.raw`(?:,\s*|;\s*const\s+)[\w$]+\s*=\s*\1\.`;
  const suffix = name === "resolveInstalledUpdateContext"
    ? next + String.raw`architecture\s*\?\?\s*process\.arch;\s*if\s*\(![\w$]+\.isAbsolute\(\1\.hostRuntimePath\)`
    : next + String.raw`manager\s*\?\?\s*[\w$]+\(\{\s*platform(?::\s*[\w$]+)?\s*\}\)` + next + "npmRelease\\b";
  const pattern = new RegExp(String.raw`([\w$]+)\.platform\s*\?\?\s*process\.platform(?=${suffix})`, "g");
  const matches = [...source.matchAll(pattern)];
  if (matches.length !== 1) throw Error("Missing unique " + name);
  const [{ index, 0: platform, 1: options }] = matches;
  const normalize = '((p, o) => p === "android" && (o.architecture ?? process.arch) === "arm64" ? "linux" : p)';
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

const required = new Set(["host-runtime.mjs", "console-server.mjs", "web-modules/server.mjs",
  "renderer-extension.js", "console-web.js", "web/codexhost-settings.js"]);
let changed = 0;
for (const file of bundles(app)) {
  const name = path.relative(app, file).split(path.sep).join("/");
  const original = fs.readFileSync(file, "utf8");
  let source = original;
  if (name === "host-runtime.mjs" || name === "console-server.mjs") {
    const endpoints = [
      '"https://api.github.com/repos/' + upstream + '/releases/latest"',
      '"repos/' + upstream + '/releases/latest"',
      '"https://github.com/' + upstream + '/releases/download/"',
    ];
    if (name === "host-runtime.mjs") {
      endpoints.push("https://api.github.com/repos/" + upstream + "/releases/tags/");
      source = updatePlatform(source, "createHostUpdateCoordinator");
      source = updatePlatform(source, "resolveInstalledUpdateContext");
    } else {
      source = updatePlatform(source, "createConsoleUpdates");
    }
    for (const url of endpoints) source = once(source, url, url.replace(upstream, channel));
  }
  if (source.includes(notesPrefix)) {
    source = source.replaceAll(notesPrefix, channelNotes);
    required.delete(name);
  }
  if (source !== original) {
    fs.writeFileSync(file, source);
    changed++;
  }
}
if (required.size) throw Error("Missing release URL checks in " + [...required].join(", "));
console.log("Applied Termux update channel to " + changed + " bundles.");
