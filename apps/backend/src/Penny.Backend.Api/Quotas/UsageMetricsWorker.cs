using Penny.Backend.Application.Quotas;

namespace Penny.Backend.Api.Quotas;

// Refreshes the usage gauges (MAZ-147) every five minutes while telemetry is on. Every
// replica reports the same server-wide numbers; dashboards take the maximum.
public sealed partial class UsageMetricsWorker(
    UsageService usage,
    ILogger<UsageMetricsWorker> logger
) : BackgroundService
{
    public static readonly TimeSpan Interval = TimeSpan.FromMinutes(5);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await usage.RefreshMetricsAsync(stoppingToken);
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
                await Task.Delay(Interval, stoppingToken);
            }
            catch (OperationCanceledException)
            {
                return;
            }
        }
    }

    [LoggerMessage(
        Level = LogLevel.Warning,
        Message = "Usage metrics refresh failed ({ExceptionType}); it will be retried"
    )]
    private static partial void Failed(ILogger logger, string exceptionType);
}
