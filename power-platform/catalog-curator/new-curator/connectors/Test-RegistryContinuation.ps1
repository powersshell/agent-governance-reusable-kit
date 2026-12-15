$ErrorActionPreference = 'Stop'
$code = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'registry-continuation.csx')
$harness = @'
using System;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;

public abstract class ScriptBase
{
    public TestContext Context { get; } = new TestContext();
    public CancellationToken CancellationToken => CancellationToken.None;
    public abstract Task<HttpResponseMessage> ExecuteAsync();
    public static StringContent CreateJsonContent(string value) => new StringContent(value);
}

public sealed class TestContext
{
    public HttpRequestMessage Request { get; set; }
    public int Sends { get; private set; }
    public Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellation)
    {
        Sends++;
        return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK));
    }
}
'@
Add-Type -TypeDefinition ($harness + "`n" + $code)

$root = 'https://graph.microsoft.com/v1.0/copilot/admin/catalog/packages'
$definition = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'registry.openapi.json') |
    ConvertFrom-Json
$header = $definition.paths.'/v1.0/copilot/admin/catalog/packages'.get.parameters[0].name

function Assert-Request($InputUri, $Links, $ExpectedUri, $Method = [System.Net.Http.HttpMethod]::Get) {
    $script = [Script]::new()
    $request = [System.Net.Http.HttpRequestMessage]::new($Method, $InputUri)
    $script.Context.Request = $request
    try {
        if ($null -ne $Links -and -not $request.Headers.TryAddWithoutValidation($header, [string[]]$Links)) {
            throw 'Fixture could not set the continuation header.'
        }
        $response = $script.ExecuteAsync().GetAwaiter().GetResult()
        try {
            if ($ExpectedUri) {
                if ($response.StatusCode -ne 200 -or $script.Context.Sends -ne 1 -or
                    $request.RequestUri.OriginalString -cne $ExpectedUri -or $request.Headers.Contains($header)) {
                    throw 'Expected one forwarding call with the exact URI and no internal header.'
                }
            } elseif ($response.StatusCode -ne 400 -or $script.Context.Sends -ne 0) {
                throw 'Expected an explicit rejection with no forwarding call.'
            }
        } finally { $response.Dispose() }
    } finally { $request.Dispose() }
}

Assert-Request $root $null $root
Assert-Request "$root/P_fixture" $null "$root/P_fixture"
$next = $root + '?%24skiptoken=a%2Bb%3D&%24filter=example%20value'
Assert-Request $root @($next) $next
foreach ($bad in @(
    'https://graph.microsoft.com.example.invalid/v1.0/copilot/admin/catalog/packages?x=1',
    'https://graph.microsoft.com@other.invalid/v1.0/copilot/admin/catalog/packages?x=1',
    'https://graph.microsoft.com:443/v1.0/copilot/admin/catalog/packages?x=1',
    'https://graph.microsoft.com/v1.0/users?x=1',
    "$next#fragment", "$next with-space", "$root`?"
)) {
    Assert-Request $root @($bad) $null
}
Assert-Request $root @($next, $next) $null
Assert-Request "$root/P_fixture" @($next) $null
Assert-Request $root @($next) $null ([System.Net.Http.HttpMethod]::Post)
'Registry continuation fixtures passed.'
