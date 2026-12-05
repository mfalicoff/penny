namespace Penny.Backend.Application.Authentication;

// Who may create an account (MAZ-53) and the sign-up abuse controls (MAZ-147):
// `NewAccountsPerDay` caps every new account on the server (password and provider) per
// UTC day, `RegistrationsPerClientPerDay` caps password sign-ups per client address,
// and `RequireVerifiedEmail` holds back the actions that cost money or reach other
// people until the account's email is verified (only while the server sends email).
public sealed record RegistrationPolicy(
    bool AllowRegistration,
    bool RequireVerifiedEmail = false,
    int? NewAccountsPerDay = null,
    int? RegistrationsPerClientPerDay = null
);
