namespace Penny.Backend.Application.Purchases;

// Where a captured purchase came from (contract 2.9.0, MAZ-297): the Apple Pay Transaction
// automation (a tap), or a notification from Wallet, Wealthsimple or another named app.
public static class PurchaseSources
{
    public const string ApplePay = "apple_pay";
    public const string Wallet = "wallet";
    public const string Wealthsimple = "wealthsimple";
    public const string Other = "other";
    public const int MaxAppLength = 30;

    public static readonly IReadOnlyList<string> All = [ApplePay, Wallet, Wealthsimple, Other];
}
