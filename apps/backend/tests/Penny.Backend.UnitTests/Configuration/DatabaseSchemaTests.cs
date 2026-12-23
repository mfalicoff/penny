using Penny.Backend.Persistence.Schema;
using Xunit;

namespace Penny.Backend.UnitTests.Configuration;

public sealed class DatabaseSchemaTests
{
    [Theory]
    [InlineData(17, false)]
    [InlineData(18, true)]
    [InlineData(19, true)]
    [InlineData(20, false)]
    public void whenServerHasMajor_SupportsPostgres_ShouldAcceptOnlySupportedMajors(
        int major,
        bool supported
    ) => Assert.Equal(supported, DatabaseSchema.SupportsPostgres(new Version(major, 4)));
}
