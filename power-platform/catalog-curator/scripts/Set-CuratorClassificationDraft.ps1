#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ProjectDirectory,
    [string]$InstructionsPath = (Join-Path $PSScriptRoot '..\drafts\curator-classification-instructions.txt'),
    [switch]$IncludeClassificationRouting
)

$ErrorActionPreference = 'Stop'
$project = (Resolve-Path -LiteralPath $ProjectDirectory).Path
$connection = Get-Content -LiteralPath (Join-Path $project '.mcs\conn.json') -Raw | ConvertFrom-Json
if ($connection.AgentId -ne 'e0e0e0e0-0000-4000-8000-000000000015' -or
    $connection.EnvironmentId -ne 'e0e0e0e0-0000-4000-8000-000000000003' -or
    ([string]$connection.DataverseEndpoint).TrimEnd('/') -cne
        'https://example-org.crm.dynamics.com') {
    throw 'The sync project is not the approved existing Curator/environment.'
}

$instructions = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $InstructionsPath).Path).
    Replace("`r`n", "`n").TrimEnd("`n")
if ([string]::IsNullOrWhiteSpace($instructions) -or $instructions.Length -gt 8000 -or
    $instructions.Contains("`r")) {
    throw 'Instructions must be nonempty, use supported newlines and fit the 8000-character budget.'
}

$path = Join-Path $project 'agent.mcs.yml'
$original = [IO.File]::ReadAllText($path)
$pattern = '(?ms)\A(?<prefix>.*?^instructions: \|-\r?\n)(?<body>.*?)(?<suffix>^gptCapabilities:\r?\n.*)\z'
$match = [regex]::Match($original, $pattern, [Text.RegularExpressions.RegexOptions]::None,
    [TimeSpan]::FromSeconds(2))
if (-not $match.Success -or
    [regex]::Matches($original, '(?m)^instructions:').Count -ne 1 -or
    [regex]::Matches($original, '(?m)^kind: GptComponentMetadata\r?$').Count -ne 1 -or
    [regex]::IsMatch($match.Groups['body'].Value, '(?m)^(?!  |\r?$).+')) {
    throw 'Unexpected agent instruction scalar; no file was changed.'
}

$newline = if ($match.Groups['prefix'].Value.EndsWith("`r`n")) { "`r`n" } else { "`n" }
$body = (($instructions.Split("`n") | ForEach-Object {
    if ($_.Length) { '  ' + $_ } else { '' }
}) -join $newline) + $newline
$updated = $match.Groups['prefix'].Value + $body + $match.Groups['suffix'].Value
$actionPath = $null
$actionUpdated = $null
if ($IncludeClassificationRouting) {
    $actionPath = Join-Path $project 'actions\CapstoneCuratorRegistryLookup.mcs.yml'
    $actionOriginal = [IO.File]::ReadAllText($actionPath)
    $descriptionPath = Join-Path $PSScriptRoot '..\drafts\curator-registry-classification-tool-description.txt'
    $description = [IO.File]::ReadAllText($descriptionPath).TrimEnd("`r", "`n")
    $descriptionMatch = [regex]::Match($actionOriginal, '(?m)^modelDescription: [^\r\n]+\r?$')
    if (-not $descriptionMatch.Success -or [string]::IsNullOrWhiteSpace($description) -or
        $description.Length -gt 1024 -or $description.Contains(': ') -or
        $description.Contains("`n") -or $description.Contains("`r") -or
        $actionOriginal -notmatch '(?m)^modelDisplayName: ReadRegistryCatalog\r?$' -or
        $actionOriginal -notmatch '(?m)^  flowId: e0e0e0e0-0000-4000-8000-000000000024\r?$' -or
        $actionOriginal -notmatch '(?m)^    mode: Invoker\r?$' -or
        [regex]::Matches($actionOriginal, '(?m)^modelDescription:').Count -ne 1) {
        throw 'Unexpected Registry tool routing boundary; no files were changed.'
    }
    $ending = if ($descriptionMatch.Value.EndsWith("`r")) { "`r" } else { '' }
    $actionUpdated = $actionOriginal.Substring(0, $descriptionMatch.Index) +
        'modelDescription: ' + $description + $ending +
        $actionOriginal.Substring($descriptionMatch.Index + $descriptionMatch.Length)
}

if ($updated -cne $original) {
    [IO.File]::WriteAllText($path, $updated, [Text.UTF8Encoding]::new($false))
}
if ($actionPath -and $actionUpdated -cne $actionOriginal) {
    [IO.File]::WriteAllText($actionPath, $actionUpdated, [Text.UTF8Encoding]::new($false))
}

[pscustomobject]@{
    operation = 'local_sync_instruction_staging_only'
    cloud_write = $false
    instructions_characters = $instructions.Length
    changed = $updated -cne $original
    routing_changed = [bool]($actionPath -and $actionUpdated -cne $actionOriginal)
    agent_file = $path
    agent_file_sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
}
