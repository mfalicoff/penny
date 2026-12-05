namespace Penny.Backend.IntegrationTests.Infrastructure;

// System time unless a test pins it; ApiFixture.ResetAsync unpins it between tests.
public sealed class TestClock : TimeProvider
{
    private DateTimeOffset? now;

    public override DateTimeOffset GetUtcNow() => now ?? base.GetUtcNow();

    public void Set(DateTimeOffset value) => now = value;

    // Shared rate limits count in windows aligned to the Unix epoch (MAZ-147). A test that
    // fills a limit freezes the clock first, so its requests can't straddle a window end.
    public void Freeze() => now = base.GetUtcNow();

    public void Reset() => now = null;
}
