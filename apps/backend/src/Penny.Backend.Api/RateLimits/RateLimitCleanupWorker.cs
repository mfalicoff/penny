using Penny.Backend.Application.Abstractions.Persistence;

namespace Penny.Backend.Api.RateLimits;

// Deletes ended rate-limit windows (MAZ-147) every ten minutes. Any number of processes
// may run it: the delete is idempotent. Only the exception type is logged.
public sealed partial class RateLimitCleanupWorker(
    IRateLimitStore store,
    TimeProvider clock,
    ILogger<RateLimitCleanupWorker> logger
) : BackgroundService
{
    public static readonly TimeSpan Interval = TimeSpan.FromMinutes(10);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await store.PurgeAsync(clock.GetUtcNow(), stoppingToken);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                return;
            }
            catch (Exception error)
            {
                Failed(logger, error.GetType().Name);
            }
            try
            {
                await Task.Delay(Interval, clock, stoppingToken);
            }
            catch (OperationCanceledException)
            {
                return;
            }
        }
    }

    [LoggerMessage(
        Level = LogLevel.Warning,
        Message = "Rate limit window cleanup failed ({ExceptionType}); it will be retried"
    )]
    private static partial void Failed(ILogger logger, string exceptionType);
}
