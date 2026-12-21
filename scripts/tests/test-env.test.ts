// MAZ-62 runner logic that needs no containers: run ids, the pinned image, the native
// PostgreSQL mode selection, seed references and the provider's generated certificate.
import { test } from "node:test";
import assert from "node:assert/strict";
import { X509Certificate } from "node:crypto";
import { chmodSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { createServer } from "node:https";
import { connect, type AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { databaseName, nativePostgresBin, newRunId, oidcEnvironment, postgresImage, postgresMode, runnerEnvironment, validRunId, webOrigins } from "../../scripts/test-env/environment.mjs";
import { applyPendingEdits, resolve } from "../../scripts/test-env/seed.mjs";
import { redirectUrisFor, selfSignedCertificate } from "../../scripts/test-env/oidc-provider.mjs";
import { integer, trustCertificate, writeCertificate } from "../../scripts/test-env/tls.mjs";
import { apiSmtpEnvironment, startSmtpSink } from "../../scripts/test-env/smtp-sink.mjs";
import { baseRates, businessDays, moved, rateCurrencies, ratesSql, syntheticRates } from "../../scripts/test-env/rates.mjs";

test("run ids are restricted before they name containers and databases", () => {
  for (const id of ["r1a2b3c4d5", "ci42"]) assert.ok(validRunId(id));
  for (const id of ["", "abc", "UPPER", "a; drop", "penny_test", "x".repeat(25), "../etc"]) assert.equal(validRunId(id), false, id);
  assert.equal(databaseName("r1a2b3c4d5"), "penny_test_r1a2b3c4d5");
  assert.throws(() => databaseName("bad id"));
});

test("environments use the PostgreSQL image pinned in compose and DatabaseSchema", () => {
  const image = postgresImage();
  assert.match(image, /^docker\.io\/pgvector\/pgvector:[^@]+@sha256:[0-9a-f]{64}$/);
  const schema = readFileSync(new URL("../../apps/backend/src/Penny.Backend.Persistence/Schema/DatabaseSchema.cs", import.meta.url), "utf8");
  assert.ok(schema.includes(image.split("@")[1]), "the C# fixture pins the same digest");
});

test("PENNY_POSTGRES picks the container by default and native only when asked", () => {
  assert.equal(postgresMode({}), "container");
  assert.equal(postgresMode({ PENNY_POSTGRES: "" }), "container");
  assert.equal(postgresMode({ PENNY_POSTGRES: "native" }), "native");
  assert.throws(() => postgresMode({ PENNY_POSTGRES: "external" }), /container" or "native/);
});

test("native mode requires PostgreSQL 18 or 19 binaries before creating a cluster", () => {
  const directory = mkdtempSync(join(tmpdir(), "penny-pg-bin-"));
  try {
    assert.throws(() => nativePostgresBin({ PENNY_POSTGRES_BIN: directory }), /initdb is missing/);
    const tool = (name: string, output: string) => {
      writeFileSync(join(directory, name), `#!/bin/sh\necho "${output}"\n`);
      chmodSync(join(directory, name), 0o755);
    };
    tool("pg_ctl", "");
    tool("psql", "");
    tool("initdb", "initdb (PostgreSQL) 17.4");
    assert.throws(() => nativePostgresBin({ PENNY_POSTGRES_BIN: directory }), /PostgreSQL 18 or 19 is required/);
    tool("initdb", "initdb (PostgreSQL) 17.18"); // a minor version 18 is not major 18
    assert.throws(() => nativePostgresBin({ PENNY_POSTGRES_BIN: directory }), /PostgreSQL 18 or 19 is required/);
    for (const supported of ["18.6", "19.0"]) {
      tool("initdb", `initdb (PostgreSQL) ${supported}`);
      assert.equal(nativePostgresBin({ PENNY_POSTGRES_BIN: directory }), directory);
    }
    tool("initdb", "initdb (PostgreSQL) 20.1");
    assert.throws(() => nativePostgresBin({ PENNY_POSTGRES_BIN: directory }), /PostgreSQL 18 or 19 is required/);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});

test("runner environment exposes the API and control token, never database credentials", () => {
  const value = runnerEnvironment({ runId: "r1", apiUrl: "http://127.0.0.1:1", controlToken: "t" });
  assert.deepEqual(Object.keys(value).sort(), ["PENNY_API_URL", "PENNY_TEST_RUN", "PENNY_TEST_TOKEN"]);
  const oidc = runnerEnvironment({
    runId: "r1", apiUrl: "http://127.0.0.1:1", controlToken: "t",
    oidc: { issuer: "https://127.0.0.1:2", clientId: "penny-test", certificate: "/tmp/certificate.pem" },
  });
  assert.equal(oidc.PENNY_OIDC_ISSUER, "https://127.0.0.1:2");
  assert.equal(oidc.PENNY_OIDC_CERTIFICATE, "/tmp/certificate.pem");
  // A run's web port and certificate reach the runner: vite serves on the port it allows, Node
  // trusts the HTTPS API through NODE_EXTRA_CA_CERTS and simulators through PENNY_API_CERTIFICATE.
  const run = runnerEnvironment({
    runId: "r1", apiUrl: "https://127.0.0.1:1", controlToken: "t", webPort: 41234,
    tls: { certificate: "/run/certificate.pem", key: "/run/key.pem", trustBundle: "/run/trust.pem" },
  });
  assert.equal(run.PENNY_WEB_PORT, "41234");
  assert.equal(run.PENNY_API_CERTIFICATE, "/run/certificate.pem");
  assert.equal(run.NODE_EXTRA_CA_CERTS, "/run/trust.pem");
  assert.ok(!Object.values(run).includes("/run/key.pem"), "the private key never leaves the run");
  // --email (MAZ-184): runners deliver receipt emails through the Worker, never with its secret.
  const email = runnerEnvironment({
    runId: "r1", apiUrl: "http://127.0.0.1:1", controlToken: "t",
    email: { domain: "receipts.penny.test", secret: "webhook-secret", workerUrl: "http://127.0.0.1:3" },
  });
  assert.equal(email.PENNY_EMAIL_WORKER, "http://127.0.0.1:3");
  assert.ok(!Object.values(email).includes("webhook-secret"), "the webhook secret stays in the run");
});

test("each run gets its own id, and allows its own web port next to the dev server's", () => {
  const ids = new Set(Array.from({ length: 50 }, () => newRunId()));
  assert.equal(ids.size, 50);
  for (const id of ids) assert.ok(validRunId(id));
  assert.deepEqual(webOrigins([41234]), [
    "http://localhost:4173", "http://127.0.0.1:4173", "http://localhost:41234", "http://127.0.0.1:41234",
  ]);
  assert.deepEqual(webOrigins([4173]), ["http://localhost:4173", "http://127.0.0.1:4173"]);
  assert.deepEqual(redirectUrisFor([41234]), [
    "http://localhost:4173/auth/callback", "http://127.0.0.1:4173/auth/callback",
    "http://localhost:41234/auth/callback", "http://127.0.0.1:41234/auth/callback",
    "penny://auth/callback",
  ]);
});

test("a run's certificate is private to it, and trusting it lets fetch reach an HTTPS server", async () => {
  const directory = mkdtempSync(join(tmpdir(), "penny-tls-"));
  try {
    const other = writeCertificate(join(directory, "other", "tls"));
    trustCertificate(other.pem); // Trusting another run first must not hide this one.
    const tls = writeCertificate(join(directory, "run", "tls"));
    assert.equal(statSync(tls.keyPath).mode & 0o777, 0o600);
    assert.equal(statSync(join(directory, "run", "tls")).mode & 0o777, 0o700);
    assert.ok(readFileSync(tls.trustBundle, "utf8").startsWith(tls.pem));
    const server = createServer({ cert: tls.pem, key: tls.key }, (_request, response) => response.end("ok"));
    await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
    try {
      const url = `https://127.0.0.1:${(server.address() as AddressInfo).port}/`;
      await assert.rejects(fetch(url), "an untrusted certificate is refused");
      trustCertificate(tls.pem);
      assert.equal(await (await fetch(url)).text(), "ok");
    } finally {
      server.closeAllConnections();
      await new Promise((resolve) => server.close(resolve));
    }
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});

test("seed references resolve whole values and embedded paths", () => {
  const context = { userIds: { alex: "u1" }, households: { home: "h1" }, expenseIds: { lunch: "e1" } };
  assert.deepEqual(resolve({ payer: "$user:alex", list: ["$household:home"] }, context), { payer: "u1", list: ["h1"] });
  assert.equal(resolve("/api/households/$household:home/expenses/$expense:lunch", context), "/api/households/h1/expenses/e1");
  assert.throws(() => resolve("$user:bea", context), /not defined/);
});

test("pending edits apply delete, edit and create to a copy", () => {
  const ledger = { transactions: [{ id: "a", title: "A" }, { id: "b", title: "B" }] };
  const local = applyPendingEdits(ledger, { delete: ["a"], edit: [{ id: "b", patch: { title: "B2" } }], create: [{ id: "c", title: "C" }] });
  assert.deepEqual(local.transactions, [{ id: "b", title: "B2" }, { id: "c", title: "C" }]);
  assert.equal(ledger.transactions.length, 2);
});

test("the run's certificate is a valid self-signed loopback server certificate", () => {
  const { pem } = selfSignedCertificate();
  const certificate = new X509Certificate(pem);
  assert.match(certificate.subject, /^CN=penny-test-[0-9a-f]{12}$/);
  assert.notEqual(new X509Certificate(selfSignedCertificate().pem).subject, certificate.subject, "each certificate has its own name");
  assert.deepEqual(certificate.keyUsage, ["1.3.6.1.5.5.7.3.1"], "server authentication, as Apple platforms require");
  assert.ok(certificate.checkIP("127.0.0.1"));
  assert.equal(certificate.checkHost("localhost"), "localhost");
  assert.ok(certificate.verify(certificate.publicKey));
  assert.ok(new Date(certificate.validTo).getTime() > Date.now());
});

test("certificate serials are minimal DER integers, whatever random bytes they start with", () => {
  const hex = (bytes: number[]) => integer(Buffer.from(bytes)).toString("hex");
  assert.equal(hex([0x00, 0x00, 0x12, 0x34]), "02021234");
  assert.equal(hex([0x00, 0x7f]), "02017f");
  assert.equal(hex([0x00, 0x80]), "02020080");
  assert.equal(hex([0x00, 0x00, 0x80]), "02020080");
  assert.equal(hex([0x80, 0x01]), "0203008001");
  assert.equal(hex([0x12]), "020112");
  assert.equal(hex([0x00]), "020100");
});

test("the SMTP sink accepts a message over plain SMTP and points the API at loopback (MAZ-124)", async () => {
  const sink = await startSmtpSink();
  try {
    const socket = connect(sink.port, "127.0.0.1");
    socket.setEncoding("utf8");
    const replies: string[] = [];
    let pending = "";
    const next = () =>
      new Promise<string>((resolve) => {
        const take = () => {
          const end = pending.search(/^\d{3} .*\r\n/m);
          if (end < 0) return false;
          const close = pending.indexOf("\r\n", end) + 2;
          const reply = pending.slice(0, close);
          pending = pending.slice(close);
          replies.push(reply);
          resolve(reply);
          return true;
        };
        if (!take()) {
          const onData = (chunk: string) => {
            pending += chunk;
            if (take()) socket.off("data", onData);
          };
          socket.on("data", onData);
        }
      });
    const send = async (line: string) => {
      socket.write(`${line}\r\n`);
      return next();
    };
    assert.match(await next(), /^220 /);
    assert.match(await send("EHLO client.test"), /^250-/);
    assert.match(await send("MAIL FROM:<penny@example.test>"), /^250 /);
    assert.match(await send("RCPT TO:<sam@example.test>"), /^250 /);
    assert.match(await send("DATA"), /^354 /);
    assert.match(await send("Subject: Hello\r\n\r\n..dot line\r\n."), /^250 /);
    assert.match(await send("QUIT"), /^221 /);
    socket.destroy();
    assert.equal(sink.messages.length, 1);
    assert.deepEqual(sink.messages[0]?.to, ["<sam@example.test>"]);
    assert.match(sink.messages[0]?.data ?? "", /^Subject: Hello\n\n\.dot line\n$/);
  } finally {
    await sink.close();
  }
  const settings = apiSmtpEnvironment({ port: 2525 }, ["https://127.0.0.1:5173"]);
  assert.equal(settings.Email__Smtp__Host, "127.0.0.1");
  assert.equal(settings.Email__Smtp__Security, "none");
  assert.equal(settings.Email__AppUrl, "https://127.0.0.1:5173");
});

test("--oidc-providers lists Apple and Google before the server's own single sign-on (MAZ-170)", () => {
  const sso = { issuer: "https://127.0.0.1:4001", clientId: "penny", redirectUris: ["penny://auth/callback"] };
  assert.deepEqual(oidcEnvironment(sso), {
    Oidc__Issuer: sso.issuer,
    Oidc__ClientId: "penny",
    Oidc__RedirectUris: "penny://auth/callback",
    Oidc__AllowRegistration: "true",
  });
  const google = { issuer: "https://127.0.0.1:4003", clientId: "penny", redirectUris: ["penny://auth/callback", "https://localhost:5173/auth/callback"] };
  const environment = oidcEnvironment(sso, [
    { id: "apple", label: "Apple", icon: "apple", order: 1, settings: { ...google, issuer: "https://127.0.0.1:4002" } },
    { id: "google", label: "Google", icon: "google", order: 2, settings: google },
  ]);
  assert.equal(environment.Oidc__Order, "3");
  assert.equal(environment.Oidc__Providers__apple__Issuer, "https://127.0.0.1:4002");
  assert.equal(environment.Oidc__Providers__google__Issuer, google.issuer);
  assert.equal(environment.Oidc__Providers__google__RedirectUris, "penny://auth/callback,https://localhost:5173/auth/callback");
  assert.equal(environment.Oidc__Providers__google__Label, "Google");
  assert.equal(environment.Oidc__Providers__google__Icon, "google");
  assert.equal(environment.Oidc__Providers__apple__Order, "1");
  // --oidc-brands-only: Apple and Google alone, without the single-provider settings.
  const brands = oidcEnvironment(undefined, [{ id: "google", label: "Google", icon: "google", order: 2, settings: google }]);
  assert.equal(brands.Oidc__Issuer, undefined);
  assert.equal(brands.Oidc__Order, undefined);
  assert.equal(brands.Oidc__Providers__google__Issuer, google.issuer);
  assert.throws(() => oidcEnvironment(sso, [{ id: "sso", label: "SSO", icon: "sso", order: 1, settings: google }]));
  assert.throws(() => oidcEnvironment(sso, [{ id: "Bad Id", label: "X", icon: "sso", order: 1, settings: google }]));
});

test("--rates fills the cache with deterministic synthetic quotes for the last 60 days' business days (MAZ-151)", () => {
  const today = new Date("2026-11-27T15:00:00Z"); // a Friday
  const days = businessDays(today);
  assert.equal(days.at(-1), "2026-11-27");
  assert.equal(days[0], "2026-09-29");
  assert.equal(days.length, 44);
  for (const day of days) assert.ok(![0, 6].includes(new Date(`${day}T00:00:00Z`).getUTCDay()), day);
  for (const currency of ["USD", "CAD", "GBP", "JPY", "CHF", "AUD", "MXN"]) assert.ok(rateCurrencies.includes(currency), currency);
  assert.ok(!rateCurrencies.includes("EUR"));

  const rows = syntheticRates({ today });
  assert.equal(rows.length, days.length * rateCurrencies.length);
  assert.deepEqual(syntheticRates({ today }), rows);
  // Canonical decimals within ±1.5% of each level, and they move from day to day.
  for (const row of rows) {
    assert.match(row.perEuro, /^(0|[1-9]\d{0,8})(\.\d{0,7}[1-9])?$/);
    const ratio = Number(row.perEuro) / Number(baseRates[row.currency as keyof typeof baseRates]);
    assert.ok(ratio > 0.984 && ratio < 1.016, `${row.date} ${row.currency} ${row.perEuro}`);
  }
  const usd = rows.filter((row) => row.currency === "USD").map((row) => row.perEuro);
  assert.ok(new Set(usd).size > 10);
  assert.equal(moved("162.10", 0), "162.1");
  assert.equal(moved("1.0825", 150), "1.0987");
  assert.equal(moved("1.0825", -150), "1.0663");

  const sql = ratesSql(rows.slice(0, 2));
  assert.match(sql, /^INSERT INTO penny\.exchange_rates \(rate_date, currency, per_euro\) VALUES\n\('2026-09-29','AUD','[\d.]+'\),\n\('2026-09-29','BRL','[\d.]+'\)\nON CONFLICT \(rate_date, currency\) DO NOTHING;\n$/);
  assert.throws(() => ratesSql([{ date: "2026-09-29", currency: "USD", perEuro: "1'); DROP TABLE x; --" }]));
});
