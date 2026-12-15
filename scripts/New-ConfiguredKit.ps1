#requires -Version 7.2
<#
.SYNOPSIS
Writes a copy of this kit with the example IDs replaced by your own values.
.DESCRIPTION
The kit ships with example placeholders (for example
e0e0e0e0-0000-4000-8000-000000000001 for the tenant ID) so that it contains no
real tenant data. This script reads config\environment.json, checks every value,
and writes a configured copy to .local-data\configured-kit (git-ignored).
Run the cloud-facing scripts from that copy, never from the source kit.

Offline only: no sign-in, no network calls, no cloud changes. The source kit is
never modified. An existing output directory is never overwritten.
.PARAMETER ConfigPath
Your filled-in copy of config\environment.template.json.
.PARAMETER OutputDirectory
Where to write the configured copy. Must not exist yet.
.PARAMETER AllowIncomplete
Keep the example value for keys you have not filled in yet (for example a bot
ID you will only get later). Without it, any "<...>" value stops the script.
.EXAMPLE
pwsh -NoProfile -File .\scripts\New-ConfiguredKit.ps1
.EXAMPLE
pwsh -NoProfile -File .\scripts\New-ConfiguredKit.ps1 -AllowIncomplete -OutputDirectory .local-data\configured-kit-2
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'config\environment.json'),
    [string]$OutputDirectory = (Join-Path (Split-Path $PSScriptRoot -Parent) '.local-data\configured-kit'),
    [switch]$AllowIncomplete
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$templatePath = Join-Path $root 'config\environment.template.json'

function Get-Uuid5([string]$Namespace, [string]$Name) {
    $ns = [Convert]::FromHexString(([guid]$Namespace).ToString('N'))
    $data = $ns + [Text.Encoding]::UTF8.GetBytes($Name)
    $hash = [Security.Cryptography.SHA1]::HashData([byte[]]$data)[0..15]
    $hash[6] = ($hash[6] -band 0x0F) -bor 0x50
    $hash[8] = ($hash[8] -band 0x3F) -bor 0x80
    return ([guid]::new([Convert]::ToHexString([byte[]]$hash))).ToString('D')
}

if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
    throw "Config not found: $ConfigPath. Copy config\environment.template.json to config\environment.json and fill it in."
}
$output = [IO.Path]::GetFullPath($OutputDirectory)
if (Test-Path -LiteralPath $output) { throw "Output already exists: $output. Delete it or choose another -OutputDirectory." }

$template = (Get-Content -LiteralPath $templatePath -Raw | ConvertFrom-Json -AsHashtable).values
$config = (Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json -AsHashtable).values
if ($null -eq $config) { throw 'The config file must keep the "values" object from the template.' }

$guidPattern = '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
$resolved = [ordered]@{}
$missing = [Collections.Generic.List[string]]::new()
foreach ($key in $template.Keys) {
    $entry = $template[$key]
    if ($entry.derived) { continue }
    $value = if ($config.ContainsKey($key)) { [string]$config[$key].value } else { '' }
    if ([string]::IsNullOrWhiteSpace($value) -or $value -match '^<.*>$') {
        # Packaged keys are fixed by the solution package; optional keys belong to features you may skip.
        if ($entry.packaged -or $entry.optional) { $resolved[$key] = $entry.example; continue }
        $missing.Add($key)
        if ($AllowIncomplete) { $resolved[$key] = $entry.example }
        continue
    }
    $value = $value.Trim()
    if ($entry.example -match $guidPattern) {
        if ($value -notmatch $guidPattern) { throw "$key must be a GUID." }
        $value = $value.ToLowerInvariant()
    } elseif ($entry.example -match '^[0-9a-f]{32}$') {
        if ($value -notmatch '^[0-9a-fA-F]{32}$') { throw "$key must be 32 hexadecimal characters." }
        $value = $value.ToLowerInvariant()
    } elseif ($key -eq 'DATAVERSE_URL') {
        $value = $value.TrimEnd('/')
        if ($value -notmatch '^https://[a-z0-9-]+\.crm[0-9]*\.dynamics\.com$') { throw 'DATAVERSE_URL must look like https://yourorg.crm.dynamics.com' }
    } elseif ($key -like '*_UPN') {
        if ($value -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') { throw "$key must be a sign-in name such as user@contoso.com." }
    } elseif ($key -eq 'TENANT_DOMAIN_PREFIX') {
        if ($value -notmatch '^[a-z0-9-]+$') { throw 'TENANT_DOMAIN_PREFIX must be the lowercase part before .onmicrosoft.com.' }
    }
    $resolved[$key] = $value
}
if ($missing.Count -and -not $AllowIncomplete) {
    throw ('Fill in these keys (or use -AllowIncomplete): ' + ($missing -join ', '))
}

$replacements = [ordered]@{}
foreach ($key in $resolved.Keys) {
    if ($resolved[$key] -cne $template[$key].example) { $replacements[$template[$key].example] = $resolved[$key] }
}
$derivedRoles = [ordered]@{
    BOARD_ROLE_ID                        = 'Capstone Authority Scope Submitter'
    AUTHORITY_BOARD_RECORDER_ROLE_ID     = 'Capstone Authority Human Board Recorder'
    AUTHORITY_SPONSOR_ROLE_ID            = 'Capstone Authority Human Sponsor'
    AUTHORITY_PREPARATION_READER_ROLE_ID = 'Capstone Authority Preparation Reader'
}
$derivedValues = [ordered]@{}
foreach ($key in $derivedRoles.Keys) {
    $derivedValues[$key] = Get-Uuid5 $resolved.TENANT_ID ($resolved.POWER_PLATFORM_ENVIRONMENT_ID + ':' + $resolved.DATAVERSE_BUSINESS_UNIT_ID + ':' + $derivedRoles[$key])
    $replacements[$template[$key].example] = $derivedValues[$key]
}

# GUIDs also appear without hyphens (for example in Dataverse names); replace both forms.
foreach ($example in @($replacements.Keys)) {
    if ($example -match $guidPattern) { $replacements[$example.Replace('-', '')] = $replacements[$example].Replace('-', '') }
}
$ordered = @($replacements.Keys | Sort-Object { $_.Length } -Descending)
$pattern = ($ordered | ForEach-Object { [regex]::Escape($_) }) -join '|'
$lookup = @{}
foreach ($k in $ordered) { $lookup[$k.ToLowerInvariant()] = $replacements[$k] }
$evaluator = [Text.RegularExpressions.MatchEvaluator]{
    param($m)
    $new = $lookup[$m.Value.ToLowerInvariant()]
    if ($m.Value -cmatch '[A-F]' -and $m.Value -cnotmatch '[a-f]') { $new.ToUpperInvariant() } else { $new }
}

Push-Location $root
try { $files = @(git ls-files --cached --others --exclude-standard 2>$null) } finally { Pop-Location }
if (-not $files.Count) { throw 'Could not list kit files with git. Run this from a git checkout of the kit.' }
$textExtensions = '.ps1', '.psm1', '.py', '.md', '.json', '.yml', '.yaml', '.txt', '.csx', '.cs', '.csproj', '.xml', '.runsettings', '.cjs', '.js'
$changed = 0
foreach ($relative in $files) {
    if ($relative -like 'config/environment*.json' -or $relative -like '.local-data/*') { continue }
    $source = Join-Path $root $relative
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { continue }
    $target = Join-Path $output $relative
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent)
    $extension = [IO.Path]::GetExtension($relative).ToLowerInvariant()
    # Solution package source also holds extensionless text files (Copilot Studio topic "data").
    $isText = $textExtensions -contains $extension -or ($relative -like 'solution/src/*/botcomponents/*/data')
    if ($isText -and $pattern) {
        $bytes = [IO.File]::ReadAllBytes($source)
        $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
        $text = [IO.File]::ReadAllText($source)
        $new = [regex]::Replace($text, $pattern, $evaluator, 'IgnoreCase')
        if ($new -cne $text) { $changed++ }
        [IO.File]::WriteAllText($target, $new, [Text.UTF8Encoding]::new($hasBom))
    } else {
        Copy-Item -LiteralPath $source -Destination $target
    }
}

Write-Host "Configured copy written to $output ($changed files personalised, $($files.Count) files total)."
foreach ($key in $derivedValues.Keys) { Write-Host "Derived ${key}: $($derivedValues[$key])" }
if ($missing.Count) { Write-Warning ('Still using example values for: ' + ($missing -join ', ')) }
Write-Warning ('Some Catalog Curator Set-*.ps1 scripts pin a SHA-256 of the exact flow shape they expect. ' +
    'With your IDs the shape hash changes, so the first run stops and prints "Observed shape SHA-256". ' +
    'Review the source flow, then update that constant in the configured copy. See docs/SETUP.md.')
Write-Host 'Run the offline tests in the source kit (scripts\test-local.ps1), not in the configured copy.'
