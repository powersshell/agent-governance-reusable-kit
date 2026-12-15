#requires -Version 7.0
<#
.SYNOPSIS
Stages only the explicit classification topic in an approved local Curator sync project.
.DESCRIPTION
Local files only. Does not authenticate, run an agent/flow, publish or change funding.
The source is a public AdaptiveDialog draft. Existing agent/tool/backend sources are
never edited. A different existing topic is never overwritten; identical staging is
idempotent. Local connection metadata is an identity guard, not tenant verification.

Before native use, independently verify tenant/scope, run the native topic checker
(Power Fx, trigger handling and the existing flow's text/profileMarkdown string bindings),
then publish and perform only separately authorized bounded checks.

Offline syntax reference:
https://github.com/microsoft/skills-for-copilot-studio/blob/main/reference/bot.schema.yaml-authoring.json
The official schema-lookup.bundle.js validate command checks YAML/node shape, not
native Power Fx evaluation, tenant context, source restriction or runtime behavior.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ProjectDirectory,
    [Parameter(Mandatory)]
    [ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedDraftSha256
)

$ErrorActionPreference = 'Stop'
$project = (Resolve-Path -LiteralPath $ProjectDirectory).Path
$connection = Get-Content -LiteralPath (Join-Path $project '.mcs\conn.json') -Raw |
    ConvertFrom-Json
if ($connection.AgentId -ne 'e0e0e0e0-0000-4000-8000-000000000015' -or
    $connection.EnvironmentId -ne 'e0e0e0e0-0000-4000-8000-000000000003' -or
    ([string]$connection.DataverseEndpoint).TrimEnd('/') -cne
        'https://example-org.crm.dynamics.com') {
    throw 'The local sync project is not the approved existing Curator/environment.'
}

$source = Join-Path $PSScriptRoot '..\drafts\curator-explicit-classification.topic.mcs.yml'
$bytes = [IO.File]::ReadAllBytes($source)
$sourceHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).
    ToLowerInvariant()
if ($sourceHash -ine $ExpectedDraftSha256) {
    throw 'ExpectedDraftSha256 does not match the reviewed topic; no file was changed.'
}

$topicDirectory = Join-Path $project 'topics'
$target = Join-Path $topicDirectory 'CuratorExplicitClassification.mcs.yml'
if ((Test-Path -LiteralPath $topicDirectory) -and
    (Get-Item -LiteralPath $topicDirectory).Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)) {
    throw 'The topic directory must not be a reparse point; no file was changed.'
}
$changed = $true
if (Test-Path -LiteralPath $target) {
    $existing = Get-Item -LiteralPath $target
    if ($existing.PSIsContainer -or $existing.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint) -or
        (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ine $sourceHash) {
        throw 'A different topic already exists; no existing source was overwritten.'
    }
    $changed = $false
} else {
    $null = New-Item -ItemType Directory -Path $topicDirectory -Force
    $stream = [IO.File]::Open($target, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
    try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
}

[pscustomobject]@{
    operation = 'local_explicit_topic_staging_only'
    cloud_write = $false
    tenant_verified = $false
    native_validation_required = $true
    changed = $changed
    topic_file = $target
    topic_sha256 = $sourceHash
    flow_id = 'e0e0e0e0-0000-4000-8000-000000000024'
    input_binding = 'text <- Topic.AgentQuery'
    output_binding = 'profileMarkdown -> Topic.ProfileMarkdown'
}
