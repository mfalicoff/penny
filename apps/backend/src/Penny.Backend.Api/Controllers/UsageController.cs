using Microsoft.AspNetCore.Mvc;
using Penny.Backend.Api.Authentication;
using Penny.Backend.Api.Contracts;
using Penny.Backend.Application.Quotas;

namespace Penny.Backend.Api.Controllers;

// The signed-in account's usage and quotas (MAZ-147, docs/self-hosting/quotas.md):
// receipt storage, and this month's receipt text extractions and search embeddings.
// Session-protected by the fallback policy.
[ApiController]
[Route("api/usage")]
[ProducesResponseType<ApiError>(401)]
[ProducesResponseType<ApiError>(500)]
public sealed class UsageController(UsageService usage) : ControllerBase
{
    [HttpGet(Name = "getApiUsage")]
    [ProducesResponseType<UsageResponse>(200)]
    public async Task<ActionResult<UsageResponse>> Read(CancellationToken cancellationToken) =>
        Ok(UsageResponse.From(await usage.ReadAsync(User.Session().UserId, cancellationToken)));
}
