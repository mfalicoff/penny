// Disposable full-stack test environments (MAZ-62): one pinned PostgreSQL container and
// one real .NET API process per run, isolated by run id: its own container, database, free
// ports and certificate, so several sessions on one machine run side by side (MAZ-265). The API
// serves HTTPS with the run's throwaway certificate (tls.mjs). Nothing here accepts an
// external connection string: every run creates, uses and destroys its own database,
// so a test run cannot reach development or production data.
//
// PENNY_POSTGRES=native replaces the container with a private PostgreSQL 18 or 19 cluster that
// the run initializes in its own state directory, listening only on 127.0.0.1 and removed
// with the run, for hosts that cannot run Linux containers (GitHub-hosted macOS runners).
// It needs PostgreSQL 18 or 19 with pgvector 0.8+ binaries: PENNY_POSTGRES_BIN, or `pg_config`
// on PATH. The guarantee is the same: it never connects to a server it did not create.
import { apiEmailEnvironment, emailSettings, startRenderer, startWorker, stopWorker } from "./email.mjs";
import { trustCertificate, writeCertificate } from "./tls.mjs";
import { apiSmtpEnvironment } from "./smtp-sink.mjs";
import { rateCurrencies, ratesSql, syntheticRates } from "./rates.mjs";
import { spawn, spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { closeSync, existsSync, mkdirSync, openSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

export const root = fileURLToPath(new URL("../../", import.meta.url));
export const backend = join(root, "apps/backend");
export const stateRoot = join(root, ".cache/test-env");
export const label = "penny.test-run";
export const controlHeader = "X-Penny-Test-Token";
const modelDirectory = join(root, ".cache/backend/models/multilingual-e5-small");
// The build output follows the target framework in Directory.Build.props, so a framework
// update doesn't leave the environment looking in the old folder.
const targetFramework = /<TargetFramework>([^<]+)<\/TargetFramework>/.exec(readFileSync(join(backend, "Directory.Build.props"), "utf8"))?.[1] ?? "";
const apiDll = join(backend, `src/Penny.Backend.Api/bin/Release/${targetFramework}/Penny.Backend.Api.dll`);

// Run ids name containers and databases, so they are restricted to a safe alphabet.
export function validRunId(value) {
  return typeof value === "string" && /^[a-z0-9]{4,24}$/.test(value);
}

export function newRunId() {
  return `r${randomBytes(5).toString("hex")}`;
}

export function databaseName(runId) {
  if (!validRunId(runId)) throw new Error(`Invalid run id: ${runId}`);
  return `penny_test_${runId}`;
}

// The PostgreSQL image is pinned once, in compose.yaml (and DatabaseSchema.Image).
export function postgresImage() {
  const compose = readFileSync(join(backend, "compose.yaml"), "utf8");
  const image = /^\s*image:\s*(\S+@sha256:[0-9a-f]{64})\s*$/m.exec(compose)?.[1];
  if (!image) throw new Error("apps/backend/compose.yaml has no digest-pinned PostgreSQL image.");
  return image;
}

export function containerCli() {
  const preferred = process.env.PENNY_CONTAINER_CLI;
  for (const cli of preferred ? [preferred] : ["docker", "podman"]) {
    const probe = spawnSync(cli, ["version"], { stdio: "ignore" });
    if (probe.status === 0) return cli;
  }
  throw new Error("A container runtime is required: install Docker or Podman (or set PENNY_CONTAINER_CLI).");
}

/**
 * `container` (default) or `native` (PENNY_POSTGRES).
 * @param {Record<string, string | undefined>} [environment]
 */
export function postgresMode(environment = process.env) {
  const mode = environment.PENNY_POSTGRES || "container";
  if (mode !== "container" && mode !== "native") {
    throw new Error(`PENNY_POSTGRES must be "container" or "native", not "${mode}".`);
  }
  return mode;
}

/**
 * The directory holding PostgreSQL's (18 or 19) initdb, pg_ctl and psql for native mode:
 * PENNY_POSTGRES_BIN, else `pg_config --bindir`. The API refuses other major versions too;
 * checking here fails before a cluster is created.
 * @param {Record<string, string | undefined>} [environment]
 */
export function nativePostgresBin(environment = process.env) {
  let directory = environment.PENNY_POSTGRES_BIN;
  if (!directory) {
    const probe = spawnSync("pg_config", ["--bindir"], { encoding: "utf8" });
    if (probe.status !== 0) {
      throw new Error("PENNY_POSTGRES=native needs PostgreSQL 18 or 19: set PENNY_POSTGRES_BIN or put pg_config on PATH.");
    }
    directory = probe.stdout.trim();
  }
  for (const tool of ["initdb", "pg_ctl", "psql"]) {
    if (!existsSync(join(directory, tool))) throw new Error(`${join(directory, tool)} is missing (PENNY_POSTGRES_BIN).`);
  }
  const version = spawnSync(join(directory, "initdb"), ["--version"], { encoding: "utf8" }).stdout ?? "";
  if (!/\(PostgreSQL\) 1[89](\.|\s|$)/.test(version)) throw new Error(`PostgreSQL 18 or 19 is required for native mode, found: ${version.trim()}`);
  return directory;
}

function run(command, args, options = {}) {
  const result = spawnSync(command, args, { encoding: "utf8", ...options });
  if (result.error) throw result.error;
  if (result.status !== 0) {
    // Output may contain SQL or paths, never credentials (they travel in env or stdin).
    const detail = (result.stderr || result.stdout || "").trim().split("\n").slice(-5).join("\n");
    throw new Error(`${command} ${args[0]} failed (${result.status}): ${detail}`);
  }
  return result.stdout;
}

export function freePort(host = "127.0.0.1") {
  return new Promise((resolve, reject) => {
    const server = createServer();
    server.unref();
    server.on("error", reject);
    server.listen(0, host, () => {
      const { port } = server.address();
      server.close(() => resolve(port));
    });
  });
}

const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

export function statePath(runId) {
  return join(stateRoot, runId);
}

export function readState(runId) {
  const id = runId ?? currentRunId();
  if (!id) throw new Error("No test environment is running. Start one with `node scripts/test-env/penny-env.mjs up`.");
  const file = join(statePath(id), "env.json");
  if (!existsSync(file)) throw new Error(`Test environment ${id} has no state file.`);
  const state = JSON.parse(readFileSync(file, "utf8"));
  // The controls are called over HTTPS: this process trusts the run's certificate.
  if (state.tls?.certificate && existsSync(state.tls.certificate)) trustCertificate(readFileSync(state.tls.certificate, "utf8"));
  return state;
}

/** The web origins a run allows: the dev server's default port and the run's own web port. */
export function webOrigins(webPorts) {
  return [...new Set([4173, ...webPorts])].flatMap((port) => [`http://localhost:${port}`, `http://127.0.0.1:${port}`]);
}

export function currentRunId() {
  const file = join(stateRoot, "current");
  return existsSync(file) ? readFileSync(file, "utf8").trim() || undefined : undefined;
}

function writeState(state) {
  mkdirSync(statePath(state.runId), { recursive: true, mode: 0o700 });
  writeFileSync(join(statePath(state.runId), "env.json"), `${JSON.stringify(state, null, 2)}\n`, { mode: 0o600 });
  writeFileSync(join(stateRoot, "current"), `${state.runId}\n`, { mode: 0o600 });
}

// The values a browser or simulator runner needs. The control token is included
// because runners call the controls; it is random per run and dies with the run.
// PENNY_WEB_PORT is the port this run allows as a web origin (and an OIDC redirect URI):
// vite and Playwright serve there, so two runs never share a web server. The API is HTTPS:
// Node runners trust its certificate through NODE_EXTRA_CA_CERTS, simulators through
// PENNY_API_CERTIFICATE (scripts/ios.sh ui-test).
export function runnerEnvironment(state) {
  return {
    PENNY_TEST_RUN: state.runId,
    PENNY_API_URL: state.apiUrl,
    PENNY_TEST_TOKEN: state.controlToken,
    ...(state.webPort ? { PENNY_WEB_PORT: String(state.webPort) } : {}),
    ...(state.tls ? { PENNY_API_CERTIFICATE: state.tls.certificate, NODE_EXTRA_CA_CERTS: state.tls.trustBundle } : {}),
    // The provider's public, throwaway certificate: simulators trust it (scripts/ios.sh ui-test).
    ...(state.oidc ? { PENNY_OIDC_ISSUER: state.oidc.issuer, PENNY_OIDC_CERTIFICATE: state.oidc.certificate } : {}),
    // The Email Worker (--email, MAZ-184): runners deliver receipt emails through it.
    ...(state.email?.workerUrl ? { PENNY_EMAIL_WORKER: state.email.workerUrl } : {}),
  };
}

async function waitFor(check, { timeoutMs, what }) {
  const deadline = Date.now() + timeoutMs;
  let last;
  while (Date.now() < deadline) {
    try {
      if (await check()) return;
    } catch (error) {
      if (error.fatal) throw error;
      last = error;
    }
    await delay(250);
  }
  throw new Error(`Timed out waiting for ${what}${last ? `: ${last.message}` : ""}.`);
}

function processAlive(pid) {
  if (!pid) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
}

/**
 * Native mode: initializes and starts the run's own cluster, then creates the database,
 * roles and extensions exactly as the container's init script does. Sets databasePort.
 */
async function startNativePostgres(state, secrets) {
  const bin = state.postgresBin;
  const passwordFile = join(state.directory, "initdb-password");
  writeFileSync(passwordFile, `${secrets.admin}\n`, { mode: 0o600 });
  try {
    run(join(bin, "initdb"), [
      "--pgdata", state.dataDirectory, "--username", "postgres", "--pwfile", passwordFile,
      "--auth", "scram-sha-256", "--encoding", "UTF8", "--locale-provider", "builtin", "--builtin-locale", "C.UTF-8",
    ]);
  } finally {
    rmSync(passwordFile, { force: true });
  }
  state.databasePort = await freePort();
  // TCP on loopback only and no Unix socket (state paths can exceed the socket path
  // limit); durability settings off, like the container's tmpfs: the data dies with the run.
  writeFileSync(join(state.dataDirectory, "postgresql.conf"), [
    "", "# penny test environment (scripts/test-env)",
    "listen_addresses = '127.0.0.1'", `port = ${state.databasePort}`, "unix_socket_directories = ''",
    "fsync = off", "synchronous_commit = off", "full_page_writes = off",
    // As in deploy/compose.yaml: a statement whose client gave up stops within a second.
    "client_connection_check_interval = 1s",
    // A failed statement is not echoed into the log: the role setup sets passwords, and the
    // log is collected as an artifact.
    "log_min_error_statement = panic", "",
  ].join("\n"), { flag: "a" });
  writeState(state);
  run(join(bin, "pg_ctl"), ["--pgdata", state.dataDirectory, "--log", state.postgresLog, "--wait", "--timeout", "60", "start"]);
  const env = {
    ...process.env, PATH: `${bin}:${process.env.PATH}`,
    PGHOST: "127.0.0.1", PGPORT: String(state.databasePort), PGPASSWORD: secrets.admin,
  };
  run(join(bin, "psql"), ["--username", "postgres", "--dbname", "postgres", "--set=ON_ERROR_STOP=1", "-q",
    "--command", `CREATE DATABASE "${state.database}"`], { env });
}

/**
 * The PID in a cluster's postmaster.pid, only while that process is still this cluster's
 * postmaster (its command line names the data directory): a stale file can name a reused PID.
 */
function postmasterPid(dataDirectory) {
  const file = join(dataDirectory, "postmaster.pid");
  if (!existsSync(file)) return undefined;
  const pid = Number(readFileSync(file, "utf8").split("\n")[0]);
  if (!Number.isInteger(pid) || pid <= 0 || !processAlive(pid)) return undefined;
  const command = spawnSync("ps", ["-p", String(pid), "-o", "command="], { encoding: "utf8" }).stdout ?? "";
  return command.includes("postgres") && command.includes(dataDirectory) ? pid : undefined;
}

/**
 * Stops a native cluster left in a run directory, if one is running: with pg_ctl when the
 * binaries are known, otherwise by signalling an immediate shutdown to the verified postmaster.
 */
async function stopNativePostgres(dataDirectory, bin) {
  const pid = postmasterPid(dataDirectory);
  if (!pid) return;
  try {
    bin ??= nativePostgresBin();
  } catch {
    bin = undefined;
  }
  if (bin) {
    spawnSync(join(bin, "pg_ctl"), ["--pgdata", dataDirectory, "--mode", "immediate", "--wait", "stop"], { stdio: "ignore" });
  } else {
    try {
      process.kill(pid, "SIGQUIT");
    } catch {
      // Already gone.
    }
  }
  for (let attempt = 0; attempt < 40 && processAlive(pid); attempt++) await delay(250);
}

export function buildApi() {
  run("bash", [join(backend, "dotnet.sh"), "build", "src/Penny.Backend.Api", "--configuration", "Release"], {
    stdio: ["ignore", "ignore", "pipe"],
  });
}

/**
 * MAZ-170: API settings for the run's OIDC providers. The first is the single-provider
 * `Oidc__*` setup (the provider `sso`, as self-hosters configure it); `--oidc-providers` adds
 * more under `Oidc__Providers__<id>__*`, each a local provider with its own issuer, listed with
 * the label and icon of the provider it stands in for (Apple, Google). Apple's own client secret,
 * form_post and native sign-in need Apple's issuer, so these sign in like any other provider.
 * @param {{ issuer: string, clientId: string, redirectUris: string[], allowRegistration?: boolean } | undefined} oidc
 *   The single-provider setup; undefined lists only the extra providers.
 * @param {{ id: string, label: string, icon: string, order: number,
 *   settings: { issuer: string, clientId: string, redirectUris: string[] } }[]} [extra]
 * @returns {Record<string, string>}
 */
export function oidcEnvironment(oidc, extra = []) {
  /** @type {Record<string, string>} */
  const environment = oidc ? {
    Oidc__Issuer: oidc.issuer,
    Oidc__ClientId: oidc.clientId,
    Oidc__RedirectUris: oidc.redirectUris.join(","),
    Oidc__AllowRegistration: oidc.allowRegistration === false ? "false" : "true",
  } : {};
  // With more providers the single sign-on comes last, as on the provider cards.
  if (oidc && extra.length > 0) environment.Oidc__Order = String(Math.max(...extra.map((provider) => provider.order)) + 1);
  for (const provider of extra) {
    if (!/^[a-z0-9][a-z0-9_-]{0,31}$/.test(provider.id) || provider.id === "sso")
      throw new Error(`An extra OIDC provider needs its own id, not ${provider.id}.`);
    const prefix = `Oidc__Providers__${provider.id}__`;
    Object.assign(environment, {
      [`${prefix}Issuer`]: provider.settings.issuer,
      [`${prefix}ClientId`]: provider.settings.clientId,
      [`${prefix}RedirectUris`]: provider.settings.redirectUris.join(","),
      [`${prefix}Label`]: provider.label,
      [`${prefix}Icon`]: provider.icon,
      [`${prefix}Order`]: String(provider.order),
      [`${prefix}AllowRegistration`]: "true",
    });
  }
  return environment;
}

/**
 * Starts an isolated environment and returns its state. On any failure everything
 * created so far is removed before the error is rethrown.
 * @param {{ runId?: string, host?: string, port?: number, webPort?: number, origins?: string[],
 *   build?: boolean, worker?: boolean, email?: boolean, http?: boolean, telemetry?: boolean, rates?: boolean,
 *   tls?: { pem: string, certificate: string, keyPath: string, trustBundle: string },
 *   oidc?: { issuer: string, clientId: string, redirectUris: string[],
 *   certificate: string, allowRegistration?: boolean },
 *   oidcProviders?: { id: string, label: string, icon: string, order: number,
 *     settings: { issuer: string, clientId: string, redirectUris: string[], certificate?: string } }[] }} options
 */
export async function up(options = {}) {
  const runId = options.runId ?? newRunId();
  if (!validRunId(runId)) throw new Error("Run ids use 4–24 lowercase letters or digits.");
  if (existsSync(join(statePath(runId), "env.json"))) throw new Error(`Test environment ${runId} already exists.`);
  if (!existsSync(join(modelDirectory, "model.onnx")))
    throw new Error("The search model is missing. Run `node apps/backend/development/download-model.mjs` first.");
  const mode = postgresMode();
  const cli = mode === "container" ? containerCli() : undefined;
  const postgresBin = mode === "native" ? nativePostgresBin() : undefined;
  const directory = statePath(runId);
  mkdirSync(join(directory, "logs"), { recursive: true, mode: 0o700 });
  const secrets = {
    admin: randomBytes(24).toString("hex"),
  };
  const host = options.host ?? "127.0.0.1";
  const state = {
    runId,
    createdAt: new Date().toISOString(),
    postgres: mode,
    ...(mode === "container"
      ? { cli, container: `penny-test-${runId}`, image: postgresImage() }
      : { postgresBin, dataDirectory: join(directory, "pgdata"), postgresLog: join(directory, "logs/postgres.log") }),
    database: databaseName(runId),
    directory,
    receiptRoot: join(directory, "receipts"),
    apiLog: join(directory, "logs/api.log"),
    controlToken: randomBytes(32).toString("hex"),
  };
  // The run's certificate: penny-env makes it first when the OIDC provider shares it.
  const tls = options.tls ?? writeCertificate(join(directory, "tls"));
  state.tls = { certificate: tls.certificate, key: tls.keyPath, trustBundle: tls.trustBundle };
  trustCertificate(tls.pem);
  writeState(state);
  try {
    if (options.build !== false) buildApi();
    if (!existsSync(apiDll)) throw new Error("The API is not built. Run without --no-build.");
    if (mode === "native") await startNativePostgres(state, secrets);
    else await startPostgresContainer(state, secrets);
    const connection = (user, password) =>
      `Host=127.0.0.1;Port=${state.databasePort};Database=${state.database};Username=${user};Password=${password};SSL Mode=Disable`;
    const receiptKey = randomBytes(32).toString("base64");
    state.apiPort = options.port ?? await freePort(host);
    // HTTPS with the run's certificate, which names 127.0.0.1 and localhost. `http` (--http)
    // serves plain HTTP instead, for a physical device that can't trust the certificate.
    const scheme = options.http ? "http" : "https";
    state.apiUrl = `${scheme}://${host === "0.0.0.0" ? "127.0.0.1" : host}:${state.apiPort}`;
    state.webPort = options.webPort ?? await freePort();
    state.origins = options.origins ?? webOrigins([state.webPort]);
    if (options.oidc) state.oidc = { issuer: options.oidc.issuer, clientId: options.oidc.clientId, certificate: options.oidc.certificate };
    if (options.oidcProviders?.length) state.oidcProviders = options.oidcProviders.map((provider) => ({ id: provider.id, issuer: provider.settings.issuer }));
    // Emailed receipts (MAZ-184): penny-render now, the Email Worker once the API is ready.
    const email = options.email ? emailSettings() : undefined;
    if (email) {
      state.email = { domain: email.domain, rendererUrl: await startRenderer(state, { root, cli: cli ?? containerCli(), label, run, waitFor }) };
      writeState(state);
    }
    const log = openSync(state.apiLog, "a", 0o600);
    const api = spawn("bash", [join(backend, "dotnet.sh"), apiDll], {
      cwd: backend,
      detached: true,
      stdio: ["ignore", log, log],
      env: {
        ...process.env,
        ASPNETCORE_ENVIRONMENT: "Testing",
        ASPNETCORE_URLS: `${scheme}://${host}:${state.apiPort}`,
        ...(scheme === "https" ? {
          Kestrel__Certificates__Default__Path: state.tls.certificate,
          Kestrel__Certificates__Default__KeyPath: state.tls.key,
        } : {}),
        // A disposable cluster: the API uses its administrator and migrates on startup.
        ConnectionStrings__Postgres: connection("postgres", secrets.admin),
        Receipts__Root: state.receiptRoot,
        Receipts__MasterKey: receiptKey,
        Search__ModelDirectory: modelDirectory,
        Search__RateLimitPermits: "10000",
        Auth__RateLimitPermits: "10000",
        Auth__InviteRateLimitPermits: "10000",
        Auth__AllowedOrigins: state.origins.join(","),
        // The server publishes a privacy policy (MAZ-169), so sign-in, create account and
        // Settings › Profile show the link the cards draw. Nothing fetches it.
        Legal__PrivacyPolicyUrl: "https://penny.example.com/privacy",
        Recurrence__Worker: options.worker === false ? "false" : "true",
        // Receipt OCR (MAZ-125) needs Tesseract and poppler on the host; the full-stack
        // journeys do not depend on it, so it is off unless PENNY_OCR_WORKER=true.
        Ocr__Worker: process.env.PENNY_OCR_WORKER === "true" ? "true" : "false",
        // Reference exchange rates (MAZ-151) come from the ECB over the internet; test runs never
        // fetch them. By default the apps ask for rates as on a server with fetching turned off;
        // --rates serves synthetic rates from the cache instead, with the fetch worker off.
        ExchangeRates__Enabled: options.rates ? "true" : "false",
        ...(options.rates ? { ExchangeRates__Worker: "false" } : {}),
        Recurrence__PollSeconds: "2",
        TestControls__Enabled: "true",
        TestControls__Token: state.controlToken,
        Logging__LogLevel__Default: "Information",
        ...(email ? apiEmailEnvironment(email, state.email.rendererUrl) : { InboundMail__Worker: "false" }),
        // Outgoing email (MAZ-124) only with --smtp: without it the server sends no email, as by default.
        ...(options.smtp ? apiSmtpEnvironment(options.smtp, state.origins) : {}),
        // MAZ-129: only with --telemetry does `/api/info` offer the iOS app crash and performance
        // reports (the consent sheet and Settings › Privacy). The API forwards what it accepts to the
        // discard port on loopback, where nothing listens, so every report is dropped.
        ...(options.telemetry ? { ClientTelemetry__OtlpEndpoint: "http://127.0.0.1:9" } : {}),
        ...(options.oidc || options.oidcProviders?.length ? {
          ...oidcEnvironment(options.oidc, options.oidcProviders),
          // Every local provider shares the run's certificate.
          TestControls__OidcCertificate: (options.oidc ?? options.oidcProviders?.[0]?.settings)?.certificate,
        } : {}),
      },
    });
    closeSync(log);
    // An exited child stays a zombie (and answers kill(pid, 0)) until reaped, so exit
    // is tracked through the event, not by probing the pid.
    let exited = false;
    api.once("exit", () => { exited = true; });
    api.unref();
    state.apiPid = api.pid;
    writeState(state);
    await waitFor(async () => {
      if (exited) throw Object.assign(new Error("The API exited during startup; see its log"), { fatal: true });
      const response = await fetch(`${state.apiUrl}/api/ready`);
      return response.ok;
    }, { timeoutMs: 120_000, what: "the API to become ready" });
    // --rates (MAZ-151): the migrated cache gets synthetic per-euro quotes for the last 60 days.
    if (options.rates) {
      const rows = syntheticRates();
      runSql(state, secrets, ratesSql(rows));
      state.rates = { currencies: rateCurrencies.length, from: rows[0].date, to: rows.at(-1).date };
      writeState(state);
    }
    if (email) {
      const worker = await startWorker(state, email, { root, freePort, waitFor });
      state.email = { domain: email.domain, rendererUrl: state.email.rendererUrl, workerUrl: worker.url };
      state.emailWorkerPid = worker.pid;
      writeState(state);
    }
    return state;
  } catch (error) {
    error.logs = existsSync(state.apiLog) ? readFileSync(state.apiLog, "utf8").split("\n").slice(-20).join("\n") : "";
    await down(state.runId, { keepArtifacts: false });
    throw error;
  }
}

/**
 * Runs SQL as the disposable cluster's administrator: in the container over its local socket,
 * natively over loopback TCP. The statement travels on stdin, the password in the environment.
 */
function runSql(state, secrets, sql) {
  if (state.postgres === "native") {
    run(join(state.postgresBin, "psql"), ["--username", "postgres", "--dbname", state.database, "--set=ON_ERROR_STOP=1", "-q"], {
      input: sql,
      env: { ...process.env, PGHOST: "127.0.0.1", PGPORT: String(state.databasePort), PGPASSWORD: secrets.admin },
    });
    return;
  }
  run(state.cli, ["exec", "--interactive", state.container, "psql", "--username", "postgres", "--dbname", state.database, "--set=ON_ERROR_STOP=1", "-q"], { input: sql });
}

/** Container mode: the pinned image (the API migrates it on startup). Sets databasePort. */
async function startPostgresContainer(state, secrets) {
  const cli = state.cli;
  // tmpfs storage: nothing outlives the container, and two runs never share a volume.
  run(cli, [
    "run", "--detach", "--name", state.container, "--label", `${label}=${state.runId}`,
    "--publish", "127.0.0.1::5432", "--tmpfs", "/var/lib/postgresql",
    "--env", `POSTGRES_DB=${state.database}`, "--env", "POSTGRES_USER=postgres",
    "--env", "POSTGRES_PASSWORD",
    state.image, "postgres", "-c", "client_connection_check_interval=1s",
  ], {
    env: { ...process.env, POSTGRES_PASSWORD: secrets.admin },
  });
  // The entrypoint's temporary init server listens on the socket only; TCP readiness
  // means initialization finished and the real server is up.
  await waitFor(() => spawnSync(cli, ["exec", state.container, "pg_isready", "-h", "127.0.0.1", "-U", "postgres", "-d", state.database]).status === 0,
    { timeoutMs: 90_000, what: "PostgreSQL" });
  const published = run(cli, ["port", state.container, "5432/tcp"]).trim().split("\n")[0];
  state.databasePort = Number(published.slice(published.lastIndexOf(":") + 1));
}

/** Stops the API, removes the container or native cluster and the run's state. Idempotent. */
export async function down(runId, { keepArtifacts } = {}) {
  const directory = statePath(runId);
  let state = {};
  try {
    state = JSON.parse(readFileSync(join(directory, "env.json"), "utf8"));
  } catch {
    // Partially created runs are still swept by label below.
  }
  if (state.apiPid && processAlive(state.apiPid)) {
    try {
      process.kill(-state.apiPid, "SIGTERM");
    } catch {
      process.kill(state.apiPid, "SIGTERM");
    }
    for (let attempt = 0; attempt < 40 && processAlive(state.apiPid); attempt++) await delay(250);
    if (processAlive(state.apiPid)) {
      try {
        process.kill(-state.apiPid, "SIGKILL");
      } catch {
        // Already gone.
      }
    }
  }
  stopWorker(state.emailWorkerPid);
  // A native cluster (also one left by a crashed runner) is stopped before its files go.
  const dataDirectory = state.dataDirectory ?? join(directory, "pgdata");
  await stopNativePostgres(dataDirectory, state.postgresBin);
  let cli = state.cli;
  try {
    cli ??= containerCli();
  } catch {
    cli = undefined;
  }
  if (cli) {
    const ids = spawnSync(cli, ["ps", "--all", "--quiet", "--filter", `label=${label}=${runId}`], { encoding: "utf8" })
      .stdout?.split("\n").filter(Boolean) ?? [];
    if (ids.length) spawnSync(cli, ["rm", "--force", "--volumes", ...ids], { stdio: "ignore" });
  }
  if (!keepArtifacts) rmSync(directory, { recursive: true, force: true });
  else {
    rmSync(join(directory, "receipts"), { recursive: true, force: true });
    rmSync(dataDirectory, { recursive: true, force: true });
  }
  if (currentRunId() === runId) rmSync(join(stateRoot, "current"), { force: true });
}

/** Removes every environment, including ones whose runner crashed. */
export async function downAll() {
  const ids = new Set(existsSync(stateRoot) ? readdirSync(stateRoot).filter(validRunId) : []);
  try {
    const cli = containerCli();
    const listed = spawnSync(cli, ["ps", "--all", "--filter", `label=${label}`, "--format", `{{.Labels}}`], { encoding: "utf8" }).stdout ?? "";
    for (const match of listed.matchAll(new RegExp(`${label.replace(".", "\\.")}[=:]([a-z0-9]{4,24})`, "g"))) ids.add(match[1]);
  } catch {
    // No runtime: only state directories remain to remove.
  }
  for (const id of ids) await down(id);
  return [...ids];
}

/** Calls a test control. */
export async function control(state, method, path, body) {
  const response = await fetch(`${state.apiUrl}/api/test/${path}`, {
    method,
    headers: { [controlHeader]: state.controlToken, ...(body === undefined ? {} : { "content-type": "application/json" }) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  const value = text ? JSON.parse(text) : undefined;
  if (!response.ok) throw new Error(`Test control ${method} ${path} failed (${response.status}): ${value?.error ?? text}`);
  return value;
}

/**
 * Copies logs and sanitized metadata into test-results/fullstack/<run id>. Secrets
 * (control token, passwords) are never written; the log never contained them.
 */
export function collectArtifacts(state, destination = join(root, "test-results/fullstack", state.runId)) {
  mkdirSync(destination, { recursive: true });
  const { controlToken: _token, ...visible } = state;
  writeFileSync(join(destination, "environment.json"), `${JSON.stringify(visible, null, 2)}\n`);
  if (existsSync(state.apiLog)) writeFileSync(join(destination, "api.log"), readFileSync(state.apiLog));
  if (state.cli && state.container) {
    const logs = spawnSync(state.cli, ["logs", state.container], { encoding: "utf8" });
    if (logs.status === 0) writeFileSync(join(destination, "postgres.log"), `${logs.stdout}${logs.stderr}`);
  } else if (state.postgresLog && existsSync(state.postgresLog)) {
    writeFileSync(join(destination, "postgres.log"), readFileSync(state.postgresLog));
  }
  return destination;
}
