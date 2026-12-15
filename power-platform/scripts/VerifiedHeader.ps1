# Shared token helper. Invoke-NativeAuthorityAuthoring.ps1 loads only the
# Get-VerifiedHeader function from this file (via the PowerShell AST).
# It expects $tenant, $actor and $context to be defined by the caller.

function Get-VerifiedHeader([string]$Resource) {
    try {
        $token = Get-AzAccessToken -TenantId $tenant -ResourceUrl $Resource -DefaultProfile $context
        $plain = [Net.NetworkCredential]::new('', $token.Token).Password
        $part = $plain.Split('.')[1].Replace('-', '+').Replace('_', '/')
        $part = $part.PadRight($part.Length + ((4 - $part.Length % 4) % 4), '=')
        $claims = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($part)) | ConvertFrom-Json
        if ($claims.tid -ne $tenant -or $claims.oid -ne $actor -or
            $claims.aud.TrimEnd('/') -ne $Resource.TrimEnd('/') -or
            ($claims.exp -isnot [int] -and $claims.exp -isnot [long]) -or
            $claims.exp -le [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) {
            throw 'Actual workload token tenant/actor/audience mismatch'
        }
        return @{ Authorization = "Bearer $plain"; Accept = 'application/json' }
    } finally {
        $plain = $null; $part = $null; $claims = $null; $token = $null
    }
}
