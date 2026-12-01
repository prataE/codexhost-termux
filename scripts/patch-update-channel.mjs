import fs from "node:fs";
import path from "node:path";

const app = path.join(process.argv[2], "app");
const upstream = "BytePioneer-AI/codex-host";
const channel = "prataE/codexhost-termux";
const notesPrefix = String.raw`github\.com\/BytePioneer-AI\/codex-host\/releases\/tag\/`;
const channelNotes = notesPrefix.replace(upstream.replace("/", "\\/"), channel.replace("/", "\\/"));

// The official esbuild output keeps these function headers across both baseline releases.
// Match the initialization inside the named update function, leaving other Android callers alone.
function updatePlatform(source, name) {
  const header = "function " + name + "(options) {";
  const platform = "  const platform = options.platform ?? process.platform;";
  const environment = "  const environment = options.environment ?? process.env;\n";
  const start = source.indexOf(header);
  if (start < 0 || start !== source.lastIndexOf(header)) throw Error("Missing unique " + name);
  const body = start + header.length + 1;
  const at = source.startsWith(environment, body) ? body + environment.length : body;
  if (!source.startsWith(platform, at)) throw Error("Unexpected platform initialization in " + name);
  return source.slice(0, at) + [
    "  const nativePlatform = options.platform ?? process.platform;",
    '  const platform = nativePlatform === "android" && (options.architecture ?? process.arch) === "arm64" ? "linux" : nativePlatform;',
  ].join("\n") + source.slice(at + platform.length);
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
