#requires -Version 7.2
<#
.SYNOPSIS
Validates and optionally imports ONLY the approved NEW Catalog Curator draft.
.DESCRIPTION
Default mode performs local validation and read-only native preflight. -AuthorizeImport
permits one synchronous ImportSolution POST and one conditional pilot-access PATCH.
Completion requires -CompleteFromPacReceipt, -AuthorizePilotAccess, the exact
-ExpectedBotId and -AcknowledgedPublishedOn approved for this one imported bot.
It never imports or publishes. Only the exact acknowledged publication timestamp
is permitted, and readback must preserve it. Import/default modes still require
an unpublished bot. A timestamp acknowledgment is not publication permission or
evidence of distribution or of a publication actor.
Neither mode publishes, invokes a model, creates apps/tools, changes login context,
or retries a write. This is a draft skeleton, NOT a completed two-tool runtime.

ReceiptPath is a new, append-only JSONL journal; preserve it even after failure.
An unknown import outcome MUST be reconciled manually by ImportJobId; never replay.
The content fingerprint ignores ZIP compression/timestamps, not package contents.
Revised source requires a separately reviewed fingerprint, never a runtime override.

Public API contracts:
https://learn.microsoft.com/power-apps/developer/data-platform/webapi/reference/importsolution
https://learn.microsoft.com/power-apps/developer/data-platform/webapi/reference/bot
https://learn.microsoft.com/power-apps/developer/data-platform/webapi/compose-http-requests-handle-errors

Failure diagnostics retain only HTTP status, a bounded error code, fixed public
error-message fragments, and allowlisted technical markers from error.message.
Arbitrary message text, inner errors, trace annotations, headers and bodies are
never retained. This deliberately does not pretend to recover a discarded error.
Local package checks are not server validation. StageSolution is a server-side
staging operation, not a read-only/dry-run alternative, and is not called here.
#>
[CmdletBinding(DefaultParameterSetName = 'Import')]
param(
    [Parameter(Mandatory)][string]$PackagePath,
    [Parameter(Mandatory)][string]$ReceiptPath,
    [Parameter(Mandatory)][guid]$SubscriptionId,
    [Parameter(ParameterSetName = 'Import')][switch]$AuthorizeImport,
    [Parameter(Mandatory, ParameterSetName = 'Complete')][string]$CompleteFromPacReceipt,
    [Parameter(ParameterSetName = 'Complete')][switch]$AuthorizePilotAccess,
    [Parameter(Mandatory, ParameterSetName = 'Complete')][guid]$ExpectedBotId,
    [Parameter(Mandatory, ParameterSetName = 'Complete')][string]$AcknowledgedPublishedOn
)

$ErrorActionPreference = 'Stop'
$tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
$environment = 'e0e0e0e0-0000-4000-8000-000000000003'
$resource = 'https://example-org.crm.dynamics.com'
$organization = 'e0e0e0e0-0000-4000-8000-000000000004'
$pilot = 'e0e0e0e0-0000-4000-8000-000000000010'
$schema = 'cap_catalogcurator_20261208'
$solution = 'CapstoneCatalogCurator'
$journal = $null
$dv = $null
$pa = $null
$phase = 'local_validation'
$importJob = $null
$completionMode = $PSCmdlet.ParameterSetName -eq 'Complete'

function Assert-Curator([bool]$Condition, [string]$Message) {
    if (-not $Condition) {
        $failure = [InvalidOperationException]::new($Message)
        $failure.Data['CuratorSafetyReason'] = $Message
        throw $failure
    }
}

function Read-CuratorXml([string]$Text) {
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $reader = [Xml.XmlReader]::Create([IO.StringReader]::new($Text), $settings)
    try {
        $doc = [Xml.XmlDocument]::new()
        $doc.XmlResolver = $null
        $doc.Load($reader)
        return ,$doc
    } finally { $reader.Dispose() }
}

function Assert-CuratorConfiguration($Config) {
    Assert-Curator ($Config.'$kind' -ceq 'BotConfiguration' -and
        $Config.isAgentConnectable -ceq $false -and
        $Config.settings.GenerativeActionsEnabled -ceq $true -and
        $Config.gPTSettings.defaultSchemaName -ceq 'cap_catalogcurator_20261208.gpt.default' -and
        $Config.aISettings.useModelKnowledge -ceq $false -and
        $Config.aISettings.isFileAnalysisEnabled -ceq $false -and
        $Config.aISettings.isSemanticSearchEnabled -ceq $false -and
        $Config.aISettings.optInUseLatestModels -ceq $false -and
        $Config.recognizer.'$kind' -ceq 'GenerativeAIRecognizer') 'Draft configuration contract failed.'
}

function Get-CuratorInstructions([string]$Yaml) {
    $normalized = $Yaml.Replace("`r`n", "`n")
    $match = [regex]::Match($normalized, '(?ms)^instructions: \|-\n(?<body>.*?)^gptCapabilities:\n')
    Assert-Curator $match.Success 'Instructions block is missing or ambiguous.'
    return (($match.Groups['body'].Value -split "`n" |
        ForEach-Object { $_ -replace '^  ', '' }) -join "`n").TrimEnd()
}

function Assert-CuratorPackage([byte[]]$Bytes) {
    Assert-Curator ($Bytes.Length -gt 0 -and $Bytes.Length -le 1048576) 'Unexpected package size.'
    Add-Type -AssemblyName System.IO.Compression
    $stream = [IO.MemoryStream]::new($Bytes, $false)
    $zip = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Read)
    try {
        $entries = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
        $hashes = [Collections.Generic.List[string]]::new()
        Assert-Curator ($zip.Entries.Count -eq 33) 'Package entry count is not approved.'
        foreach ($entry in ($zip.Entries | Sort-Object FullName -CaseSensitive)) {
            $name = $entry.FullName
            Assert-Curator (-not $entries.ContainsKey($name) -and $entry.Length -le 1048576 -and
                $name -cmatch '^(customizations\.xml|solution\.xml|\[Content_Types\]\.xml|bots/cap_catalogcurator_20261208/(bot\.xml|configuration\.json)|botcomponents/cap_catalogcurator_20261208\.[A-Za-z.]+/(botcomponent\.xml|data))$'
            ) 'Unexpected, duplicate, or oversized package entry.'
            $inputStream = $entry.Open()
            $memory = [IO.MemoryStream]::new()
            try {
                $inputStream.CopyTo($memory)
                $content = $memory.ToArray()
                $hashes.Add($name + ':' + [Convert]::ToHexString(
                    [Security.Cryptography.SHA256]::HashData($content)))
                $entries.Add($name, [Text.Encoding]::UTF8.GetString($content))
            } finally { $inputStream.Dispose(); $memory.Dispose() }
        }
        foreach ($requiredRoot in @('solution.xml', 'customizations.xml', '[Content_Types].xml')) {
            Assert-Curator ($entries.ContainsKey($requiredRoot)
            ) 'A documented solution ZIP root file is missing.'
        }
        $fingerprint = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
            [Text.Encoding]::UTF8.GetBytes(($hashes -join "`n"))))
        Assert-Curator ($fingerprint -ceq '6790DD9E485C1ECA862287512C2F3E6563E337718160A3662ECD78819F915AE2'
        ) 'Package content fingerprint is not the approved NEW draft.'
        $manifest = Read-CuratorXml $entries['solution.xml']
        Assert-Curator ($manifest.ImportExportXml.SolutionManifest.UniqueName -ceq 'CapstoneCatalogCurator' -and
            $manifest.ImportExportXml.SolutionManifest.Managed -ceq '0' -and
            $manifest.ImportExportXml.SolutionManifest.Publisher.UniqueName -ceq 'cap' -and
            $manifest.ImportExportXml.SolutionManifest.Publisher.CustomizationPrefix -ceq 'cap'
        ) 'Solution or publisher contract failed.'
        $bot = Read-CuratorXml $entries['bots/cap_catalogcurator_20261208/bot.xml']
        Assert-Curator ($bot.bot.schemaname -ceq 'cap_catalogcurator_20261208' -and
            $bot.bot.authenticationmode -ceq '2' -and $bot.bot.authenticationtrigger -ceq '1' -and
            -not $bot.bot.HasAttribute('botid') -and -not $bot.bot.botid
        ) 'Package must identify only a NEW integrated/always-authenticated bot by schema.'
        $config = $entries['bots/cap_catalogcurator_20261208/configuration.json'] | ConvertFrom-Json
        Assert-CuratorConfiguration $config
        $componentSources = @{}
        foreach ($name in $entries.Keys | Where-Object { $_ -clike 'botcomponents/*/data' }) {
            $componentName = ($name -split '/')[1]
            $componentSources[$componentName] = $entries[$name]
        }
        return [pscustomobject]@{
            Fingerprint = $fingerprint
            Instructions = Get-CuratorInstructions $entries['botcomponents/cap_catalogcurator_20261208.gpt.default/data']
            GptData = $entries['botcomponents/cap_catalogcurator_20261208.gpt.default/data']
            Components = $componentSources
        }
    } finally { $zip.Dispose(); $stream.Dispose() }
}

function Write-CuratorReceipt([string]$Status, [hashtable]$Details = @{}) {
    $event = [ordered]@{ at = [DateTime]::UtcNow.ToString('o'); status = $Status; details = $Details }
    $journal.WriteLine(($event | ConvertTo-Json -Depth 8 -Compress))
    $journal.Flush()
    $journal.BaseStream.Flush($true)
}

function Get-CuratorFailureMetadata($Failure) {
    $httpStatus = $null
    $errorCode = $null
    $messagePresent = $false
    $messageSummary = $null
    $messageMarkers = @()
    try {
        $parsedStatus = [int]$Failure.Exception.Response.StatusCode
        if ($parsedStatus -ge 100 -and $parsedStatus -le 599) { $httpStatus = $parsedStatus }
    } catch {
        # A missing or malformed status is unknown, not a successful HTTP response.
    }
    if ($Failure.ErrorDetails.Message -and $Failure.ErrorDetails.Message.Length -le 65536) {
        try {
            $payload = $Failure.ErrorDetails.Message | ConvertFrom-Json -ErrorAction Stop
            if ($payload.error.code -is [string] -and
                $payload.error.code -cmatch '^[A-Za-z0-9][A-Za-z0-9_.-]{0,99}$') {
                $errorCode = $payload.error.code
            }
            if ($payload.error.message -is [string] -and $payload.error.message.Length -gt 0) {
                $messagePresent = $true
                # Positive allowlists avoid promising that arbitrary personal/auth text can be redacted safely.
                if ($payload.error.message.Length -le 8192) {
                    foreach ($fragment in @(
                        'An unexpected error occurred.',
                        'Object reference not set to an instance of an object.',
                        'The solution file is invalid.'
                    )) {
                        if ($payload.error.message.Contains($fragment)) {
                            $messageSummary = $fragment
                            break
                        }
                    }
                    foreach ($marker in @(
                        'ComponentParameters', 'CustomizationFile', 'ImportJobId', 'ImportSolution',
                        'OverwriteUnmanagedCustomizations', 'PublishWorkflows', 'HoldingSolution',
                        'SkipProductUpdateDependencies', 'RootComponents', 'botid', 'schemaname',
                        'solution.xml', 'customizations.xml', '[Content_Types].xml',
                        'Microsoft.OData.ODataException', 'StartArray', 'StartObject', 'PrimitiveValue',
                        'NullReferenceException', 'ArgumentNullException', 'InvalidCastException',
                        'SerializationException'
                    )) {
                        if ($payload.error.message -match ('(?<![A-Za-z0-9_])' +
                            [regex]::Escape($marker) + '(?![A-Za-z0-9_])')) {
                            $messageMarkers += $marker
                        }
                    }
                }
            }
        } catch {
            # Unstructured bodies have no safe diagnostic code to retain.
        }
    }
    return @{
        http_status = $httpStatus; error_code = $errorCode
        error_message_present = $messagePresent; error_message_summary = $messageSummary
        error_message_markers = @($messageMarkers); raw_error_message_retained = $false
    }
}

function Get-CuratorHeader([string]$Audience, $Context) {
    $token = Get-AzAccessToken -TenantId $tenant -ResourceUrl ($Audience + '/') `
        -DefaultProfile $Context -Verbose:$false -Debug:$false
    $plain = $null
    try {
        $plain = if ($token.Token -is [Security.SecureString]) {
            [Net.NetworkCredential]::new('', $token.Token).Password
        } else { [string]$token.Token }
        $parts = $plain.Split('.')
        Assert-Curator ($parts.Count -eq 3) 'Actual token is not a JWT.'
        $part = $parts[1].Replace('-', '+').Replace('_', '/')
        $part = $part.PadRight($part.Length + ((4 - $part.Length % 4) % 4), '=')
        $claims = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($part)) | ConvertFrom-Json
        Assert-Curator ($token.TenantId -eq $tenant -and $claims.tid -eq $tenant -and
            ([string]$claims.aud).TrimEnd('/') -ceq $Audience -and
            [long]$claims.exp -gt [DateTimeOffset]::UtcNow.AddMinutes(10).ToUnixTimeSeconds() -and
            (-not $claims.nbf -or [long]$claims.nbf -le [DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
        ) 'Actual token tenant, audience or validity is missing or mismatched.'
        return @{ Authorization = 'Bearer ' + $plain; Accept = 'application/json'
            'OData-Version' = '4.0'; 'OData-MaxVersion' = '4.0' }
    } finally { $plain = $null; $token = $null; $claims = $null }
}

function Read-Curator([string]$Relative) {
    Invoke-RestMethod -Method Get -Uri "$resource/api/data/v9.2/$Relative" -Headers $dv `
        -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 30 -Verbose:$false -Debug:$false
}

function Assert-CuratorFresh {
    foreach ($query in @(
        "bots?`$filter=schemaname eq '$schema'&`$select=botid&`$top=1",
        "solutions?`$filter=uniquename eq '$solution'&`$select=solutionid&`$top=1"
    )) {
        $result = Read-Curator $query
        Assert-Curator ($null -ne $result.value -and @($result.value).Count -eq 0 -and
            -not $result.'@odata.nextLink') 'NEW target schema/solution already exists or absence is unresolved; no import.'
    }
}

function Get-CuratorNewBot {
    $result = Read-Curator (
        "bots?`$filter=schemaname eq '$schema'&" +
        '$select=botid,schemaname,name,authenticationmode,authenticationtrigger,accesscontrolpolicy,' +
        'authorizedsecuritygroupids,configuration,publishedon,createdon&$top=2')
    Assert-Curator (@($result.value).Count -eq 1 -and -not $result.'@odata.nextLink'
    ) 'Import did not resolve exactly one NEW bot; reconcile, never replay.'
    $bot = $result.value[0]
    $id = [guid]::Empty
    Assert-Curator ([guid]::TryParse([string]$bot.botid, [ref]$id) -and $id -ne [guid]::Empty -and
        $bot.schemaname -ceq $schema) 'NEW bot identity is unresolved.'
    return $bot
}

function ConvertTo-CuratorInstant($Value) {
    if ($Value -is [DateTimeOffset]) { return $Value.ToUniversalTime() }
    if ($Value -is [DateTime] -and $Value.Kind -ne [DateTimeKind]::Unspecified) {
        # ConvertFrom-Json can materialize Z timestamps as UTC DateTime values.
        # String coercion would discard their Kind, offset and fractional precision.
        return [DateTimeOffset]::new($Value).ToUniversalTime()
    }
    $instant = [DateTimeOffset]::MinValue
    Assert-Curator ($Value -is [string] -and
        $Value -match '^\d{4}-\d{2}-\d{2}T.*(Z|[+-]\d{2}:\d{2})$' -and
        [DateTimeOffset]::TryParse($Value, [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None, [ref]$instant)
    ) 'Provenance timestamp is missing, invalid or lacks an explicit timezone.'
    return $instant.ToUniversalTime()
}

function Read-CuratorPacReceipt([string]$Path, [string]$PackageHash) {
    $receiptBytes = [IO.File]::ReadAllBytes([IO.Path]::GetFullPath($Path))
    Assert-Curator ($receiptBytes.Length -gt 0 -and $receiptBytes.Length -le 65536
    ) 'PAC receipt is empty or oversized.'
    $lines = @([Text.Encoding]::UTF8.GetString($receiptBytes) -split '\r?\n' | Where-Object { $_.Trim() })
    Assert-Curator ($lines.Count -eq 2) 'PAC receipt must contain exactly one request and one return.'
    $request = $lines[0] | ConvertFrom-Json
    $returned = $lines[1] | ConvertFrom-Json
    Assert-Curator ($request.status -ceq 'cli_import_requested' -and
        $request.tenant -eq $tenant -and $request.environment -eq $environment -and
        $request.package_sha256 -eq $PackageHash -and
        $request.prior_import_reconciled_absent -is [bool] -and $request.prior_import_reconciled_absent -eq $true -and
        $request.publish_flag -is [bool] -and $request.publish_flag -eq $false -and
        $request.activate_plugins_flag -is [bool] -and $request.activate_plugins_flag -eq $false -and
        $returned.status -ceq 'cli_returned' -and $returned.exit_code -is [valuetype] -and
        $returned.exit_code -isnot [bool] -and $returned.exit_code -eq 0
    ) 'PAC receipt target/hash, prior-absence proof, safe flags or successful return is invalid.'
    $requestedAt = ConvertTo-CuratorInstant $request.at
    $returnedAt = ConvertTo-CuratorInstant $returned.at
    Assert-Curator ($requestedAt -le $returnedAt -and $returnedAt -le [DateTimeOffset]::UtcNow.AddMinutes(2)
    ) 'PAC receipt request/return timestamps are missing, reversed or in the future.'
    return [pscustomobject]@{
        RequestedAt = $requestedAt; ReturnedAt = $returnedAt
        Hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($receiptBytes))
    }
}

function Assert-CuratorPublicationState($Bot) {
    if (-not $completionMode) {
        Assert-Curator (-not $Bot.publishedon) 'Import/default mode requires an unpublished bot; completion stopped.'
        return
    }
    Assert-Curator ($Bot.botid -eq [string]$ExpectedBotId
    ) 'PAC completion bot ID differs from the exact acknowledged identity; completion stopped.'
    $publishedAt = [DateTimeOffset]::MinValue
    $validTimestamp = $false
    if ($Bot.publishedon -is [DateTimeOffset]) {
        $publishedAt = $Bot.publishedon
        $validTimestamp = $true
    } elseif ($Bot.publishedon -is [DateTime] -and $Bot.publishedon.Kind -ne [DateTimeKind]::Unspecified) {
        $publishedAt = [DateTimeOffset]::new($Bot.publishedon)
        $validTimestamp = $true
    } elseif ([string]$Bot.publishedon -match '^\d{4}-\d{2}-\d{2}T.*(Z|[+-]\d{2}:\d{2})$') {
        $validTimestamp = [DateTimeOffset]::TryParse([string]$Bot.publishedon, [ref]$publishedAt)
    }
    Assert-Curator ($validTimestamp -and
        $publishedAt -eq [DateTimeOffset]::Parse('2026-12-08T15:26:27Z')
    ) 'Publication timestamp is missing or differs from the exact acknowledged state; completion stopped with no further writes.'
}

function Confirm-CuratorDraftSource($Bot, $Package) {
    Assert-Curator ($Bot.schemaname -ceq $schema -and $Bot.name -ceq 'Catalog Curator' -and
        $Bot.authenticationmode -eq 2 -and $Bot.authenticationtrigger -eq 1
    ) 'NEW draft identity or authentication source check failed; pilot PATCH withheld.'
    Assert-CuratorPublicationState $Bot
    Assert-CuratorConfiguration ($Bot.configuration | ConvertFrom-Json)
    $solutions = Read-Curator (
        "solutions?`$filter=uniquename eq '$solution'&`$select=solutionid,uniquename,ismanaged&`$top=2")
    Assert-Curator (@($solutions.value).Count -eq 1 -and -not $solutions.'@odata.nextLink' -and
        $solutions.value[0].ismanaged -ceq $false -and $solutions.value[0].uniquename -ceq $solution
    ) 'NEW unmanaged solution readback failed.'
    $solutionId = [guid]$solutions.value[0].solutionid
    Assert-Curator ($solutionId -ne [guid]::Empty) 'NEW solution ID is unresolved.'
    $components = Read-Curator (
        "botcomponents?`$filter=_parentbotid_value eq $($Bot.botid)&`$select=botcomponentid,schemaname,data&`$top=50")
    Assert-Curator (@($components.value).Count -eq 14 -and -not $components.'@odata.nextLink'
    ) 'NEW draft component count is not the approved skeleton.'
    $seen = @{}
    foreach ($component in $components.value) {
        Assert-Curator ($Package.Components.ContainsKey([string]$component.schemaname) -and
            -not $seen.ContainsKey([string]$component.schemaname) -and
            ([string]$component.data).Replace("`r`n", "`n").TrimEnd() -ceq
            $Package.Components[[string]$component.schemaname].Replace("`r`n", "`n").TrimEnd()
        ) 'NEW draft component source differs from the approved package; pilot PATCH withheld.'
        $seen[[string]$component.schemaname] = $true
    }
    return $solutionId
}

$ReceiptPath = [IO.Path]::GetFullPath($ReceiptPath)
Assert-Curator (-not (Test-Path -LiteralPath $ReceiptPath)) 'Receipt already exists; preserve it and reconcile, never replay.'
Assert-Curator (Test-Path -LiteralPath ([IO.Path]::GetDirectoryName($ReceiptPath)) -PathType Container
) 'Receipt directory must already exist.'
$handle = [IO.File]::Open($ReceiptPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::Read)
$journal = [IO.StreamWriter]::new($handle, [Text.UTF8Encoding]::new($false))
try {
    Assert-Curator ($SubscriptionId -ne [guid]::Empty) 'An explicitly approved subscription is required.'
    Assert-Curator (-not $completionMode -or $AuthorizePilotAccess
    ) 'PAC completion requires explicit -AuthorizePilotAccess; no import or PATCH is authorized otherwise.'
    if ($completionMode) {
        Assert-Curator ($ExpectedBotId -eq [guid]'e0e0e0e0-0000-4000-8000-000000000015' -and
            $AcknowledgedPublishedOn -ceq '2026-12-08T15:26:27Z'
        ) 'Completion requires the exact user-acknowledged bot ID and publication timestamp; no generic published-state override exists.'
    }
    $bytes = [IO.File]::ReadAllBytes([IO.Path]::GetFullPath($PackagePath))
    $package = Assert-CuratorPackage $bytes
    $root = Split-Path $PSScriptRoot -Parent
    $canonical = [IO.File]::ReadAllText((Join-Path $root 'drafts\curator-defender-instructions.txt'))
    $source = [IO.File]::ReadAllText((Join-Path $root 'new-curator\agent\agent.mcs.yml'))
    $settings = [IO.File]::ReadAllText((Join-Path $root 'new-curator\agent\settings.mcs.yml'))
    $settingsHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
        [Text.Encoding]::UTF8.GetBytes($settings.Replace("`r`n", "`n").TrimEnd())))
    Assert-Curator ($settingsHash -ceq 'AA9D3B5FB2FA45354D13C6001BAF8E1BBA4D68578CF8364300FCCDDD1C77F356'
    ) 'Local settings are not the approved NEW schema, GroupMembership and disabled-capabilities source.'
    Assert-Curator ($package.Instructions -ceq $canonical.Replace("`r`n", "`n").TrimEnd() -and
        $package.Instructions -ceq (Get-CuratorInstructions $source) -and
        ($source.Replace("`r`n", "`n") -creplace '\Amcs.metadata:\n  componentName: Catalog Curator\n', '').TrimEnd() -ceq
        $package.GptData.Replace("`r`n", "`n").TrimEnd()
    ) 'Canonical instructions, local source and approved package differ.'
    $packageHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
    if ($completionMode) {
        $pacReceipt = Read-CuratorPacReceipt $CompleteFromPacReceipt $packageHash
        Write-CuratorReceipt 'pac_receipt_verified_no_import_authorized' @{
            receipt_sha256 = $pacReceipt.Hash; requested_at = $pacReceipt.RequestedAt.ToString('o')
            returned_at = $pacReceipt.ReturnedAt.ToString('o')
            expected_bot_id = [string]$ExpectedBotId; acknowledged_published_on = $AcknowledgedPublishedOn
        }
    }
    Write-CuratorReceipt 'local_source_verified' @{
        tenant_id = $tenant; environment_id = $environment; organization_id = $organization
        subscription_id = [string]$SubscriptionId; schema = $schema; solution = $solution
        pilot_group_id = $pilot; package_fingerprint = $package.Fingerprint
        package_sha256 = $packageHash; completion_mode = $completionMode
        import_authorized = [bool]$AuthorizeImport; pilot_access_authorized = [bool]$AuthorizePilotAccess
        runtime_complete = $false
    }
    $phase = 'native_preflight'
    $context = Get-AzContext
    Assert-Curator ($context.Tenant.Id -eq $tenant -and $context.Subscription.TenantId -eq $tenant -and
        $context.Subscription.Id -eq [string]$SubscriptionId
    ) 'Actual Az context/subscription tenant or approved subscription is missing or mismatched.'
    $dv = Get-CuratorHeader $resource $context
    $pa = Get-CuratorHeader 'https://service.powerapps.com' $context
    $who = Read-Curator 'WhoAmI'
    Assert-Curator ($who.OrganizationId -eq $organization) 'Actual Dataverse organization mismatch.'
    $envRecord = Invoke-RestMethod -Method Get -Uri (
        "https://api.bap.microsoft.com/providers/Microsoft.BusinessAppPlatform/scopes/admin/environments/$environment" +
        '?api-version=2021-04-01') -Headers $pa -MaximumRedirection 0 -MaximumRetryCount 0 `
        -TimeoutSec 30 -Verbose:$false -Debug:$false
    Assert-Curator ($envRecord.name -eq $environment -and
        $envRecord.properties.tenantId -eq $tenant -and
        ([string]$envRecord.properties.linkedEnvironmentMetadata.instanceUrl).TrimEnd('/') -ceq $resource -and
        $envRecord.properties.displayName -ceq 'Capstone Agent Governance'
    ) 'Actual PowerApps environment tenant or binding is missing or mismatched.'
    if (-not $completionMode) { Assert-CuratorFresh }
    Write-CuratorReceipt 'preflight_passed_no_writes'
    if (-not $completionMode -and -not $AuthorizeImport) {
        [pscustomobject]@{ Status = 'preflight_passed_no_writes'; Receipt = $ReceiptPath; RuntimeComplete = $false }
        return
    }

    # Completion never enters the absence/import branch.
    if (-not $completionMode) {
    # Refresh the actual context/tokens and check absence immediately before the only import.
    $current = Get-AzContext
    Assert-Curator ($current.Tenant.Id -eq $tenant -and $current.Subscription.TenantId -eq $tenant -and
        $current.Subscription.Id -eq [string]$SubscriptionId -and
        $current.Account.Id -ceq $context.Account.Id) 'Az context changed during preflight.'
    $dv = Get-CuratorHeader $resource $current
    Assert-CuratorFresh
    $importJob = [guid]::NewGuid().ToString()
    $body = @{
        OverwriteUnmanagedCustomizations = $false; PublishWorkflows = $false
        CustomizationFile = [Convert]::ToBase64String($bytes); ImportJobId = $importJob
        ComponentParameters = @(); HoldingSolution = $false
        SkipProductUpdateDependencies = $false
    }
    $phase = 'import_outcome_unknown'
    Write-CuratorReceipt $phase @{ import_job_id = $importJob; publish_workflows = $false }
    $null = Invoke-RestMethod -Method Post -Uri "$resource/api/data/v9.2/ImportSolution" `
        -Headers $dv -ContentType 'application/json' -Body ($body | ConvertTo-Json -Depth 5 -Compress) `
        -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 180 -Verbose:$false -Debug:$false `
        -StatusCodeVariable importHttpStatus
    Assert-Curator ($importHttpStatus -in @(200, 204)
    ) 'Import is pending or its synchronous completion is unresolved; reconcile by recorded ImportJobId, never replay.'
    $phase = 'import_acknowledged_access_unverified'
    Write-CuratorReceipt $phase @{ import_job_id = $importJob }
    }
    $phase = 'draft_source_verification'
    $bot = Get-CuratorNewBot
    $botId = [guid]$bot.botid
    if ($completionMode) {
        $createdAt = ConvertTo-CuratorInstant $bot.createdon
        Assert-Curator ($createdAt -ge $pacReceipt.RequestedAt.AddMinutes(-2) -and
            $createdAt -le $pacReceipt.ReturnedAt.AddMinutes(2)
        ) 'Bot creation time is missing or outside this PAC import request/return window; pilot PATCH withheld.'
    }
    $solutionId = Confirm-CuratorDraftSource $bot $package
    Assert-Curator ([string]$bot.'@odata.etag' -cmatch '^W/"[0-9]+"$'
    ) 'NEW bot concurrency token is missing; pilot PATCH withheld.'
    Write-CuratorReceipt 'new_bot_source_verified' @{
        bot_id = [string]$botId; solution_id = [string]$solutionId; etag = [string]$bot.'@odata.etag'
        created_on = [string]$bot.createdon; published_on = [string]$bot.publishedon; component_count = 14
        publication_timestamp_acknowledged = $completionMode
    }
    $current = Get-AzContext
    Assert-Curator ($current.Tenant.Id -eq $tenant -and $current.Subscription.TenantId -eq $tenant -and
        $current.Subscription.Id -eq [string]$SubscriptionId -and
        $current.Account.Id -ceq $context.Account.Id) 'Az context changed before pilot PATCH.'
    $dv = Get-CuratorHeader $resource $current
    $patchHeaders = $dv.Clone()
    $patchHeaders['If-Match'] = $bot.'@odata.etag'
    $phase = 'pilot_patch_outcome_unknown'
    Write-CuratorReceipt $phase @{ bot_id = [string]$botId }
    $null = Invoke-RestMethod -Method Patch -Uri "$resource/api/data/v9.2/bots($botId)" `
        -Headers $patchHeaders -ContentType 'application/json' -Body (@{
            authenticationmode = 2; authenticationtrigger = 1
            accesscontrolpolicy = 2; authorizedsecuritygroupids = $pilot
        } | ConvertTo-Json -Compress) -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 30 `
        -Verbose:$false -Debug:$false
    $phase = 'draft_readback'
    $readback = Get-CuratorNewBot
    Assert-Curator ($readback.botid -eq [string]$botId -and $readback.name -ceq 'Catalog Curator' -and
        $readback.authenticationmode -eq 2 -and $readback.authenticationtrigger -eq 1 -and
        $readback.accesscontrolpolicy -eq 2 -and $readback.authorizedsecuritygroupids -eq $pilot
    ) 'NEW draft identity, pilot-only access or authentication readback failed.'
    Assert-Curator ((Confirm-CuratorDraftSource $readback $package) -eq $solutionId
    ) 'NEW solution identity changed during pilot access completion.'
    $finalStatus = if ($completionMode) { 'draft_pilot_access_verified_runtime_incomplete' } else {
        'draft_import_verified_runtime_incomplete'
    }
    Write-CuratorReceipt $finalStatus @{
        import_job_id = $importJob; bot_id = [string]$botId; solution_id = [string]$solutionId
        authentication_mode = 2; authentication_trigger = 1; access_control_policy = 2
        authorized_security_group_ids = $pilot; component_count = 14
        published_on = [string]$readback.publishedon; publication_timestamp_acknowledged = $completionMode
        tools_bound = $false; model_turns = 0
    }
    [pscustomobject]@{ Status = $finalStatus; BotId = $botId
        SolutionId = $solutionId; ImportJobId = $importJob; Receipt = $ReceiptPath; RuntimeComplete = $false }
} catch {
    $failureMetadata = Get-CuratorFailureMetadata $_
    if ($null -eq $failureMetadata.http_status -and $phase -eq 'import_outcome_unknown' -and
        $importHttpStatus -ge 100 -and $importHttpStatus -le 599) {
        $failureMetadata.http_status = [int]$importHttpStatus
    }
    $safeReason = 'Native request, package parsing or local IO failed; no raw response retained.'
    if ($_.Exception.Data['CuratorSafetyReason']) {
        $safeReason = [string]$_.Exception.Data['CuratorSafetyReason']
    }
    if ($journal) {
        Write-CuratorReceipt 'stopped_reconcile_before_retry' @{
            phase = $phase; reason = $safeReason
            http_status = $failureMetadata.http_status; error_code = $failureMetadata.error_code
            error_message_present = $failureMetadata.error_message_present
            error_message_summary = $failureMetadata.error_message_summary
            error_message_markers = $failureMetadata.error_message_markers
            raw_error_message_retained = $false
        }
    }
    # Never echo HTTP error bodies, token claims, headers, or personal response payloads.
    throw "Curator draft stopped in phase '$phase': $safeReason Preserve receipt '$ReceiptPath'; reconcile before any retry. No automatic replay."
} finally {
    if ($journal) { $journal.Dispose() }
    $dv = $null; $pa = $null; $body = $null; $patchHeaders = $null; $context = $null; $current = $null
}
