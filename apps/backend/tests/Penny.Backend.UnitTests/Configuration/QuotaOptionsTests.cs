using Microsoft.Extensions.Configuration;
using Penny.Backend.Api.Configuration;
using Penny.Backend.Application.Quotas;
using Shouldly;
using Xunit;

namespace Penny.Backend.UnitTests.Configuration;

// MAZ-147: every quota is off unless the operator sets it; 0 also means off.
public sealed class QuotaOptionsTests
{
    private static QuotaSettings Read(params (string Key, string Value)[] values) =>
        QuotaOptions.Read(
            new ConfigurationBuilder()
                .AddInMemoryCollection(
                    values.Select(pair => new KeyValuePair<string, string?>(pair.Key, pair.Value))
                )
                .Build()
        );

    [Fact]
    public void whenNothingConfigured_Read_ShouldLimitNothing() =>
        Read().ShouldBe(QuotaSettings.Unlimited);

    [Fact]
    public void whenQuotasConfigured_Read_ShouldParseThem()
    {
        var quotas = Read(
            ("Quotas:ReceiptStorageMegabytes", "500"),
            ("Quotas:OcrJobsPerMonth", "200"),
            ("Quotas:EmbeddingsPerMonth", "50000")
        );
        quotas.ReceiptStorageBytes.ShouldBe(500L * 1024 * 1024);
        quotas.OcrJobsPerMonth.ShouldBe(200);
        quotas.EmbeddingsPerMonth.ShouldBe(50_000);
    }

    [Fact]
    public void whenQuotaIsZero_Read_ShouldLeaveItOff() =>
        Read(("Quotas:OcrJobsPerMonth", "0")).OcrJobsPerMonth.ShouldBeNull();

    [Theory]
    [InlineData("Quotas:ReceiptStorageMegabytes", "-1")]
    [InlineData("Quotas:ReceiptStorageMegabytes", "1.5")]
    [InlineData("Quotas:OcrJobsPerMonth", "lots")]
    [InlineData("Quotas:EmbeddingsPerMonth", "1000000001")]
    public void whenValueInvalid_Read_ShouldFailWithSettingName(string key, string value)
    {
        var error = Should.Throw<InvalidOperationException>(() => Read((key, value)));
        error.Message.ShouldContain(key);
    }

    [Theory]
    [InlineData("2026-03-15T12:00:00Z", "2026-03-01")]
    [InlineData("2026-03-31T23:59:59Z", "2026-03-01")]
    [InlineData("2026-04-01T00:30:00+01:00", "2026-03-01")]
    public void whenInstantGiven_MonthOf_ShouldUseTheUtcMonth(string instant, string month) =>
        QuotaSettings
            .MonthOf(
                DateTimeOffset.Parse(instant, System.Globalization.CultureInfo.InvariantCulture)
            )
            .ShouldBe(DateOnly.Parse(month, System.Globalization.CultureInfo.InvariantCulture));
}
