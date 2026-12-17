#requires -Version 5.1
<#
Offline source checks for the Advisor duplicate/reuse review topic. Reads files
only; no tenant, network or Power Platform command runs. Passing these checks is
not native proof: import the solution and run a live question to validate.
#>
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot 'src\CapstoneCatalogCurator'
$topicPath = Join-Path $root 'botcomponents\cap_catalogcurator_20261208.topic.CuratorExplicitDuplicateReview\data'
$flowPath = Join-Path $root 'Workflows\CapstoneCuratorRegistryLookup-E0E0E0E0-0000-4000-8000-000000000024.json'
$customizationsPath = Join-Path $root 'customizations.xml'
$topic = [IO.File]::ReadAllText($topicPath)
$lines = [IO.File]::ReadAllLines($topicPath)
$tests = 0

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "FAILED: $Message" }
    $script:tests++
}
function Get-Position([string]$Id) {
    $match = [regex]::Match($topic, "(?m)^\s*id: $([regex]::Escape($Id))\s*$")
    Assert-True $match.Success "Action '$Id' exists"
    $match.Index
}

# Signals come from the existing read-only lookup flow; no new flow or connector call.
$flowIds = @([regex]::Matches($topic, '(?m)^\s*flowId: (\S+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
Assert-True ($flowIds.Count -eq 1 -and $flowIds[0] -eq 'e0e0e0e0-0000-4000-8000-000000000024') 'Only the read-only Registry Lookup flow is invoked'
Assert-True (-not ($topic -match 'InvokeConnectorAction|HttpRequestAction')) 'No direct connector or HTTP action'
$flow = [IO.File]::ReadAllText($flowPath)
Assert-True ($flow.Contains('"operationId": "ReadDefenderAgent"') -and $flow.Contains('"operationId": "ReadAgentAuditQuery"')) 'Lookup flow enriches with Defender and Purview reads'
Assert-True ($flow.Contains("'security',variables('DefenderEvidence')") -and $flow.Contains("'purview',variables('PurviewEvidence')")) 'Lookup flow returns security and purview evidence'

# Both the reuse and the duplicate path type and summarize signals for every hydrated candidate.
$hydrate = Get-Position 'hydrateDuplicateCandidate'
$count = Get-Position 'countCandidateDefenderIndicators'
$defender = Get-Position 'summarizeCandidateDefenderSignal'
$purview = Get-Position 'summarizeCandidatePurviewSignal'
$projection = Get-Position 'projectDuplicateCandidateCapabilities'
$guard = Get-Position 'guardHydratedDuplicateCandidate'
Assert-True ($hydrate -lt $count -and $count -lt $defender -and $defender -lt $purview -and $purview -lt $projection -and $projection -lt $guard) 'Signals are summarized after each candidate lookup and before the size guard'
Assert-True ($topic.Substring($hydrate, $guard - $hydrate) -notmatch 'IsReuseRequest') 'Signal summary runs for both reuse and duplicate requests'
Assert-True ($topic -match 'condition: =Topic\.ReadCount >= 5 Or Topic\.AggregateBound') 'Existing five-detail bound still caps signal collection'
Assert-True ($topic -match 'FirstN\(Filter\(sec\.nativeRisk\.indicators, isActive = true\), 3\)') 'At most three Defender indicator titles shown per agent'

# Typed parse: nested Record/Table properties must be wrapped in type: (native Power Fx typing).
for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^\s*kind: (Record|Table)\s*$') {
        $previous = $lines[$i - 1].Trim()
        Assert-True ($previous -eq 'type:' -or $previous -eq 'valueType:') "Line $($i + 1): nested $($Matches[1]) is wrapped in type:"
    }
}
foreach ($property in 'security:', 'nativeRisk:', 'indicators:', 'purview:', 'records:', 'window:') {
    Assert-True ($topic -match "(?m)^\s*$property\s*\r?\n\s*type:") "Candidate schema types $property"
}

# Failure or empty signals are said plainly and never block the topic.
Assert-True ($topic.Contains('Security is unknown, not safe.')) 'Missing Defender signal is reported as unknown'
Assert-True ($topic.Contains('Whether it is used is unknown.')) 'Missing Purview signal is reported as unknown'
Assert-True ($topic.Contains('Not proof it is unused or safe.')) 'No Purview events is not treated as unused'
$signalBlock = $topic.Substring($count, $projection - $count)
Assert-True ($signalBlock -notmatch 'CancelAllDialogs|SendActivity') 'Signal summaries never stop the topic'

# Signals reach the prompt input, the receipt and the card.
Assert-True ($topic -match 'READ-ONLY DEFENDER AND PURVIEW SIGNALS[^\r\n]*\r?\n\s*Topic\.CandidateSecurity & " " & Topic\.CandidateActivity') 'Signals are appended to the prompt input as context'
Assert-True ($topic -match 'security: Topic\.CandidateSecurity,\s*activity: Topic\.CandidateActivity,\s*indicators: Topic\.CandidateIndicatorCount') 'Examined receipt keeps the signals'
Assert-True ($topic.Contains('If(Topic.IsReuseRequest, "Before reuse: ", "Before consolidating: ")')) 'Best-fit candidate shows a before-reuse Defender check'
Assert-True ($topic.Contains('"Security warnings: " & AgentRow.security') -and $topic.Contains('"Activity (is it used?): " & AgentRow.activity')) 'Each lookalike shows security warnings and activity'
Assert-True ($topic.Contains('Suggestion only - a person decides.')) 'Advisory wording kept'

# The prompt lives in source and treats signals as context only.
[xml]$customizations = [IO.File]::ReadAllText($customizationsPath)
$configuration = $customizations.SelectSingleNode("//AIConfiguration[msdyn_aiconfigurationid='{4ee3b82d-e203-4493-a638-8e2ffd2a2b38}']/msdyn_customconfiguration").InnerText | ConvertFrom-Json
$prompt = ($configuration.prompt | Where-Object { $_.type -eq 'literal' }).text
Assert-True ($prompt.Contains('READ-ONLY DEFENDER AND PURVIEW SIGNALS') -and $prompt.Contains('Do not change the disposition because of them')) 'Prompt treats signals as context, not disposition'
Assert-True ($prompt.Contains('Do not produce risk scores or replace Defender or Purview.')) 'Prompt still forbids risk scores'

Write-Output "Advisor duplicate review signal checks passed: $tests"
