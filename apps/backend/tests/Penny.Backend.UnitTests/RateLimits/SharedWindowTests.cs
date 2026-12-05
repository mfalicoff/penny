using Penny.Backend.Application.RateLimits;
using Shouldly;
using Xunit;

namespace Penny.Backend.UnitTests.RateLimits;

// MAZ-147: every process computes the same window from the same instant.
public sealed class SharedWindowTests
{
    [Theory]
    [InlineData("2026-06-01T12:34:56.789Z", 1, "2026-06-01T12:34:00Z")]
    [InlineData("2026-06-01T12:34:56Z", 15, "2026-06-01T12:30:00Z")]
    [InlineData("2026-06-01T12:34:56+02:00", 1440, "2026-06-01T00:00:00Z")]
    [InlineData("2026-06-01T00:00:00Z", 10, "2026-06-01T00:00:00Z")]
    public void whenInstantGiven_Start_ShouldAlignToTheEpoch(
        string instant,
        int minutes,
        string expected
    ) =>
        SharedWindow.Start(Parse(instant), TimeSpan.FromMinutes(minutes)).ShouldBe(Parse(expected));

    [Fact]
    public void whenKeysDiffer_PartitionHash_ShouldDifferAndHideTheKey()
    {
        var hash = SharedWindow.PartitionHash("auth", "198.51.100.7");
        hash.ShouldMatch("^[0-9a-f]{64}$");
        hash.ShouldNotContain("198");
        hash.ShouldBe(SharedWindow.PartitionHash("auth", "198.51.100.7"));
        hash.ShouldNotBe(SharedWindow.PartitionHash("invites", "198.51.100.7"));
        hash.ShouldNotBe(SharedWindow.PartitionHash("auth", "198.51.100.8"));
    }

    private static DateTimeOffset Parse(string value) =>
        DateTimeOffset.Parse(value, System.Globalization.CultureInfo.InvariantCulture);
}
