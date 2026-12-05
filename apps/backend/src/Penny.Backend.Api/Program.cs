using Penny.Backend.Api.Commands;
using Penny.Backend.Api.Configuration;
using Penny.Backend.Api.Middleware;
using Penny.Backend.Api.Observability;
using Penny.Backend.Api.Testing;
using Scalar.AspNetCore;

if (args.FirstOrDefault() == HealthProbeCommand.Name)
    return await HealthProbeCommand.RunAsync(args);

var maintenance =
    args.FirstOrDefault()
    is MaintenanceCommand.Name
        or PasswordResetCommand.Name
        or EmailVerificationCommand.Name
        or SearchCommand.Rebuild
        or SearchCommand.Verify
        or ReceiptCommand.Verify
        or ReceiptCommand.Sweep
        or ReceiptTextCommand.Name
        or PushSmokeCommand.Name
        or UsageCommand.Name;
var builder = WebApplication.CreateBuilder(maintenance ? [] : args);
if (args.FirstOrDefault() is ReceiptCommand.Verify or ReceiptCommand.Sweep)
    return await ReceiptCommand.RunAsync(args, builder.Configuration);
if (args.FirstOrDefault() == ReceiptTextCommand.Name)
    return await ReceiptTextCommand.RunAsync(args, builder.Configuration);
if (args.FirstOrDefault() == PushSmokeCommand.Name)
    return await PushSmokeCommand.RunAsync(args, builder.Configuration);
if (args.FirstOrDefault() == PasswordResetCommand.Name)
    return await PasswordResetCommand.RunAsync(args, builder.Configuration);
if (args.FirstOrDefault() == EmailVerificationCommand.Name)
    return await EmailVerificationCommand.RunAsync(args, builder.Configuration);
if (args.FirstOrDefault() == UsageCommand.Name)
    return await UsageCommand.RunAsync(args, builder.Configuration);
if (args.FirstOrDefault() is SearchCommand.Rebuild or SearchCommand.Verify)
    return await SearchCommand.RunAsync(args, builder.Configuration);
if (maintenance)
    return await MaintenanceCommand.RunAsync(args, builder.Configuration);

builder.Services.AddControllers();
builder.AddBackendTelemetry();
builder.AddBackendServices();
var app = builder.Build();
app.UseForwardedHeaders();
app.UseMiddleware<RequestCorrelationMiddleware>();
app.UseMiddleware<ApiBoundaryMiddleware>();

// MAZ-186: only the ledger document is compressed (BREACH: never sign-in or session answers).
app.UseLedgerResponseCompression();

// MAZ-62: injected failures for full-stack test runs; never registered in Production.
if (app.Services.GetRequiredService<TestControlOptions>().Enabled)
    app.UseMiddleware<FaultInjectionMiddleware>();
app.UseRouting();
app.UseRequestTimeouts();

// Origin check first: CORS would answer a disallowed preflight itself; the contract
// refuses it with 403.
app.UseMiddleware<OriginPolicyMiddleware>();
app.UseCors();
app.UseRateLimiter();
app.UseAuthentication();
app.UseAuthorization();
if (app.Environment.IsDevelopment())
{
    app.MapOpenApi().AllowAnonymous();
    app.MapScalarApiReference().AllowAnonymous();
}
app.MapControllers();
await app.RunAsync();
return 0;

public partial class Program;
