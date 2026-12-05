namespace Penny.Backend.Application.Quotas;

// `Limit` is null when the server sets no quota for the resource.
public sealed record UsageMeasure(long Used, long? Limit);
