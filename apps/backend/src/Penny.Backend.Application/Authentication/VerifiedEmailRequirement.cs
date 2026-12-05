using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Mail;
using Penny.Backend.Domain.Errors;

namespace Penny.Backend.Application.Authentication;

// MAZ-147: with `Auth__RequireVerifiedEmail=true` on a server that sends email, an
// account must verify its email before it uploads receipts, creates a receipt address
// or invites people by email: the actions that cost storage and OCR or send email to
// strangers. Off by default, so on most servers nothing waits for verification (the
// MAZ-172 owner decision), and without email delivery nobody could verify.
public sealed class VerifiedEmailRequirement(
    RegistrationPolicy policy,
    MailPolicy mail,
    IAccountRepository accounts
)
{
    public const string Message =
        "Verify your email address first. Open the link we sent you, or send a new one from Settings.";

    public bool Active => policy.RequireVerifiedEmail && mail.Enabled;

    public async Task EnsureAsync(string userId, CancellationToken cancellationToken)
    {
        if (!Active)
            return;
        var user = await accounts.FindByIdAsync(userId, cancellationToken);
        if (user?.EmailVerifiedAt is null)
            throw new BackendFailure(
                FailureKind.Forbidden,
                ErrorCodes.AuthEmailUnverified,
                Message
            );
    }
}
