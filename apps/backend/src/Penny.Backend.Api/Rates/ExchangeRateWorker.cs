using Penny.Backend.Api.Configuration;
using Penny.Backend.Application.Diagnostics;
using Penny.Backend.Application.Households;
using Penny.Backend.Application.Rates;

namespace Penny.Backend.Api.Rates;

// Background ECB reference rate refresh (MAZ-151): one fetch at startup, then every
// `ExchangeRates__RefreshMinutes`; a failed fetch is logged by exception type and retried
// at the next interval. Every process may run it: the cache is an idempotent upsert of
// public data, so no lease is needed. After each refresh (also a failed one: the cache may
// already hold the publication) shared expenses with a provisional rate whose date now has
// a published one are finalised (SharedRateFinalizer, MAZ-151 phase 3), which is idempotent
// and locks each household. Logs carry counts only, never rates or amounts.
public sealed partial class ExchangeRateWorker(
    ExchangeRateRefresher refresher,
    SharedRateFinalizer finalizer,
    ExchangeRatesOptions options,
    ILogger<ExchangeRateWorker> logger
) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                var refresh = await refresher.RunOnceAsync(stoppingToken);
                Refreshed(logger, refresh.Quotes, refresh.Changed, refresh.History);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                return;
            }
            catch (Exception error)
            {
                Failed(logger, error.GetType().Name);
                BackendTelemetry.JobFailed(BackendTelemetry.ExchangeRatesJob, error.GetType().Name);
            }
            try
            {
                var finalization = await finalizer.RunOnceAsync(stoppingToken);
                if (finalization.Finalized > 0)
                    Finalized(logger, finalization.Finalized, finalization.Kept);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                return;
            }
            catch (Exception error)
            {
                FinalizeFailed(logger, error.GetType().Name);
                BackendTelemetry.JobFailed(BackendTelemetry.ExchangeRatesJob, error.GetType().Name);
            }
            try
            {
                await Task.Delay(options.RefreshInterval, stoppingToken);
            }
            catch (OperationCanceledException)
            {
                return;
            }
        }
    }

    [LoggerMessage(
        Level = LogLevel.Information,
        Message = "Fetched {Quotes} reference rates, {Changed} new or changed (full history: {History})"
    )]
    private static partial void Refreshed(ILogger logger, int quotes, int changed, bool history);

    [LoggerMessage(
        Level = LogLevel.Warning,
        Message = "Reference rate refresh failed ({ExceptionType}); it will be retried"
    )]
    private static partial void Failed(ILogger logger, string exceptionType);

    [LoggerMessage(
        Level = LogLevel.Information,
        Message = "Finalised {Finalized} provisional shared expense rates; {Kept} settled expenses keep theirs"
    )]
    private static partial void Finalized(ILogger logger, int finalized, int kept);

    [LoggerMessage(
        Level = LogLevel.Warning,
        Message = "Finalising provisional shared expense rates failed ({ExceptionType}); it will be retried"
    )]
    private static partial void FinalizeFailed(ILogger logger, string exceptionType);
}
