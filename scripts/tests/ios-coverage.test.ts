// iOS coverage in SonarQube Cloud's generic format (scripts/ios-coverage.mjs, MAZ-300).
import { test } from "node:test";
import assert from "node:assert/strict";
import { isCoveredSource, mergeCoverage, toGenericCoverage } from "../../scripts/ios-coverage.mjs";

const root = "/runner/work/penny/penny";
const lines = (...counts: Array<number | null>) =>
  counts.map((count, index) => (count === null ? { line: index + 1, isExecutable: false } : { line: index + 1, isExecutable: true, executionCount: count }));

test("only the app's and PennyKit's own Swift sources count", () => {
  for (const file of [
    "apps/ios/Penny/App.swift",
    "apps/ios/PennyWidgets/Widget.swift",
    "apps/ios/Packages/PennyKit/Sources/PennyData/Sync.swift",
  ]) {
    assert.ok(isCoveredSource(file), file);
  }
  for (const file of [
    "apps/ios/PennyTests/AppTests.swift",
    "apps/ios/PennyUITests/SmokeTests.swift",
    "apps/ios/Packages/PennyKit/Tests/PennyDataTests/SyncTests.swift",
    "contracts/swift/Sources/PennyContracts/Fixtures.swift",
    "apps/ios/Penny/Info.plist",
  ]) {
    assert.ok(!isCoveredSource(file), file);
  }
});

test("a line is covered when any test bundle ran it; tests and outside files are left out", () => {
  const sync = `${root}/apps/ios/Packages/PennyKit/Sources/PennyData/Sync.swift`;
  const app = {
    [sync]: lines(null, 0, 0, 3),
    [`${root}/apps/ios/PennyTests/AppTests.swift`]: lines(1),
    "/Applications/Xcode.app/Contents/Developer/Generated.swift": lines(1),
  };
  const pennyKit = { [sync]: lines(null, 2, 0, 0), [`${root}/apps/ios/Penny/App.swift`]: lines(0) };

  const merged = mergeCoverage([app, pennyKit], root);
  assert.deepEqual([...merged.keys()].sort(), ["apps/ios/Packages/PennyKit/Sources/PennyData/Sync.swift", "apps/ios/Penny/App.swift"]);
  assert.deepEqual(
    [...(merged.get("apps/ios/Packages/PennyKit/Sources/PennyData/Sync.swift") ?? [])],
    [
      [2, true],
      [3, false],
      [4, true],
    ],
  );
  assert.equal(
    toGenericCoverage(merged),
    [
      '<?xml version="1.0" encoding="UTF-8"?>',
      '<coverage version="1">',
      '  <file path="apps/ios/Packages/PennyKit/Sources/PennyData/Sync.swift">',
      '    <lineToCover lineNumber="2" covered="true"/>',
      '    <lineToCover lineNumber="3" covered="false"/>',
      '    <lineToCover lineNumber="4" covered="true"/>',
      "  </file>",
      '  <file path="apps/ios/Penny/App.swift">',
      '    <lineToCover lineNumber="1" covered="false"/>',
      "  </file>",
      "</coverage>",
      "",
    ].join("\n"),
  );
});

test("paths are escaped and files without executable lines are skipped", () => {
  const merged = mergeCoverage([{ [`${root}/apps/ios/Penny/A&B.swift`]: lines(1), [`${root}/apps/ios/Penny/Empty.swift`]: lines(null) }], root);
  const xml = toGenericCoverage(merged);
  assert.match(xml, /<file path="apps\/ios\/Penny\/A&amp;B\.swift">/);
  assert.doesNotMatch(xml, /Empty\.swift/);
});
