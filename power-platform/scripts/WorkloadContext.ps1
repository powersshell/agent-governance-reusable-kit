function Get-CapstoneWorkloadContext(
    [string]$Audience, $Context, [string]$ExpectedTenant, [string]$ExpectedActor
) {
    $token = Get-AzAccessToken -TenantId $ExpectedTenant -ResourceUrl $Audience `
        -DefaultProfile $Context -Verbose:$false -Debug:$false
    if ($token.TenantId -ne $ExpectedTenant -or
        $token.ExpiresOn -le [DateTimeOffset]::UtcNow.AddMinutes(5)) {
        throw 'Workload token tenant or expiry is unresolved.'
    }
    $plain = $null
    try {
        $plain = if ($token.Token -is [securestring]) {
            [Net.NetworkCredential]::new('', $token.Token).Password
        } elseif ($token.Token -is [string]) { $token.Token } else {
            throw 'Unsupported token representation.'
        }
        $parts = $plain.Split('.')
        if ($parts.Length -ne 3) { throw 'JWT workload context is unresolved.' }
        $part = $parts[1].Replace('-', '+').Replace('_', '/')
        $part = $part.PadRight($part.Length + ((4 - $part.Length % 4) % 4), '=')
        $claims = [Text.Encoding]::UTF8.GetString(
            [Convert]::FromBase64String($part)) | ConvertFrom-Json
        if ($claims.tid -ne $ExpectedTenant -or $claims.oid -ne $ExpectedActor -or
            $claims.aud -isnot [string] -or
            $claims.aud.TrimEnd('/') -cne $Audience.TrimEnd('/') -or
            [long]$claims.exp -le [DateTimeOffset]::UtcNow.AddMinutes(5).ToUnixTimeSeconds()) {
            throw 'Actual workload token tenant, caller, audience or expiry differs.'
        }
        return [pscustomobject]@{
            Headers = @{ Authorization = 'Bearer ' + $plain; Accept = 'application/json' }
            Evidence = [ordered]@{
                audience = $Audience; tenant_id = $claims.tid; caller_object_id = $claims.oid
                expires_at = [DateTimeOffset]::FromUnixTimeSeconds($claims.exp).ToString('o')
            }
        }
    } finally { $plain = $null; $token = $null }
}
