using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http.Timeouts;
using Microsoft.AspNetCore.HttpOverrides;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Controllers;
using Penny.Backend.Api.Authentication;
using Penny.Backend.Api.ClientTelemetry;
using Penny.Backend.Api.Contracts;
using Penny.Backend.Api.Errors;
using Penny.Backend.Api.Exports;
using Penny.Backend.Api.Households;
using Penny.Backend.Api.InboundMail;
using Penny.Backend.Api.Mail;
using Penny.Backend.Api.Middleware;
using Penny.Backend.Api.Push;
using Penny.Backend.Api.Quotas;
using Penny.Backend.Api.RateLimits;
using Penny.Backend.Api.Rates;
using Penny.Backend.Api.Receipts;
using Penny.Backend.Api.Search;
using Penny.Backend.Api.Testing;
using Penny.Backend.Application.Abstractions.InboundMail;
using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Abstractions.Profiles;
using Penny.Backend.Application.Abstractions.Receipts;
using Penny.Backend.Application.Abstractions.Search;
using Penny.Backend.Application.Abstractions.Security;
using Penny.Backend.Application.Accounts;
using Penny.Backend.Application.Authentication;
using Penny.Backend.Application.Households;
using Penny.Backend.Application.InboundMail;
using Penny.Backend.Application.Ledgers;
using Penny.Backend.Application.Mail;
using Penny.Backend.Application.Profiles;
using Penny.Backend.Application.Purchases;
using Penny.Backend.Application.Push;
using Penny.Backend.Application.Quotas;
using Penny.Backend.Application.Rates;
using Penny.Backend.Application.Receipts;
using Penny.Backend.Application.Search;
using Penny.Backend.Domain.Errors;
using Penny.Backend.Persistence.Configuration;
using Penny.Backend.Persistence.Health;
using Penny.Backend.Persistence.InboundMail;
using Penny.Backend.Persistence.Profiles;
using Penny.Backend.Persistence.Receipts;
using Penny.Backend.Persistence.Repositories;
using Penny.Backend.Persistence.Search;
using Penny.Backend.Persistence.Testing;

namespace Penny.Backend.Api.Configuration;

public static class BackendServices
{
    public static void AddBackendServices(this WebApplicationBuilder builder)
    {
        var configuration = builder.Configuration;
        var options = BackendOptions.Read(configuration);
        var database = DatabaseSettings.Create(
            configuration.GetConnectionString("Postgres"),
            BackendOptions.ReadBounded(configuration, "Database:MaxPoolSize", 20, 1, 100),
            BackendOptions.ReadBounded(configuration, "Database:ConnectTimeoutSeconds", 5, 1, 30),
            BackendOptions.ReadBounded(configuration, "Database:CommandTimeoutSeconds", 5, 1, 30)
        );
        builder.Services.AddSingleton(options);
        builder.Services.AddSingleton(LegalOptions.Read(configuration));
        AddClientTelemetryServices(builder.Services, ClientTelemetryOptions.Read(configuration));
        var controls = AddTestControls(builder);
        builder.Services.AddSingleton(_ => database.CreateDataSource());
        // First hosted service: migrate before workers and Kestrel start.
        if (ReadMigrateOnStartup(configuration))
            builder.Services.AddHostedService(provider => new StartupMigration(
                DatabaseSettings.Create(
                    configuration.GetConnectionString("Postgres"),
                    maxPoolSize: 1,
                    BackendOptions.ReadBounded(
                        configuration,
                        "Database:ConnectTimeoutSeconds",
                        5,
                        1,
                        30
                    )
                ),
                provider.GetRequiredService<ILogger<StartupMigration>>()
            ));
        builder.Services.AddSingleton<IStorageReadiness, PostgresReadiness>();
        builder.Services.Configure<ApiBehaviorOptions>(api =>
            api.InvalidModelStateResponseFactory = _ => new BadRequestObjectResult(
                new ApiError(ApiErrors.InvalidRequest, ErrorCodes.RequestInvalid)
            )
        );
        builder.Services.Configure<HostOptions>(host =>
            host.ShutdownTimeout = TimeSpan.FromSeconds(options.ShutdownTimeoutSeconds)
        );
        builder.WebHost.ConfigureKestrel(server =>
            server.Limits.MaxRequestBodySize = options.MaxRequestBodyBytes
        );
        builder.Services.AddRequestTimeouts(timeouts =>
            timeouts.DefaultPolicy = new RequestTimeoutPolicy
            {
                Timeout = TimeSpan.FromSeconds(options.RequestTimeoutSeconds),
                TimeoutStatusCode = 503,
                WriteTimeoutResponse = context =>
                {
                    context.Response.Headers.RetryAfter = "5";
                    var clientCancellation = (CancellationToken)
                        context.Items[ApiBoundaryMiddleware.ClientCancellation]!;
                    return ApiErrors.WriteAsync(
                        context,
                        503,
                        ErrorCodes.RequestTimedOut,
                        "The request timed out. Please retry.",
                        clientCancellation
                    );
                },
            }
        );
        builder.Services.AddOpenApi();
        builder.Services.AddLedgerResponseCompression();
        // Per-account quotas and usage (MAZ-147). The gauges refresh only while telemetry is on.
        builder.Services.AddSingleton(QuotaOptions.Read(configuration));
        builder.Services.AddSingleton<IUsageRepository, PostgresUsageRepository>();
        builder.Services.AddSingleton<UsageService>();
        if (TelemetryOptions.Read(configuration).Enabled)
            builder.Services.AddHostedService<UsageMetricsWorker>();
        AddAuthServices(builder.Services, AuthOptions.Read(configuration), configuration);
        AddLedgerServices(builder.Services, configuration);
        builder.Services.AddSingleton<IHouseholdRepository, PostgresHouseholdRepository>();
        builder.Services.AddSingleton<HouseholdService>();
        // Shared expenses show receipt names, so they use the receipt store too.
        builder.Services.AddSingleton<ISharedExpenseRepository, PostgresSharedExpenseRepository>();
        // Each member's amounts in their own currency, from the cached rates (contract 2.6.0).
        builder.Services.AddSingleton<HomeAmounts>();
        builder.Services.AddSingleton<SharedExpenseService>();
        builder.Services.AddSingleton<SettlementService>();
        // The full export and account deletion (MAZ-152).
        builder.Services.AddSingleton<
            IAccountDeletionRepository,
            PostgresAccountDeletionRepository
        >();
        builder.Services.AddSingleton<AccountDeletionService>();
        builder.Services.AddSingleton<AccountExport>();
        AddRecurrenceServices(builder.Services, RecurrenceOptions.Read(configuration));
        AddOidcServices(builder.Services, OidcOptions.Read(configuration), controls);
        AddSearchServices(builder.Services, SearchOptions.Read(configuration));
        AddReceiptTextServices(builder.Services, OcrOptions.Read(configuration));
        AddPushServices(builder.Services, PushOptions.Read(configuration), controls);
        AddMailServices(
            builder.Services,
            EmailOptions.Read(configuration, AuthOptions.Read(configuration))
        );
        AddExchangeRateServices(builder.Services, ExchangeRatesOptions.Read(configuration));
        // Captured purchases in the Inbox (MAZ-291): always on, no setting.
        builder.Services.AddSingleton<IPurchaseInboxRepository, PostgresPurchaseInboxRepository>();
        builder.Services.AddSingleton<PurchaseInboxService>();
        AddInboundMailServices(
            builder.Services,
            InboundMailOptions.Read(configuration),
            InboundMailWorkerOptions.Read(configuration),
            OcrOptions.Read(configuration)
        );
    }

    // MAZ-129: opt-in client telemetry. The options, the duplicate filter and the forwarder are
    // always registered (the endpoint answers 404 while off); the forwarder idles without reports.
    private static void AddClientTelemetryServices(
        IServiceCollection services,
        ClientTelemetryOptions options
    )
    {
        services.AddSingleton(options);
        services.AddSingleton<IdempotencyKeys>();
        services.AddSingleton<ClientTelemetryForwarder>();
        services.AddHostedService(provider =>
            provider.GetRequiredService<ClientTelemetryForwarder>()
        );
        services
            .AddHttpClient(ClientTelemetryForwarder.HttpClientName, client =>
            {
                client.Timeout = TimeSpan.FromSeconds(10);
                client.MaxResponseContentBufferSize = 64 * 1024;
            })
            .ConfigurePrimaryHttpMessageHandler(() =>
                new SocketsHttpHandler { AllowAutoRedirect = false }
            )
            .RemoveAllLoggers();
    }

    // On by default, like other self-hosted servers; off when an operator (or a test host)
    // runs the `migrate` command itself.
    private static bool ReadMigrateOnStartup(IConfiguration configuration) =>
        configuration["Database:MigrateOnStartup"] switch
        {
            null => true,
            "true" => true,
            "false" => false,
            _ => throw new InvalidOperationException(
                "Database:MigrateOnStartup must be true or false."
            ),
        };

    // MAZ-62 full-stack test controls: a pinnable clock, injected faults, unique users
    // and data reset. Off by default; TestControlOptions refuses Production. When off,
    // the host keeps the system clock and has no `/api/test` controller.
    private static TestControlOptions AddTestControls(WebApplicationBuilder builder)
    {
        var controls = TestControlOptions.Read(builder.Configuration, builder.Environment);
        builder.Services.AddSingleton(controls);
        builder
            .Services.AddMvcCore()
            .ConfigureApplicationPartManager(parts =>
            {
                foreach (
                    var provider in parts
                        .FeatureProviders.OfType<ControllerFeatureProvider>()
                        .ToList()
                )
                    parts.FeatureProviders.Remove(provider);
                parts.FeatureProviders.Add(new TestControlsFeatureProvider(controls.Enabled));
            });
        if (!controls.Enabled)
        {
            builder.Services.AddSingleton(TimeProvider.System);
            return controls;
        }
        var clock = new ControllableClock();
        builder.Services.AddSingleton(clock);
        builder.Services.AddSingleton<TimeProvider>(clock);
        builder.Services.AddSingleton<FaultRegistry>();
        builder.Services.AddSingleton<TestDataReset>();
        return controls;
    }

    // Shared recurrence (MAZ-59): rule writes always; the occurrence worker unless
    // `Recurrence__Worker=false`.
    private static void AddRecurrenceServices(
        IServiceCollection services,
        RecurrenceOptions recurrence
    )
    {
        services.AddSingleton(recurrence);
        services.AddSingleton<SharedRecurrenceService>();
        services.AddSingleton<SharedRecurrenceRunner>();
        if (recurrence.Worker)
            services.AddHostedService<SharedRecurrenceWorker>();
    }

    // Reference exchange rates (MAZ-151): the cache and GET /api/rates always exist (and
    // answer `enabled: false` while `ExchangeRates__Enabled` is false); the ECB fetch runs
    // when enabled, unless `ExchangeRates__Worker=false`. Fetches follow no redirects, are
    // bounded and are not logged.
    private static void AddExchangeRateServices(
        IServiceCollection services,
        ExchangeRatesOptions rates
    )
    {
        services.AddSingleton(rates);
        services.AddSingleton(rates.Settings);
        services.AddSingleton<IExchangeRateRepository, PostgresExchangeRateRepository>();
        services.AddSingleton<ExchangeRateService>();
        services
            .AddHttpClient(ExchangeRateRefresher.HttpClientName, client =>
                client.Timeout = TimeSpan.FromSeconds(60)
            )
            .ConfigurePrimaryHttpMessageHandler(() =>
                new SocketsHttpHandler { AllowAutoRedirect = false }
            )
            .RemoveAllLoggers();
        services.AddSingleton(provider => new ExchangeRateRefresher(
            provider
                .GetRequiredService<IHttpClientFactory>()
                .CreateClient(ExchangeRateRefresher.HttpClientName),
            provider.GetRequiredService<IExchangeRateRepository>(),
            rates.Settings,
            provider.GetRequiredService<TimeProvider>()
        ));
        // After each refresh the worker finalises provisional rates on shared expenses
        // (MAZ-151 phase 3).
        services.AddSingleton<SharedRateFinalizer>();
        if (rates.Settings.Enabled && rates.Worker)
            services.AddHostedService<ExchangeRateWorker>();
    }

    // Emailed receipts (MAZ-184): the address API and the signed ingress always exist and
    // answer 404 while `InboundMail__Enabled` is false. Raw messages are sealed with the
    // receipt master key under their own HKDF info.
    private static void AddInboundMailServices(
        IServiceCollection services,
        InboundMailSettings inboundMail,
        InboundMailWorkerOptions worker,
        OcrOptions ocr
    )
    {
        services.AddSingleton(inboundMail);
        services.AddSingleton(provider => new InboundMailSealer(
            provider.GetRequiredService<ReceiptStoreSettings>()
        ));
        services.AddSingleton<IReceiptMailRepository, PostgresReceiptMailRepository>();
        services.AddSingleton<InboundMailReplayCache>();
        services.AddSingleton<ReceiptEmailService>();
        services.AddSingleton<InboundMailService>();
        // Processing (stage 2): the converter calls penny-render over the internal render
        // network. Calls follow no redirects, are bounded and are not logged (they carry
        // the email).
        services.AddSingleton(worker);
        services.AddSingleton(worker.Processing);
        services
            .AddHttpClient(GotenbergRenderer.HttpClientName, client =>
            {
                client.BaseAddress = worker.RendererUrl;
                client.Timeout = TimeSpan.FromSeconds(worker.RenderTimeoutSeconds);
            })
            .ConfigurePrimaryHttpMessageHandler(() =>
                new SocketsHttpHandler { AllowAutoRedirect = false, UseProxy = false }
            )
            .RemoveAllLoggers();
        services.AddSingleton<IEmailRenderer>(provider => new GotenbergRenderer(
            provider
                .GetRequiredService<IHttpClientFactory>()
                .CreateClient(GotenbergRenderer.HttpClientName)
        ));
        services.AddSingleton(new MailImageTools(ocr.Engine));
        services.AddSingleton<IInboundMailConverter>(provider => new MailConverter(
            provider.GetRequiredService<IEmailRenderer>(),
            provider.GetRequiredService<MailImageTools>(),
            worker.Limits,
            worker.AuthServId
        ));
        services.AddSingleton<IInboundMailQueue, PostgresInboundMailQueue>();
        services.AddSingleton<IReceiptInboxRepository, PostgresReceiptInboxRepository>();
        services.AddSingleton<ReceiptInboxService>();
        services.AddSingleton<InboundMailProcessor>();
        if (inboundMail.Enabled && worker.Worker)
        {
            // The worker re-encodes images with libvips and counts pages with pdfinfo:
            // check the engine programs now, so a missing one stops the host.
            _ = new LocalReceiptTextExtractor(ocr.Engine).Engine;
            services.AddHostedService<InboundMailWorker>();
        }
    }

    // Email delivery (MAZ-124): the policy, outbox and email flows always exist (and answer
    // 404 while email is off); the SMTP transport and runner only when `Email__Smtp__Host`
    // is set, the worker unless `Email__Worker=false`.
    private static void AddMailServices(IServiceCollection services, EmailOptions email)
    {
        services.AddSingleton(email);
        services.AddSingleton(email.Policy);
        services.AddSingleton<IMailOutbox, PostgresMailOutbox>();
        services.AddSingleton<PasswordResetMailService>();
        services.AddSingleton<EmailInviteService>();
        services.AddSingleton<IEmailVerificationRepository, PostgresEmailVerificationRepository>();
        services.AddSingleton<EmailVerificationService>();
        if (email.Smtp is not { } smtp)
            return;
        services.AddSingleton<IMailTransport>(new SmtpMailTransport(smtp));
        services.AddSingleton<MailDeliveryRunner>();
        if (email.Worker)
            services.AddHostedService(provider => new MailDeliveryWorker(
                provider.GetRequiredService<MailDeliveryRunner>(),
                TimeSpan.FromSeconds(email.PollSeconds),
                provider.GetRequiredService<ILogger<MailDeliveryWorker>>()
            ));
    }

    // Push devices and delivery (MAZ-61): registration always; the outbox worker unless
    // `Push__Worker=false`; APNs only when configured. In full-stack test runs every
    // provider call first consults the `push` faults.
    private static void AddPushServices(
        IServiceCollection services,
        PushOptions push,
        TestControlOptions controls
    )
    {
        services.AddSingleton(push);
        services.AddSingleton<IPushRepository, PostgresPushRepository>();
        services.AddSingleton<PushDeviceService>();
        if (push.Apns is { } apns)
        {
            // Provider calls are bounded, follow no redirects and are not logged (they
            // carry device tokens and the APNs provider token).
            services.AddSingleton(apns);
            services.AddSingleton<ApnsProviderToken>();
            services
                .AddHttpClient(ApnsTransport.HttpClientName, client =>
                {
                    client.Timeout = TimeSpan.FromSeconds(10);
                    client.MaxResponseContentBufferSize = 64 * 1024;
                    client.DefaultRequestVersion = System.Net.HttpVersion.Version20;
                    client.DefaultVersionPolicy = HttpVersionPolicy.RequestVersionExact;
                })
                .ConfigurePrimaryHttpMessageHandler(() =>
                    new SocketsHttpHandler
                    {
                        AllowAutoRedirect = false,
                        EnableMultipleHttp2Connections = true,
                        PooledConnectionIdleTimeout = TimeSpan.FromMinutes(30),
                    }
                )
                .RemoveAllLoggers();
            services.AddSingleton(provider => new ApnsTransport(
                provider
                    .GetRequiredService<IHttpClientFactory>()
                    .CreateClient(ApnsTransport.HttpClientName),
                apns,
                provider.GetRequiredService<ApnsProviderToken>(),
                provider.GetRequiredService<ILogger<ApnsTransport>>()
            ));
            AddTransport<ApnsTransport>(services, controls);
        }
        services.AddSingleton<PushDeliveryRunner>();
        if (push.Worker)
            services.AddHostedService<PushDeliveryWorker>();
    }

    private static void AddTransport<T>(IServiceCollection services, TestControlOptions controls)
        where T : class, IPushTransport =>
        services.AddSingleton<IPushTransport>(provider =>
            controls.Enabled
                ? new FaultInjectingPushTransport(
                    provider.GetRequiredService<T>(),
                    provider.GetRequiredService<FaultRegistry>()
                )
                : provider.GetRequiredService<T>()
        );

    // The model is loaded and verified here, so a missing or altered file stops the
    // host before it listens.
    private static void AddSearchServices(IServiceCollection services, SearchOptions search)
    {
        services.AddSingleton(search);
        services.AddSingleton<ITextEmbedder>(OnnxTextEmbedder.Load(search.ModelDirectory));
        services.AddSingleton<ISearchRepository, PostgresSearchRepository>();
        services.AddSingleton<SearchService>();
        services.AddSingleton<SearchEmbeddingService>();
        if (search.EmbeddingWorker)
            services.AddHostedService<SearchEmbeddingWorker>();
    }

    // Receipt text extraction (MAZ-125): uploads always queue it; the worker runs unless
    // `Ocr__Worker=false`. With the worker on, the OCR programs and language data are
    // checked here, so a missing engine or language stops the host before it listens.
    private static void AddReceiptTextServices(IServiceCollection services, OcrOptions ocr)
    {
        services.AddSingleton(ocr);
        services.AddSingleton(ocr.Limits);
        var extractor = new LocalReceiptTextExtractor(ocr.Engine);
        if (ocr.Worker)
            _ = extractor.Engine;
        services.AddSingleton<IReceiptTextExtractor>(extractor);
        // Profile pictures (MAZ-171) use the same sandboxed libvips programs.
        services.AddSingleton<IAvatarImageProcessor>(new AvatarImageProcessor(ocr.Engine));
        services.AddSingleton<IReceiptTextRepository, PostgresReceiptTextRepository>();
        services.AddSingleton<ReceiptTextService>();
        if (ocr.Worker)
            services.AddHostedService<ReceiptTextWorker>();
    }

    private static void AddLedgerServices(IServiceCollection services, IConfiguration configuration)
    {
        // Ledger reads open encrypted receipt names, so HTTP needs the receipt store.
        var receipts = ReceiptStoreSettings.Create(
            configuration["Receipts:Root"],
            configuration["Receipts:MasterKey"]
        );
        services.AddSingleton(receipts);
        services.AddSingleton(new ReceiptFileStore(receipts));
        // Readiness after PostgreSQL (MAZ-63): writable receipt root with free space.
        var minimumFreeMegabytes = BackendOptions.ReadBounded(
            configuration,
            "Receipts:MinFreeMegabytes",
            100,
            0,
            100_000_000
        );
        services.AddSingleton<IStorageReadiness>(
            new ReceiptStorageReadiness(receipts, minimumFreeMegabytes * 1024L * 1024L)
        );
        services.AddSingleton<IReceiptRepository, PostgresReceiptRepository>();
        services.AddSingleton<ReceiptService>();
        // Unlinked receipt cleanup (MAZ-165).
        var cleanup = ReceiptCleanupOptions.Read(configuration);
        services.AddSingleton(provider => new ReceiptCleanupService(
            provider.GetRequiredService<IReceiptRepository>(),
            provider.GetRequiredService<TimeProvider>(),
            cleanup.Retention
        ));
        if (cleanup.Worker)
            services.AddHostedService<ReceiptCleanupWorker>();
        services.AddSingleton<ILedgerRepository, PostgresLedgerRepository>();
        services.AddSingleton<LedgerService>();
    }

    // OIDC services exist only when configured; the controller then answers 404.
    private static void AddOidcServices(
        IServiceCollection services,
        OidcOptions? oidc,
        TestControlOptions controls
    )
    {
        if (oidc is null)
            return;
        services.AddSingleton(oidc);
        services.AddSingleton(
            new OidcSettings([
                .. oidc.Providers.Select(provider => new OidcProviderSettings(
                    provider.Id,
                    provider.Issuer,
                    provider.Label,
                    provider.Icon,
                    provider.RedirectUris,
                    provider.AllowRegistration,
                    Relayed: provider.CallbackUri is not null,
                    Native: provider.NativeClientIds.Count > 0
                )),
            ])
        );
        // Provider calls follow no redirects, are bounded by a 10-second
        // timeout and are not logged (they carry codes, tokens and the client secret).
        services
            .AddHttpClient(OidcProviderClient.HttpClientName, client =>
            {
                client.Timeout = TimeSpan.FromSeconds(10);
                client.MaxResponseContentBufferSize = 1024 * 1024;
            })
            .ConfigurePrimaryHttpMessageHandler(() =>
                new SocketsHttpHandler
                {
                    AllowAutoRedirect = false,
                    SslOptions = ProviderSsl(controls),
                }
            )
            .RemoveAllLoggers();
        // Provider pictures (MAZ-171): no cookies, at most three https redirects, 5 seconds.
        services
            .AddHttpClient(ProviderPictureClient.HttpClientName, client =>
            {
                client.Timeout = TimeSpan.FromSeconds(5);
            })
            .ConfigurePrimaryHttpMessageHandler(() =>
                new SocketsHttpHandler
                {
                    AllowAutoRedirect = true,
                    MaxAutomaticRedirections = 3,
                    UseCookies = false,
                    SslOptions = ProviderSsl(controls),
                }
            )
            .RemoveAllLoggers();
        services.AddSingleton<IProviderPictureSource, ProviderPictureClient>();
        foreach (var provider in oidc.Providers)
            services.AddSingleton<IOidcProvider>(services => new OidcProviderClient(
                provider,
                services.GetRequiredService<IHttpClientFactory>(),
                services.GetRequiredService<TimeProvider>()
            ));
        services.AddSingleton<IOidcAttemptRepository, PostgresOidcAttemptRepository>();
        services.AddSingleton<OidcService>();
    }

    // Full-stack test runs only: also trust the local provider's throwaway certificate,
    // pinned by its SHA-256 (MAZ-62).
    private static System.Net.Security.SslClientAuthenticationOptions ProviderSsl(
        TestControlOptions controls
    ) =>
        controls.OidcCertificateHash is { } pinned
            ? new System.Net.Security.SslClientAuthenticationOptions
            {
                RemoteCertificateValidationCallback = (_, certificate, _, errors) =>
                    errors == System.Net.Security.SslPolicyErrors.None
                    || (
                        certificate is not null
                        && string.Equals(
                            certificate.GetCertHashString(
                                System.Security.Cryptography.HashAlgorithmName.SHA256
                            ),
                            pinned,
                            StringComparison.OrdinalIgnoreCase
                        )
                    ),
            }
            : new System.Net.Security.SslClientAuthenticationOptions();

    // Shared by the HTTP host and the `reset-password` maintenance command.
    public static PasswordResetPolicy PasswordResetPolicyFor(AuthOptions auth) =>
        new(TimeSpan.FromHours(auth.PasswordResetHours));

    private static void AddAuthServices(
        IServiceCollection services,
        AuthOptions auth,
        IConfiguration configuration
    )
    {
        services.AddSingleton(auth);
        services.AddSingleton(
            new RegistrationPolicy(
                auth.AllowRegistration,
                auth.RequireVerifiedEmail,
                auth.NewAccountsPerDay == 0 ? null : auth.NewAccountsPerDay,
                auth.RegistrationsPerClientPerDay == 0 ? null : auth.RegistrationsPerClientPerDay
            )
        );
        // Every rate limit and the sign-up limits count in PostgreSQL (MAZ-147).
        services.AddSingleton<IRateLimitStore, PostgresRateLimitStore>();
        services.AddHostedService<RateLimitCleanupWorker>();
        services.AddSingleton<SignUpLimiter>();
        services.AddSingleton<VerifiedEmailRequirement>();
        services.AddSingleton<IPasswordHasher>(_ => new IdentityPasswordHasher());
        services.AddSingleton<IAccountRepository, PostgresAccountRepository>();
        services.AddSingleton<ISessionRepository, PostgresSessionRepository>();
        services.AddSingleton<IProfileRepository, PostgresProfileRepository>();
        services.AddSingleton<ProfileService>();
        services.AddSingleton<AuthService>();
        services.AddSingleton(PasswordResetPolicyFor(auth));
        services.AddSingleton<IPasswordResetRepository, PostgresPasswordResetRepository>();
        services.AddSingleton<PasswordResetService>();
        services
            .AddAuthentication()
            .AddScheme<AuthenticationSchemeOptions, SessionAuthenticationHandler>(
                SessionAuthentication.Scheme,
                null
            );
        // Secure by default: every endpoint, and every unknown route, needs a session
        // unless it opts out with [AllowAnonymous].
        var session = new AuthorizationPolicyBuilder(SessionAuthentication.Scheme)
            .RequireAuthenticatedUser()
            .Build();
        services.AddAuthorizationBuilder().SetDefaultPolicy(session).SetFallbackPolicy(session);
        services.AddCors(cors =>
            cors.AddDefaultPolicy(policy =>
                policy
                    .WithOrigins([.. auth.AllowedOrigins])
                    .AllowCredentials()
                    .AllowAnyHeader()
                    .WithMethods("GET", "HEAD", "PUT", "PATCH", "POST", "DELETE")
            )
        );
        services.AddRateLimiter(limits =>
        {
            AuthRateLimit.Configure(limits, auth.RateLimitPermits);
            InviteRateLimit.Configure(limits, auth.InviteRateLimitPermits);
            SearchRateLimit.Configure(limits, SearchOptions.Read(configuration).RateLimitPermits);
            InboundMailRateLimit.Configure(
                limits,
                InboundMailOptions.RecipientsRateLimitPermits(configuration)
            );
            ClientTelemetryRateLimit.Configure(
                limits,
                ClientTelemetryOptions.Read(configuration).RateLimitPermits
            );
        });
        services.Configure<ForwardedHeadersOptions>(forwarded =>
        {
            // Trust no proxy (not even loopback) unless configured.
            forwarded.KnownIPNetworks.Clear();
            forwarded.KnownProxies.Clear();
            if (auth.TrustedProxies.Count == 0)
                return;
            forwarded.ForwardedHeaders = ForwardedHeaders.XForwardedFor;
            foreach (var network in auth.TrustedProxies)
                forwarded.KnownIPNetworks.Add(network);
        });
    }
}
