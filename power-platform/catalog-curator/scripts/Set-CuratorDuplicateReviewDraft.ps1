#requires -Version 7.0
<#
.SYNOPSIS
Stages a separate explicit duplicate-review topic in a local existing-Advisor project.
.DESCRIPTION
Local files only; no authentication, flow/model invocation, sync or publication.
Never edits agent instructions, tools, flows, existing classification topics or
connection metadata. A different existing destination is never overwritten.
Local connection metadata guards identity; it is NOT live tenant verification.

Offline authoring reference (experimental, not the native topic checker):
https://github.com/microsoft/skills-for-copilot-studio/blob/9c42d3a612c6e06389b6e5b4eed579aaed1a8b63/reference/bot.schema.yaml-authoring.json
Before any authorized native use, validate Power Fx/ParseValue/loop/flow bindings
and the native prompt input/output bindings in the native topic checker, then separately
authorize publication and bounded checks. No local test establishes those gates.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ProjectDirectory,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedDraftSha256
)
$ErrorActionPreference = 'Stop'
$project = (Resolve-Path -LiteralPath $ProjectDirectory).ProviderPath
$connection = Get-Content -LiteralPath (Join-Path $project '.mcs\conn.json') -Raw |
    ConvertFrom-Json
if ($connection.AgentId -ne 'e0e0e0e0-0000-4000-8000-000000000015' -or
    $connection.EnvironmentId -ne 'e0e0e0e0-0000-4000-8000-000000000003' -or
    ([string]$connection.DataverseEndpoint).TrimEnd('/') -cne
        'https://example-org.crm.dynamics.com') {
    throw 'The local project is not the approved existing Advisor/environment.'
}
$source = Join-Path $PSScriptRoot '..\drafts\curator-explicit-duplicate-review.topic.mcs.yml'
$bytes = [IO.File]::ReadAllBytes($source)
$hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
if ($hash -ine $ExpectedDraftSha256) {
    throw 'ExpectedDraftSha256 does not match the reviewed duplicate topic; no file was changed.'
}
$directory = Join-Path $project 'topics'
$target = Join-Path $directory 'CuratorExplicitDuplicateReview.mcs.yml'
if ((Test-Path -LiteralPath $directory) -and
    ((Get-Item -LiteralPath $directory).PSIsContainer -eq $false -or
    (Get-Item -LiteralPath $directory).Attributes.HasFlag([IO.FileAttributes]::ReparsePoint))) {
    throw 'The topics destination must be a directory, not a file or reparse point.'
}
$changed = $true
if (Test-Path -LiteralPath $target) {
    $existing = Get-Item -LiteralPath $target
    if ($existing.PSIsContainer -or $existing.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint) -or
        (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ine $hash) {
        throw 'A different duplicate-review topic already exists; no source was overwritten.'
    }
    $changed = $false
} else {
    if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ine $hash) {
        throw 'The reviewed duplicate topic changed during staging; no file was written.'
    }
    $null = New-Item -ItemType Directory -Path $directory -Force
    $stream = [IO.File]::Open($target, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
}
[pscustomobject]@{
    operation = 'local_explicit_duplicate_review_topic_staging_only'
    cloud_write = $false
    tenant_verified = $false
    native_validation_required = $true
    changed = $changed
    topic_file = $target
    topic_sha256 = $hash
    flow_id = 'e0e0e0e0-0000-4000-8000-000000000024'
    source_page = 1
    maximum_candidate_detail_calls = 5
    maximum_total_flow_calls = 7
    maximum_aggregate_characters = 60000
    generated_recommendation_calls_if_executed = 'at most one after exact-bound collection; not executed by this stager'
}
