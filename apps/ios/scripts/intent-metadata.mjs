#!/usr/bin/env node
// App Intents metadata may not name Apple products (ITMS-90626: App Store Connect refused the 3.3.0
// upload because Capture purchase's description said "iPhone"). Apple reads titles, descriptions,
// parameter titles, dialogs, App Shortcut phrases and short titles from the metadata Xcode extracts.
//
//   node intent-metadata.mjs <dir or .app>...
//
// A directory: every Swift file in it that imports AppIntents, checked string literal by string
// literal (comments are skipped, so they may still say iPhone). An .app: the compiled
// Metadata.appintents/extract.actionsdata of the app and its extensions, checked string value by
// string value. Node built-ins only. Exits 1 and lists each hit.
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

// Apple product and trademark names Siri metadata may not contain, matched as whole words in any case.
export const FORBIDDEN = [
  "iPhone", "iPad", "iPod", "Apple Watch", "Apple", "Mac", "macOS", "iOS", "iPadOS", "watchOS",
  "visionOS", "tvOS", "Siri", "AirPods", "HomePod", "iCloud", "iMessage", "FaceTime",
];
const pattern = new RegExp(`\\b(${FORBIDDEN.map((t) => t.replace(" ", "\\s+")).join("|")})\\b`, "gi");

/** The forbidden names in `text`, as written there. */
export function forbiddenTerms(text) {
  return [...text.matchAll(pattern)].map((m) => m[0]);
}

/** The string literals of Swift `source` with their line, skipping comments and interpolations. */
export function swiftStringLiterals(source) {
  const out = [];
  let i = 0;
  let line = 1;
  const at = (s) => source.startsWith(s, i);
  while (i < source.length) {
    if (source[i] === "\n") { line++; i++; }
    else if (at("//")) { while (i < source.length && source[i] !== "\n") i++; }
    else if (at("/*")) {
      let depth = 0;
      do {
        if (at("/*")) { depth++; i += 2; }
        else if (at("*/")) { depth--; i += 2; }
        else { if (source[i] === "\n") line++; i++; }
      } while (depth > 0 && i < source.length);
    } else if (source[i] === '"') {
      const multi = at('"""');
      const close = multi ? '"""' : '"';
      const start = line;
      let text = "";
      i += close.length;
      while (i < source.length && !at(close)) {
        if (source[i] === "\\" && source[i + 1] === "(") {
          // An interpolation: skip to its closing parenthesis; what it names isn't literal text.
          let depth = 0;
          i++;
          do {
            if (source[i] === "(") depth++;
            else if (source[i] === ")") depth--;
            i++;
          } while (depth > 0 && i < source.length);
          text += " ";
        } else if (source[i] === "\\") { text += source.slice(i, i + 2); i += 2; }
        else { if (source[i] === "\n") line++; text += source[i]; i++; }
      }
      i += close.length;
      out.push({ line: start, text });
    } else i++;
  }
  return out;
}

/** Every string value in parsed JSON, with its key path. */
function jsonStrings(value, path = "$", out = []) {
  if (typeof value === "string") out.push({ path, text: value });
  else if (Array.isArray(value)) value.forEach((v, n) => jsonStrings(v, `${path}[${n}]`, out));
  else if (value && typeof value === "object")
    for (const [k, v] of Object.entries(value)) jsonStrings(v, `${path}.${k}`, out);
  return out;
}

function walk(dir, keep, out = []) {
  for (const name of readdirSync(dir)) {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) walk(path, keep, out);
    else if (keep(path)) out.push(path);
  }
  return out;
}

/** The hits under `target`, a source directory or a built .app. */
export function check(target) {
  const hits = [];
  if (target.endsWith(".app")) {
    const files = walk(target, (p) => p.endsWith("Metadata.appintents/extract.actionsdata"));
    if (files.length === 0) hits.push(`${target}: no Metadata.appintents/extract.actionsdata`);
    for (const file of files)
      for (const { path, text } of jsonStrings(JSON.parse(readFileSync(file, "utf8")))) {
        // Type names, identifiers and system symbols aren't shown or read by Siri.
        if (/(identifier|Identifier|typeName|mangledTypeName|systemImageName|bundleId)/.test(path)) continue;
        for (const term of forbiddenTerms(text)) hits.push(`${file} ${path}: "${term}" in "${text}"`);
      }
    return hits;
  }
  const files = walk(target, (p) => p.endsWith(".swift"))
    .filter((p) => /^\s*import AppIntents\b/m.test(readFileSync(p, "utf8")));
  for (const file of files)
    for (const { line, text } of swiftStringLiterals(readFileSync(file, "utf8")))
      for (const term of forbiddenTerms(text)) hits.push(`${file}:${line}: "${term}" in "${text}"`);
  return hits;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const targets = process.argv.slice(2);
  if (targets.length === 0) {
    console.error("usage: intent-metadata.mjs <dir or .app>...");
    process.exit(2);
  }
  const hits = targets.flatMap(check);
  if (hits.length > 0) {
    console.error("error: App Intents metadata names an Apple product (ITMS-90626):");
    for (const hit of hits) console.error(`  ${hit}`);
    process.exit(1);
  }
  console.log(`App Intents metadata: no Apple product names (${targets.join(", ")}).`);
}
