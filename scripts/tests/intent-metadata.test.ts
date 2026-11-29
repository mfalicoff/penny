// App Intents metadata names no Apple product (apps/ios/scripts/intent-metadata.mjs, ITMS-90626).
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { check, forbiddenTerms, swiftStringLiterals } from "../../apps/ios/scripts/intent-metadata.mjs";

test("Apple product names are found in any case, as whole words", () => {
  assert.deepEqual(forbiddenTerms("You review it later, on your iPhone or the web."), ["iPhone"]);
  assert.deepEqual(forbiddenTerms("IPAD, ipod, Apple  Watch, mac, IOS and siri"), [
    "IPAD", "ipod", "Apple  Watch", "mac", "IOS", "siri",
  ]);
  assert.deepEqual(forbiddenTerms("Saves a purchase to your Penny Inbox. Machine radios macro"), []);
});

test("Swift string literals skip comments and interpolations", () => {
  const source = [
    "// keeps the purchase on this iPhone",
    "/* Siri /* nested */ iPad */",
    'let a = "Add an expense in \\(.applicationName)"',
    'let b = """',
    "Opens on your Mac",
    '"""',
  ].join("\n");
  const literals = swiftStringLiterals(source);
  assert.deepEqual(literals.map((l) => l.line), [3, 4]);
  assert.equal(literals[0].text, "Add an expense in  ");
  assert.deepEqual(literals.flatMap((l) => forbiddenTerms(l.text)), ["Mac"]);
});

test("only files that import AppIntents are checked", () => {
  const dir = mkdtempSync(join(tmpdir(), "intent-metadata-"));
  writeFileSync(join(dir, "Intent.swift"), 'import AppIntents\nlet d = IntentDescription("Open on iPad")\n');
  writeFileSync(join(dir, "Other.swift"), 'import SwiftUI\nlet t = "This iPhone"\n');
  const hits = check(dir);
  assert.equal(hits.length, 1);
  assert.match(hits[0], /Intent\.swift:2: "iPad"/);
});

test("Penny's intents and App Shortcuts name no Apple product", () => {
  const ios = new URL("../../apps/ios/", import.meta.url).pathname;
  assert.deepEqual([...check(join(ios, "Penny")), ...check(join(ios, "PennyWidgets"))], []);
});
