#requires -Version 7.2
<#
.SYNOPSIS
Local-only fixtures for Import-CuratorDraft.ps1. No Azure modules or credentials required.
.EXAMPLE
.\power-platform\catalog-curator\scripts\Test-CuratorDraftImport.ps1 -PackagePath 'C:\approved\CapstoneCatalogCurator.zip'
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$PackagePath)
$ErrorActionPreference = 'Stop'
$file = Join-Path $PSScriptRoot 'Import-CuratorDraft.ps1'
$PackagePath = [IO.Path]::GetFullPath($PackagePath)
$tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
$subscription = '11111111-2222-4333-8444-555555555555'
$resource = 'https://example-org.crm.dynamics.com'
$schema = 'cap_catalogcurator_20261208'
$botId = 'e0e0e0e0-0000-4000-8000-000000000015'
$pilot = 'e0e0e0e0-0000-4000-8000-000000000010'
$errors = $null; $tokens = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($file, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'Import script parse failure.' }
$definitions = $ast.FindAll({
    param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst]
}, $true)
foreach ($definition in $definitions) { Invoke-Expression $definition.Extent.Text }
$approved = Assert-CuratorPackage ([IO.File]::ReadAllBytes($PackagePath))
$fixtures = Join-Path (Get-Location) ('.curator-import-fixtures-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $fixtures
$fixtureState = @{ checks = 0 }

function Require([bool]$Condition, [string]$Message) {
    if (-not $Condition) { $fixtureState.lastFixtureFailure = $Message; throw "Fixture failed: $Message" }
    $fixtureState.checks++
}

function Get-AzContext {
    $actualTenant = if ($fixtureState.scenario -eq 'wrong-context') { [guid]::Empty.ToString() } else { $tenant }
    [pscustomobject]@{
        Tenant = [pscustomobject]@{ Id = $actualTenant }
        Subscription = [pscustomobject]@{ Id = $subscription; TenantId = $actualTenant }
        Account = [pscustomobject]@{ Id = 'local-fixture-not-a-real-account' }
    }
}

function Get-AzAccessToken {
    param($TenantId, $ResourceUrl, $DefaultProfile, $Verbose, $Debug)
    Require ($TenantId -eq $tenant -and $DefaultProfile.Tenant.Id -eq $tenant) 'Token context was not explicitly scoped.'
    $tid = if ($fixtureState.scenario -eq 'wrong-token') { [guid]::Empty.ToString() } else { $tenant }
    $aud = $ResourceUrl.TrimEnd('/')
    if ($fixtureState.scenario -eq 'wrong-audience' -and $aud -eq 'https://service.powerapps.com') { $aud = $resource }
    $expires = if ($fixtureState.scenario -eq 'expired-token') { -1 } else { 60 }
    $claims = @{ tid = $tid; aud = $aud
        exp = [DateTimeOffset]::UtcNow.AddMinutes($expires).ToUnixTimeSeconds() } | ConvertTo-Json -Compress
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($claims)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    [pscustomobject]@{ TenantId = $tenant; Token = "fixture.$encoded.not-a-signature" }
}

function Invoke-RestMethod {
    param($Method, $Uri, $Headers, $ContentType, $Body, $MaximumRedirection,
        $MaximumRetryCount, $TimeoutSec, $Verbose, $Debug, $StatusCodeVariable)
    $fixtureState.requests++
    Require ($MaximumRedirection -eq 0 -and $MaximumRetryCount -eq 0 -and $TimeoutSec -le 180
    ) 'HTTP call may redirect, retry, or exceed its timeout budget.'
    $base = "$resource/api/data/v9.2/"
    if ($Method -eq 'Get') {
        switch -Wildcard ($Uri) {
            ($base + 'WhoAmI') {
                return @{ OrganizationId = 'e0e0e0e0-0000-4000-8000-000000000004' }
            }
            'https://api.bap.microsoft.com/providers/Microsoft.BusinessAppPlatform/scopes/admin/environments/*' {
                Require ($Uri -ceq (
                    'https://api.bap.microsoft.com/providers/Microsoft.BusinessAppPlatform/scopes/admin/environments/' +
                    'e0e0e0e0-0000-4000-8000-000000000003?api-version=2021-04-01'
                )) 'PowerApps preflight did not use the verified admin endpoint/version.'
                return @{ name = 'e0e0e0e0-0000-4000-8000-000000000003'; properties = @{
                    displayName = 'Capstone Agent Governance'
                    tenantId = $(switch ($fixtureState.scenario) {
                        'missing-environment-tenant' { $null }
                        'wrong-environment-tenant' { [guid]::Empty.ToString() }
                        default { $tenant }
                    })
                    linkedEnvironmentMetadata = @{ instanceUrl = $(if ($fixtureState.scenario -eq 'wrong-binding') {
                        'https://wrong.crm.dynamics.com'
                    } else { $resource }) }
                } }
            }
            ($base + "bots?*") {
                Require ($Uri.Contains("schemaname eq '$schema'")) 'Bot lookup targets something other than the NEW schema.'
                Require (-not $fixtureState.completion -or -not $Uri.Contains('$select=botid&$top=1')
                ) 'PAC completion performed an absence/import preflight.'
                if (-not $fixtureState.imported) {
                    if ($fixtureState.scenario -eq 'duplicate-bot') { return @{ value = @(@{ botid = $botId }) } }
                    return @{ value = @() }
                }
                return @{ value = @(@{
                    botid = $(if ($fixtureState.scenario -eq 'completion-wrong-native-id') {
                        'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'
                    } else { $botId }); schemaname = $schema; name = 'Catalog Curator'
                    authenticationmode = 2; authenticationtrigger = 1
                    accesscontrolpolicy = $(if ($fixtureState.patched) { 2 } else { 0 })
                    authorizedsecuritygroupids = $(if ($fixtureState.patched) { $pilot } else { '' })
                    configuration = $fixtureState.config; '@odata.etag' = 'W/"7"'
                    createdon = $(if ($fixtureState.scenario -eq 'completion-older-bot') {
                        $fixtureState.pacRequested.AddHours(-1).UtcDateTime
                    } elseif ($fixtureState.completion) {
                        $fixtureState.pacRequested.AddSeconds(10).UtcDateTime
                    } else { [DateTimeOffset]::UtcNow.ToString('o') })
                    publishedon = $(if ($fixtureState.scenario -eq 'completion-missing-publication') { $null }
                    elseif ($fixtureState.scenario -eq 'completion-changed-publication' -or
                        ($fixtureState.scenario -eq 'completion-publication-changed-after-patch' -and $fixtureState.patched)) {
                        '2026-12-08T15:26:28Z'
                    } elseif ($fixtureState.completion -or $fixtureState.scenario -eq 'published') {
                        '2026-12-08T15:26:27Z'
                    } else { $null })
                }) }
            }
            ($base + "solutions?*") {
                Require ($Uri.Contains("uniquename eq 'CapstoneCatalogCurator'")) 'Solution lookup is not exact.'
                if (-not $fixtureState.imported) {
                    if ($fixtureState.scenario -eq 'duplicate-solution') { return @{ value = @(@{ solutionid = $botId }) } }
                    return @{ value = @() }
                }
                return @{ value = @(@{ solutionid = $botId; ismanaged = $false; uniquename = 'CapstoneCatalogCurator' }) }
            }
            ($base + "botcomponents?*") {
                Require ($Uri.Contains("_parentbotid_value eq $botId")) 'Component lookup targets an unverified bot.'
                $rows = @(foreach ($componentName in $approved.Components.Keys) {
                    @{ schemaname = $componentName
                        data = $(if ($fixtureState.scenario -eq 'completion-changed-source' -and
                            $componentName -eq "$schema.gpt.default") { 'kind: ChangedSource' } else {
                            $approved.Components[$componentName]
                        }) }
                })
                return @{ value = $rows }
            }
        }
    } elseif ($Method -eq 'Post' -and $Uri -ceq ($base + 'ImportSolution')) {
        $fixtureState.posts++
        Require (-not $fixtureState.completion) 'PAC completion attempted to import again.'
        $payload = $Body | ConvertFrom-Json
        Require ($payload.PublishWorkflows -ceq $false -and
            $payload.OverwriteUnmanagedCustomizations -ceq $false -and
            $payload.HoldingSolution -ceq $false -and
            $payload.SkipProductUpdateDependencies -ceq $false -and
            @($payload.ComponentParameters).Count -eq 0
        ) 'Import body can publish, overwrite, upgrade or override dependencies.'
        Require ($payload.ComponentParameters -is [array] -and
            @($payload.PSObject.Properties).Count -eq 7 -and
            $payload.PublishWorkflows -is [bool] -and
            $payload.OverwriteUnmanagedCustomizations -is [bool] -and
            $payload.HoldingSolution -is [bool] -and
            $payload.SkipProductUpdateDependencies -is [bool]
        ) 'Import JSON collection/boolean types or parameter names differ from the documented body.'
        $jobId = [guid]::Empty
        Require ([guid]::TryParse($payload.ImportJobId, [ref]$jobId) -and $jobId -ne [guid]::Empty
        ) 'ImportJobId is not a nonempty GUID.'
        Require ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
            [Convert]::FromBase64String($payload.CustomizationFile))) -ceq
            [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($PackagePath)))
        ) 'CustomizationFile is not the exact original ZIP encoded as base64.'
        $events = @(Get-Content -LiteralPath $fixtureState.receipt | ForEach-Object { $_ | ConvertFrom-Json })
        Require ($events[-1].status -eq 'import_outcome_unknown' -and
            $events[-1].details.import_job_id -eq $payload.ImportJobId
        ) 'Import job ID and unknown-outcome marker were not persisted BEFORE POST.'
        if ($fixtureState.scenario -in @('failed-import', 'unsafe-error-code')) {
            $failure = [InvalidOperationException]::new('Fixture untrusted personal response content.')
            $failure | Add-Member -NotePropertyName Response -NotePropertyValue (
                [pscustomobject]@{ StatusCode = [Net.HttpStatusCode]::Forbidden })
            $record = [Management.Automation.ErrorRecord]::new(
                $failure, 'Fixture.HttpFailure', [Management.Automation.ErrorCategory]::InvalidOperation, $null)
            $code = if ($fixtureState.scenario -eq 'unsafe-error-code') {
                'Bearer personal response content!'
            } else { '0x80040220' }
            $record.ErrorDetails = [Management.Automation.ErrorDetails]::new(
                (@{ error = @{ code = $code; message = 'Fixture untrusted personal response content.' } } |
                    ConvertTo-Json -Compress))
            throw $record
        }
        if ($fixtureState.scenario -eq 'unknown-import') {
            throw 'Fixture write failure with deliberately untrusted personal response content.'
        }
        Set-Variable -Scope 1 -Name $StatusCodeVariable -Value $(if ($fixtureState.scenario -eq 'pending-import') { 202 } else { 204 })
        $fixtureState.imported = $true
        return
    } elseif ($Method -eq 'Patch' -and $Uri -ceq ($base + "bots($botId)")) {
        $fixtureState.patches++
        $payload = $Body | ConvertFrom-Json
        Require ($Headers['If-Match'] -ceq 'W/"7"' -and $payload.accesscontrolpolicy -eq 2 -and
            $payload.authorizedsecuritygroupids -eq $pilot -and $payload.authenticationmode -eq 2 -and
            $payload.authenticationtrigger -eq 1 -and @($payload.PSObject.Properties).Count -eq 4
        ) 'Pilot-only conditional PATCH contract failed or attempted to change publication state.'
        $fixtureState.patched = $true
        return
    }
    throw 'Fixture rejected an unexpected endpoint, verb, publication or model call.'
}

try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($PackagePath)
    try {
        $reader = [IO.StreamReader]::new($zip.GetEntry("bots/$schema/configuration.json").Open())
        try { $fixtureState.config = $reader.ReadToEnd() } finally { $reader.Dispose() }
    } finally { $zip.Dispose() }
    foreach ($case in @('preflight', 'authorized', 'wrong-context', 'wrong-token', 'wrong-audience',
        'expired-token', 'wrong-binding', 'missing-environment-tenant', 'wrong-environment-tenant',
        'duplicate-bot', 'duplicate-solution', 'failed-import', 'unsafe-error-code',
        'unknown-import', 'pending-import', 'published')) {
        $fixtureState.scenario = $case
        $fixtureState.completion = $false
        $fixtureState.lastFixtureFailure = ''
        $fixtureState.posts = 0; $fixtureState.patches = 0; $fixtureState.requests = 0
        $fixtureState.imported = $false; $fixtureState.patched = $false
        $fixtureState.receipt = Join-Path $fixtures "$case.jsonl"
        $rejected = $false
        $message = ''
        try {
            $output = & $file -PackagePath $PackagePath -ReceiptPath $fixtureState.receipt `
                -SubscriptionId $subscription -AuthorizeImport:($case -ne 'preflight')
        } catch { $rejected = $true; $message = $_.Exception.Message }
        $events = @(Get-Content -LiteralPath $fixtureState.receipt | ForEach-Object { $_ | ConvertFrom-Json })
        if ($case -eq 'preflight') {
            Require (-not $rejected -and $fixtureState.posts -eq 0 -and $fixtureState.patches -eq 0 -and
                $output.Status -eq 'preflight_passed_no_writes') 'Default preflight wrote or failed.'
        } elseif ($case -eq 'authorized') {
            Require (-not $rejected -and $fixtureState.posts -eq 1 -and $fixtureState.patches -eq 1 -and
                $events[-1].status -eq 'draft_import_verified_runtime_incomplete' -and
                $output.RuntimeComplete -ceq $false) "Authorized draft failed local completion contract: $message $($fixtureState.lastFixtureFailure)"
        } else {
            Require $rejected "Unsafe case $case was accepted."
            Require ($events[-1].status -eq 'stopped_reconcile_before_retry') "Failure $case was not journaled."
            if ($case -in @('failed-import', 'unsafe-error-code', 'unknown-import', 'pending-import')) {
                Require ($fixtureState.posts -eq 1 -and $fixtureState.patches -eq 0 -and
                    $events[-1].details.phase -eq 'import_outcome_unknown') 'Unsuccessful import was retried or treated as complete.'
                Require (-not $message.Contains('personal response')) 'Raw failure body escaped.'
                $failureDetails = $events[-1].details
                if ($case -in @('failed-import', 'unsafe-error-code')) {
                    Require ($failureDetails.http_status -eq 403) 'HTTP failure status was not retained.'
                    $expectedCode = if ($case -eq 'failed-import') { '0x80040220' } else { $null }
                    Require ($failureDetails.error_code -ceq $expectedCode) 'Error code sanitization contract failed.'
                } elseif ($case -eq 'pending-import') {
                    Require ($failureDetails.http_status -eq 202 -and $null -eq $failureDetails.error_code
                    ) 'Pending HTTP status diagnostics failed.'
                } else {
                    Require ($null -eq $failureDetails.http_status -and $null -eq $failureDetails.error_code
                    ) 'Unknown transport failure invented HTTP diagnostics.'
                }
                Require (-not ([IO.File]::ReadAllText($fixtureState.receipt)).Contains('personal response')
                ) 'Receipt retained an untrusted failure body.'
            } elseif ($case -ne 'published') {
                Require ($fixtureState.posts -eq 0 -and $fixtureState.patches -eq 0) "Preflight rejection $case wrote."
            }
            if ($case -eq 'published') {
                Require ($fixtureState.patches -eq 0 -and $events[-1].details.reason -match 'unpublished'
                ) 'A published bot reached PATCH or stopped for an unrelated reason.'
            }
        }
        Write-Output "PASS $case"
    }
    foreach ($case in @('completion-valid', 'completion-no-authorization', 'completion-missing-receipt',
        'completion-wrong-tenant', 'completion-wrong-hash', 'completion-failed-return',
        'completion-missing-return', 'completion-older-bot', 'completion-changed-source',
        'completion-wrong-expected-id', 'completion-wrong-acknowledgment', 'completion-wrong-native-id',
        'completion-missing-publication', 'completion-changed-publication',
        'completion-publication-changed-after-patch', 'completion-future-receipt',
        'completion-reversed-receipt', 'completion-missing-timestamp')) {
        $fixtureState.scenario = $case
        $fixtureState.completion = $true
        $fixtureState.posts = 0; $fixtureState.patches = 0; $fixtureState.requests = 0
        $fixtureState.imported = $true; $fixtureState.patched = $false
        $fixtureState.lastFixtureFailure = ''
        $fixtureState.pacRequested = [DateTimeOffset]::UtcNow.AddMinutes(-1)
        $fixtureState.receipt = Join-Path $fixtures "$case.jsonl"
        $pacPath = Join-Path $fixtures "$case-pac.jsonl"
        $request = @{
            status = 'cli_import_requested'; at = $fixtureState.pacRequested.UtcDateTime.ToString('o')
            tenant = $(if ($case -eq 'completion-wrong-tenant') { [guid]::Empty.ToString() } else { $tenant })
            environment = 'e0e0e0e0-0000-4000-8000-000000000003'
            package_sha256 = $(if ($case -eq 'completion-wrong-hash') { '0' * 64 } else {
                [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($PackagePath)))
            })
            publish_flag = $false; activate_plugins_flag = $false; prior_import_reconciled_absent = $true
        }
        $returned = @{ status = 'cli_returned'; at = $fixtureState.pacRequested.AddSeconds(30).UtcDateTime.ToString('o')
            exit_code = $(if ($case -eq 'completion-failed-return') { 1 } else { 0 }) }
        if ($case -eq 'completion-future-receipt') {
            $returned.at = [DateTimeOffset]::UtcNow.AddMinutes(5).UtcDateTime.ToString('o')
        } elseif ($case -eq 'completion-reversed-receipt') {
            $returned.at = $fixtureState.pacRequested.AddSeconds(-1).UtcDateTime.ToString('o')
        } elseif ($case -eq 'completion-missing-timestamp') {
            $request.Remove('at')
        }
        if ($case -ne 'completion-missing-receipt') {
            $lines = @($request | ConvertTo-Json -Compress)
            if ($case -ne 'completion-missing-return') { $lines += $returned | ConvertTo-Json -Compress }
            [IO.File]::WriteAllLines($pacPath, $lines)
        }
        $rejected = $false; $message = ''
        $identity = if ($case -eq 'completion-wrong-expected-id') { [guid]::Empty.ToString() } else { $botId }
        $acknowledgment = if ($case -eq 'completion-wrong-acknowledgment') {
            '2026-12-08T15:26:28Z'
        } else { '2026-12-08T15:26:27Z' }
        try {
            $output = & $file -PackagePath $PackagePath -ReceiptPath $fixtureState.receipt `
                -SubscriptionId $subscription -CompleteFromPacReceipt $pacPath `
                -AuthorizePilotAccess:($case -ne 'completion-no-authorization') `
                -ExpectedBotId $identity -AcknowledgedPublishedOn $acknowledgment
        } catch { $rejected = $true; $message = $_.Exception.Message }
        $events = @(Get-Content -LiteralPath $fixtureState.receipt | ForEach-Object { $_ | ConvertFrom-Json })
        Require ($fixtureState.posts -eq 0) "Completion case $case attempted re-import."
        if ($case -eq 'completion-valid') {
            Require (-not $rejected -and $fixtureState.patches -eq 1 -and
                $output.Status -eq 'draft_pilot_access_verified_runtime_incomplete' -and
                $events[-1].details.authorized_security_group_ids -eq $pilot -and
                [DateTimeOffset]$events[-1].details.published_on -eq [DateTimeOffset]::Parse('2026-12-08T15:26:27Z') -and
                $events[-1].details.publication_timestamp_acknowledged -eq $true
            ) "Valid PAC completion failed: $message $($fixtureState.lastFixtureFailure)"
            $proof = @($events | Where-Object status -eq 'new_bot_source_verified')
            Require ($proof.Count -eq 1 -and $proof[0].details.etag -ceq 'W/"7"' -and
                $proof[0].details.bot_id -eq $botId -and $proof[0].details.solution_id
            ) 'PAC completion did not persist verified IDs and ETag before its PATCH.'
            $provenance = @($events | Where-Object status -eq 'pac_receipt_verified_no_import_authorized')
            Require ((ConvertTo-CuratorInstant $provenance[0].details.requested_at).UtcTicks -eq
                $fixtureState.pacRequested.UtcTicks
            ) 'UTC JSON receipt timestamps lost their offset or fractional precision.'
        } elseif ($case -eq 'completion-publication-changed-after-patch') {
            Require ($rejected -and $fixtureState.patches -eq 1 -and
                $events[-1].status -eq 'stopped_reconcile_before_retry' -and
                $events[-1].details.reason -match 'Publication timestamp'
            ) 'A changed publication timestamp after PATCH was accepted or triggered another write.'
        } else {
            Require ($rejected -and $fixtureState.patches -eq 0 -and
                $events[-1].status -eq 'stopped_reconcile_before_retry'
            ) "Unsafe completion case $case permitted a PATCH."
            if ($case -in @('completion-missing-publication', 'completion-changed-publication')) {
                Require ($events[-1].details.reason -match 'Publication timestamp'
                ) 'An unacknowledged publication state did not stop at its specific safety guard.'
            }
            if ($case -eq 'completion-wrong-native-id') {
                Require ($events[-1].details.reason -match 'bot ID differs'
                ) 'A different valid bot ID did not stop at the exact-identity guard.'
            }
            if ($case -in @('completion-no-authorization', 'completion-missing-receipt',
                'completion-wrong-tenant', 'completion-wrong-hash', 'completion-failed-return',
                'completion-missing-return', 'completion-wrong-expected-id', 'completion-wrong-acknowledgment',
                'completion-future-receipt', 'completion-reversed-receipt', 'completion-missing-timestamp')) {
                Require ($fixtureState.requests -eq 0) "Invalid PAC receipt/authorization $case reached a native connection."
            }
        }
        Write-Output "PASS $case"
    }
    $fixtureState.completion = $false
    $utcText = '2026-12-08T15:25:17.9450968Z'
    $utcJson = ('{"at":"' + $utcText + '"}') | ConvertFrom-Json
    Require ((ConvertTo-CuratorInstant $utcJson.at).UtcTicks -eq
        [DateTimeOffset]::Parse($utcText).UtcTicks
    ) 'Production-shaped Z timestamp materialized by ConvertFrom-Json changed instant or precision.'
    foreach ($value in @(
        $utcText, [DateTimeOffset]::Parse($utcText),
        [DateTimeOffset]::Parse($utcText).UtcDateTime.ToLocalTime()
    )) {
        Require ((ConvertTo-CuratorInstant $value).UtcTicks -eq [DateTimeOffset]::Parse($utcText).UtcTicks
        ) 'String, DateTimeOffset or local DateTime timestamp conversion changed the provenance instant.'
    }
    foreach ($value in @($null, '2026-12-08T15:25:17', [DateTime]::SpecifyKind(
        [DateTime]::Parse('2026-12-08T15:25:17'), [DateTimeKind]::Unspecified))) {
        $rejected = $false
        try { $null = ConvertTo-CuratorInstant $value } catch { $rejected = $true }
        Require $rejected 'Missing or timezone-ambiguous provenance timestamp was accepted.'
    }
    Write-Output 'PASS timezone-preserving-utc-json-provenance'
    $badPath = Join-Path $fixtures 'wrong-package.zip'
    [IO.File]::WriteAllBytes($badPath, [IO.File]::ReadAllBytes($PackagePath))
    $zip = [IO.Compression.ZipFile]::Open($badPath, [IO.Compression.ZipArchiveMode]::Update)
    try {
        $entry = $zip.GetEntry("bots/$schema/configuration.json")
        $entry.Delete()
        $writer = [IO.StreamWriter]::new($zip.CreateEntry("bots/$schema/configuration.json").Open())
        try { $writer.Write($fixtureState.config.Replace('"isAgentConnectable": false', '"isAgentConnectable": true')) }
        finally { $writer.Dispose() }
    } finally { $zip.Dispose() }
    $fixtureState.requests = 0
    $rejected = $false
    try {
        & $file -PackagePath $badPath -ReceiptPath (Join-Path $fixtures 'bad-package.jsonl') `
            -SubscriptionId $subscription -AuthorizeImport | Out-Null
    } catch { $rejected = $true }
    Require ($rejected -and $fixtureState.requests -eq 0) 'Wrong package reached a native connection.'
    Write-Output 'PASS wrong-package'
    $fixtureState.requests = 0
    $rejected = $false
    $before = [IO.File]::ReadAllText($fixtureState.receipt)
    try {
        & $file -PackagePath $PackagePath -ReceiptPath $fixtureState.receipt `
            -SubscriptionId $subscription -AuthorizeImport | Out-Null
    } catch { $rejected = $true }
    Require ($rejected -and $fixtureState.requests -eq 0 -and
        [IO.File]::ReadAllText($fixtureState.receipt) -ceq $before) 'Existing receipt was overwritten or replayed.'
    Write-Output 'PASS immutable-receipt'
    foreach ($diagnostic in @(
        @{ text = 'An unexpected error occurred.'; summary = 'An unexpected error occurred.'; markers = @() },
        @{ text = 'Object reference not set to an instance of an object. user=fixture-person@example.invalid'
            summary = 'Object reference not set to an instance of an object.'; markers = @() },
        @{ text = 'Microsoft.OData.ODataException: ComponentParameters StartArray fixture-person@example.invalid Authorization: Bearer fixture-secret'
            summary = $null; markers = @('ComponentParameters', 'Microsoft.OData.ODataException', 'StartArray') },
        @{ text = 'The solution file is invalid. Expected solution.xml, customizations.xml, [Content_Types].xml'
            summary = 'The solution file is invalid.'; markers = @('solution.xml', 'customizations.xml', '[Content_Types].xml') },
        @{ text = 'Authorization: Bearer fixture-secret; Cookie: fixture-cookie; payload={"name":"fixture-person@example.invalid"}'
            summary = $null; markers = @() }
    )) {
        $record = [Management.Automation.ErrorRecord]::new(
            [InvalidOperationException]::new('Fixture'), 'Fixture.Message',
            [Management.Automation.ErrorCategory]::InvalidOperation, $null)
        $record.ErrorDetails = [Management.Automation.ErrorDetails]::new(
            (@{ error = @{ code = '0x80040216'; message = $diagnostic.text
                '@Microsoft.PowerApps.CDS.TraceText' = 'Bearer fixture-secret fixture-person@example.invalid' } } |
                ConvertTo-Json -Compress))
        $metadata = Get-CuratorFailureMetadata $record
        Require ($metadata.error_message_present -and $metadata.raw_error_message_retained -ceq $false -and
            $metadata.error_message_summary -ceq $diagnostic.summary -and
            ($metadata.error_message_markers -join '|') -ceq ($diagnostic.markers -join '|')
        ) 'Allowlisted error-message diagnostics differ from the expected fixed fragments/markers.'
        Require (($metadata | ConvertTo-Json -Compress) -notmatch 'fixture-secret|fixture-person|fixture-cookie|Authorization|Bearer'
        ) 'Error-message diagnostics retained auth headers, secrets, or a personal payload.'
    }
    Write-Output 'PASS allowlisted-message-diagnostics'
    Write-Output "PASS $($fixtureState.checks) local assertions; no cloud operations. Native import/tool runtime remain unproved."
} finally {
    Remove-Item -LiteralPath $fixtures -Recurse -Force
}
