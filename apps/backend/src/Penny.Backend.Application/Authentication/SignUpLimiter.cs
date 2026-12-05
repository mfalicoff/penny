using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Diagnostics;
using Penny.Backend.Application.RateLimits;
using Penny.Backend.Domain.Errors;

namespace Penny.Backend.Application.Authentication;

// Limits on account creation (MAZ-147), counted in the shared rate-limit store so they
// hold across API processes. Checked just before an account is inserted, after the
// request was validated, so typos and duplicate emails don't use the allowance up.
public sealed class SignUpLimiter(
    IRateLimitStore store,
    RegistrationPolicy policy,
    TimeProvider clock
)
{
    public const string ClientPolicy = "registrations";
    public const string ServerPolicy = "new-accounts";
    public const string ServerKey = "server";
    public static readonly TimeSpan Window = TimeSpan.FromDays(1);

    public const string TooManyFromClient =
        "Too many new accounts from this network today. Try again tomorrow.";
    public const string Paused =
        "This server isn't accepting new accounts right now. Try again tomorrow.";

    // `clientKey` is the client address group for password sign-ups, null for a
    // provider sign-up (the provider has verified the email already).
    public async Task EnsureAsync(string? clientKey, CancellationToken cancellationToken)
    {
        if (clientKey is not null && policy.RegistrationsPerClientPerDay is { } perClient)
        {
            var hit = await SharedWindow.HitAsync(
                store,
                ClientPolicy,
                clientKey,
                Window,
                clock.GetUtcNow(),
                cancellationToken
            );
            if (hit.Hits > perClient)
            {
                BackendTelemetry.RateLimitRejected(ClientPolicy);
                throw new BackendFailure(
                    FailureKind.RateLimited,
                    ErrorCodes.RateLimitRegistration,
                    TooManyFromClient
                )
                {
                    RetryAfter = hit.RetryAfter,
                };
            }
        }
        if (policy.NewAccountsPerDay is { } perDay)
        {
            var hit = await SharedWindow.HitAsync(
                store,
                ServerPolicy,
                ServerKey,
                Window,
                clock.GetUtcNow(),
                cancellationToken
            );
            if (hit.Hits > perDay)
            {
                BackendTelemetry.RateLimitRejected(ServerPolicy);
                throw new BackendFailure(
                    FailureKind.RateLimited,
                    ErrorCodes.RateLimitNewAccounts,
                    Paused
                )
                {
                    RetryAfter = hit.RetryAfter,
                };
            }
        }
    }
}
