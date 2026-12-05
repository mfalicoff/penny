using Penny.Backend.Application.Quotas;

namespace Penny.Backend.Api.Contracts;

public sealed record UsageMeasureResponse(long Used, long? Limit)
{
    public static UsageMeasureResponse From(UsageMeasure measure) =>
        new(measure.Used, measure.Limit);
}
