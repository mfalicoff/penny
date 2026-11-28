using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Domain.Ledgers;

namespace Penny.Backend.Application.Households;

// The rate for a date between two currencies from the cached ECB quotes, with the GET
// /api/rates rules: the latest publication on or before the date (after the latest
// publication, the latest, provisionally) and the cross rate of the per-euro quotes. Null
// when rates are turned off, nothing is cached for the date, or either currency isn't
// quoted. Reads each publication once per instance (one request or one finaliser pass).
public sealed class RateResolver(
    IExchangeRateRepository rates,
    bool enabled,
    CancellationToken cancellationToken
)
{
    private readonly Dictionary<DateOnly, RatePublication?> publications = [];
    private readonly Dictionary<DateOnly, Dictionary<string, string>> quotes = [];
    private bool latestRead;
    private DateOnly? latest;

    public async Task<HomeRate?> RateAsync(DateOnly date, string from, string to)
    {
        if (!enabled || await PublicationAsync(date) is not { } publication)
            return null;
        if (!quotes.TryGetValue(publication.Date, out var perEuro))
        {
            // Units per euro, the euro itself included.
            perEuro = new(StringComparer.Ordinal) { ["EUR"] = "1" };
            foreach (var rate in await rates.ReadAsync(publication.Date, cancellationToken))
                if (Currencies.IsCurrency(rate.Currency) && Currencies.ValidRate(rate.PerEuro))
                    perEuro[rate.Currency] = rate.PerEuro;
            quotes[publication.Date] = perEuro;
        }
        return
            perEuro.TryGetValue(from, out var fromPerEuro)
            && perEuro.TryGetValue(to, out var toPerEuro)
            && Currencies.CrossRate(fromPerEuro, toPerEuro) is { } cross
            ? new HomeRate(cross, publication)
            : null;
    }

    private async Task<RatePublication?> PublicationAsync(DateOnly date)
    {
        if (publications.TryGetValue(date, out var known))
            return known;
        if (!latestRead)
        {
            latest = await rates.LatestDateAsync(cancellationToken);
            latestRead = true;
        }
        var onOrBefore =
            latest is { } last && date >= last
                ? last
                : await rates.LatestOnOrBeforeAsync(date, cancellationToken);
        var publication = Currencies.PublishedRateDate(
            new[] { onOrBefore, latest }.OfType<DateOnly>(),
            date
        );
        publications[date] = publication;
        return publication;
    }
}
