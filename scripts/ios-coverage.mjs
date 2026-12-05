import { execFileSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, relative, resolve, sep } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

// iOS test coverage for SonarQube Cloud (MAZ-300). `ios.sh test` records line coverage in each
// .xcresult bundle; `xcrun xccov view --archive --json` dumps it as { absolute path: lines }.
// This merges the bundles (a line is covered when any bundle ran it) and writes Sonar's generic
// coverage format (sonar.coverageReportPaths), with paths relative to the repository root.
// Only the app's own sources count: tests, generated files and anything outside apps/ios are
// left out.
//
//   node scripts/ios-coverage.mjs <output.xml> <bundle.xcresult>...
//
// Run it through `apps/ios/scripts/ios.sh coverage`, which selects the pinned Xcode.

const testSource = /(^|\/)(PennyTests|PennyUITests|Tests)\//;

/** @param {string} file repository-relative path */
export function isCoveredSource(file) {
  return file.startsWith("apps/ios/") && file.endsWith(".swift") && !testSource.test(file.slice("apps/ios/".length));
}

/**
 * @typedef {{ line: number, isExecutable: boolean, executionCount?: number }} XccovLine
 * @param {Array<Record<string, XccovLine[]>>} archives `xccov view --archive --json` outputs
 * @param {string} root the repository root the absolute paths start with
 * @returns {Map<string, Map<number, boolean>>} repository-relative path → line → covered
 */
export function mergeCoverage(archives, root) {
  /** @type {Map<string, Map<number, boolean>>} */
  const files = new Map();
  for (const archive of archives) {
    for (const [path, lines] of Object.entries(archive)) {
      const file = relative(root, path).split(sep).join("/");
      if (file.startsWith("..") || !isCoveredSource(file) || !Array.isArray(lines)) continue;
      let merged = files.get(file);
      if (!merged) files.set(file, (merged = new Map()));
      for (const { line, isExecutable, executionCount } of lines) {
        if (!isExecutable) continue;
        merged.set(line, merged.get(line) === true || (executionCount ?? 0) > 0);
      }
    }
  }
  return files;
}

/** @param {string} text */
const escapeXml = (text) =>
  text.replace(/[&<>"']/g, (char) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&apos;" })[char] ?? char);

/** @param {Map<string, Map<number, boolean>>} files */
export function toGenericCoverage(files) {
  const out = ['<?xml version="1.0" encoding="UTF-8"?>', '<coverage version="1">'];
  for (const file of [...files.keys()].sort((a, b) => a.localeCompare(b))) {
    const lines = files.get(file) ?? new Map();
    if (lines.size === 0) continue;
    out.push(`  <file path="${escapeXml(file)}">`);
    for (const line of [...lines.keys()].sort((a, b) => a - b)) {
      out.push(`    <lineToCover lineNumber="${line}" covered="${lines.get(line)}"/>`);
    }
    out.push("  </file>");
  }
  out.push("</coverage>", "");
  return out.join("\n");
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const [output, ...bundles] = process.argv.slice(2);
  if (!output || bundles.length === 0) {
    console.error("usage: node scripts/ios-coverage.mjs <output.xml> <bundle.xcresult>...");
    process.exit(2);
  }
  const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
  // xcrun by its absolute path, so a writable directory on PATH can't stand in for it.
  const archives = bundles.map((bundle) =>
    JSON.parse(
      execFileSync("/usr/bin/xcrun", ["xccov", "view", "--archive", "--json", bundle], {
        encoding: "utf8",
        maxBuffer: 1 << 30,
      }),
    ),
  );
  const files = mergeCoverage(archives, root);
  let total = 0;
  let covered = 0;
  for (const lines of files.values()) {
    for (const hit of lines.values()) {
      total += 1;
      if (hit) covered += 1;
    }
  }
  if (total === 0) {
    console.error(`error: ${bundles.join(", ")} recorded no coverage of apps/ios sources`);
    process.exit(1);
  }
  mkdirSync(dirname(resolve(output)), { recursive: true });
  writeFileSync(output, toGenericCoverage(files));
  console.log(
    `${output}: ${files.size} files, ${covered}/${total} lines covered (${((covered / total) * 100).toFixed(2)}%) from ${bundles.length} bundles`,
  );
}
