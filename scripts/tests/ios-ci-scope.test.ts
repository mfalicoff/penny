// Which macOS jobs of ios.yml a change runs (scripts/ios-ci-scope.mjs, MAZ-201).
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { iosJobs } from "../../scripts/ios-ci-scope.mjs";

const pr = (files: string[], headRef = "mfalicoff2001/maz-1-change") => iosJobs({ event: "pull_request", headRef, files });

test("app, contract and workflow changes run every job", () => {
  for (const file of [
    "apps/ios/Penny/App.swift",
    "apps/ios/Configuration/Version.xcconfig",
    "contracts/design-baseline.json",
    "contracts/fixtures/redesign-states.json",
    "contracts/openapi.json",
    "contracts/swift/Sources/PennyContracts/Fixtures.swift",
    "docs/ios/ipa.md",
    ".github/workflows/ios-testflight.yml",
    ".github/workflows/ios.yml",
    "scripts/ios-ci-scope.mjs",
  ]) {
    assert.deepEqual(pr(["apps/web/src/app.tsx", file]), { app: true, stack: true, coverage: false }, file);
  }
});

test("backend, test environment and flake changes run only the full-stack smoke job", () => {
  for (const file of [
    "apps/backend/src/Penny.Api/Program.cs",
    "apps/backend/Directory.Packages.props",
    "apps/backend/global.json",
    "scripts/test-env/penny-env.mjs",
    "flake.nix",
    "flake.lock",
  ]) {
    assert.deepEqual(pr([file]), { app: false, stack: true, coverage: false }, file);
  }
});

test("web, site, docs, backend tests and contract notes run nothing on macOS", () => {
  assert.deepEqual(
    pr([
      "apps/web/src/app.tsx",
      "apps/site/index.html",
      "docs/design/penny-ios/iphone/home.html",
      "apps/backend/tests/Penny.Api.Tests/EntriesTests.cs",
      "apps/backend/README.md",
      "contracts/README.md",
      "contracts/visual-comparisons.json",
      ".github/workflows/web.yml",
    ]),
    { app: false, stack: false, coverage: false },
  );
  assert.deepEqual(pr([]), { app: false, stack: false, coverage: false });
});

test("Renovate's backend updates skip the smoke job; its flake and app updates don't", () => {
  const renovate = "renovate/backend-(non-major)";
  assert.deepEqual(pr(["apps/backend/Directory.Packages.props", "apps/backend/src/Penny.Api/packages.lock.json"], renovate), {
    app: false,
    stack: false,
    coverage: false,
  });
  assert.deepEqual(pr(["flake.lock"], "renovate/lock-file-maintenance"), { app: false, stack: true, coverage: false });
  assert.deepEqual(pr([".github/workflows/ios.yml"], "renovate/github-actions-(non-major)"), { app: true, stack: true, coverage: false });
});

test("Release Please's branch runs nothing; the TestFlight workflow runs the gates before archiving", () => {
  assert.deepEqual(
    pr(["apps/ios/Configuration/Version.xcconfig", "CHANGELOG.md", ".release-please-manifest.json"], "release-please--branches--master"),
    { app: false, stack: false, coverage: false },
  );
});

test("called, dispatched and pushed runs", () => {
  assert.deepEqual(iosJobs({ event: "release" }), { app: true, stack: true, coverage: false });
  assert.deepEqual(iosJobs({ event: "workflow_dispatch" }), { app: true, stack: true, coverage: false });
  assert.deepEqual(iosJobs({ event: "push" }), { app: false, stack: false, coverage: false });
});

test("a push to master that changes the app's inputs runs only the coverage job", () => {
  const push = (files: string[]) => iosJobs({ event: "push", files });
  for (const file of ["apps/ios/Penny/App.swift", "contracts/openapi.json", ".github/workflows/ios.yml"]) {
    assert.deepEqual(push(["apps/web/src/app.tsx", file]), { app: false, stack: false, coverage: true }, file);
  }
  for (const file of ["apps/web/src/app.tsx", "apps/backend/src/Penny.Api/Program.cs", "flake.lock", "contracts/README.md"]) {
    assert.deepEqual(push([file]), { app: false, stack: false, coverage: false }, file);
  }
});

// GitHub's path globs: `**` crosses folders (`**/` also matches no folder), `*` doesn't.
function globToRegExp(glob: string) {
  const part = (text: string) =>
    [...text].map((char) => (char === "*" ? "[^/]*" : /[.+?^${}()|[\]\\]/.test(char) ? `\\${char}` : char)).join("");
  const any = (text: string) => text.split("**").map(part).join(".*");
  return new RegExp(`^${glob.split("**/").map(any).join("(?:.*/)?")}$`);
}

test("the workflow's pull request paths start a run for every change the jobs need", () => {
  const workflow = readFileSync(new URL("../../.github/workflows/ios.yml", import.meta.url), "utf8");
  const block = /pull_request:\n\s+paths:\n((?:\s+- .+\n)+)/.exec(workflow)?.[1] ?? "";
  const patterns = [...block.matchAll(/- '?([^'\n]+)'?/g)].map((match) => match[1].trim());
  assert.ok(patterns.length > 0, "ios.yml lists pull request paths");
  // GitHub applies the patterns in order: a later `!` pattern excludes, a later plain one includes.
  const starts = (file: string) =>
    patterns.reduce(
      (included, pattern) =>
        pattern.startsWith("!") ? included && !globToRegExp(pattern.slice(1)).test(file) : included || globToRegExp(pattern).test(file),
      false,
    );
  for (const file of [
    "apps/ios/Penny/App.swift",
    "contracts/design-baseline.json",
    "contracts/swift/Package.swift",
    "docs/ios/ipa.md",
    ".github/workflows/ios-testflight.yml",
    ".github/workflows/ios.yml",
    "scripts/ios-ci-scope.mjs",
    "apps/backend/src/Penny.Api/Program.cs",
    "apps/backend/Directory.Packages.props",
    "scripts/test-env/penny-env.mjs",
    "flake.nix",
    "flake.lock",
  ]) {
    assert.ok(starts(file), `${file} starts ios.yml`);
  }
  for (const file of [
    "apps/web/src/app.tsx",
    "contracts/README.md",
    "contracts/visual-comparisons.json",
    "apps/backend/tests/Penny.Api.Tests/EntriesTests.cs",
    "apps/backend/README.md",
  ]) {
    assert.ok(!starts(file), `${file} doesn't start ios.yml`);
  }
});

// The simulator jobs give each device its own runner (a 7 GB VM can't hold an iPhone and an
// iPad simulator, plus the API in ui-smoke), and the steps that need no simulator run once.
function workflowJobs() {
  const workflow = readFileSync(new URL("../../.github/workflows/ios.yml", import.meta.url), "utf8");
  const jobsText = workflow.slice(workflow.indexOf("\njobs:\n"));
  const jobs = new Map<string, string>();
  for (const part of jobsText.split(/\n(?= {2}[a-z-]+:\n)/).slice(1)) {
    const [, name, body] = /^ {2}([a-z-]+):\n([\s\S]*)$/.exec(part) ?? [];
    if (name) jobs.set(name, body);
  }
  return jobs;
}

test("each simulator job runs one device per runner, keeping its scope", () => {
  const jobs = workflowJobs();
  for (const [name, output] of [
    ["ios", "app"],
    ["release", "app"],
    ["ui-smoke", "stack"],
  ]) {
    const job = jobs.get(name) ?? "";
    assert.ok(job, `ios.yml has the ${name} job`);
    assert.match(job, new RegExp(`if: needs\\.changes\\.outputs\\.${output} == 'true'`), `${name} runs when ${output} is true`);
    assert.match(job, /- device: iphone\n/, `${name} has an iPhone leg`);
    assert.match(job, /- device: ipad\n/, `${name} has an iPad leg`);
    assert.match(job, /fail-fast: false/, `${name}'s legs don't cancel each other`);
    assert.match(job, /PENNY_DEVICES: \$\{\{ matrix\.device \}\}/, `${name} passes its device to ios.sh`);
    assert.match(job, /name: ios-[a-z-]+-\$\{\{ matrix\.device \}\}\n/, `${name}'s artifact is named per device`);
  }
});

test("lint, host tests and the Release and TestFlight checks run on one leg only", () => {
  const jobs = workflowJobs();
  const all = [...jobs.values()].join("\n");
  for (const command of ["lint", "package-test", "release-check", "distribution-test"]) {
    const steps = [...all.matchAll(new RegExp(`\\n(.*\\n.*)\\n\\s+run: apps/ios/scripts/ios\\.sh ${command}\\n`, "g"))];
    assert.equal(steps.length, 1, `ios.sh ${command} runs in one job`);
    assert.match(steps[0][1], /if: matrix\.device == '(iphone|ipad)'/, `ios.sh ${command} runs on one leg`);
  }
});

test("the iPhone tests upload the coverage SonarQube Cloud reads, and master's coverage job does too", () => {
  const jobs = workflowJobs();
  const ios = jobs.get("ios") ?? "";
  assert.match(ios, /if: matrix\.device == 'iphone'\n\s+run: apps\/ios\/scripts\/ios\.sh coverage\n/, "the iPhone leg exports coverage");
  const coverage = jobs.get("coverage") ?? "";
  assert.match(coverage, /if: needs\.changes\.outputs\.coverage == 'true'/, "coverage runs when the scope asks for it");
  assert.match(coverage, /PENNY_DEVICES: iphone\n/, "coverage boots only an iPhone");
  assert.match(coverage, /run: apps\/ios\/scripts\/ios\.sh test\n[\s\S]*run: apps\/ios\/scripts\/ios\.sh coverage\n/);
  for (const job of [ios, coverage]) assert.match(job, /name: ios-coverage\n\s+path: test-results\/coverage\/ios\/sonar\.xml\n/);
  const sonar = readFileSync(new URL("../../.github/workflows/sonar.yml", import.meta.url), "utf8");
  assert.match(sonar, /name=ios-coverage/, "sonar.yml looks up the ios-coverage artifact");
  assert.match(sonar, /sonar\.coverageReportPaths=test-results\/coverage\/ios\/sonar\.xml/, "sonar.yml reads the report");
  assert.match(sonar, /workflows: \[iOS checks\]/, "sonar.yml runs again after iOS checks");
  assert.match(workflowName(), /^iOS checks$/, "the workflow_run trigger names ios.yml");
});

function workflowName() {
  const workflow = readFileSync(new URL("../../.github/workflows/ios.yml", import.meta.url), "utf8");
  return /^name: (.+)$/m.exec(workflow)?.[1] ?? "";
}
