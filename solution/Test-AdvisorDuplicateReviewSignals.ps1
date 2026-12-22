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

# A mistyped long ID from the AI is mapped back only to one same-length, same-prefix examined agent, before the guard.
$idMatch = Get-Position 'selectDuplicateRecommendationRows'
$responseGuard = Get-Position 'guardDuplicateRecommendationResponse'
Assert-True ($idMatch -lt $responseGuard) 'ID matching runs before the response guard'
Assert-True ($topic -match 'Len\(packageId\) = Len\(Proposed\.packageId\) And\s*Lower\(Left\(packageId, 10\)\) = Lower\(Left\(Proposed\.packageId, 10\)\)') 'ID matching needs the same length and first 10 characters'
Assert-True ($topic.Contains('If(CountRows(idMatches) = 1, First(idMatches).packageId, Proposed.packageId)')) 'ID is replaced only when exactly one examined agent matches'

# Every card leads with an action, not a tally.
Assert-True ($topic.Contains('"Merge: " & Topic.SubjectQuery & " overlaps with "')) 'Duplicate card recommends a merge when it finds overlap'
Assert-True ($topic.Contains('"Keep " & Topic.SubjectQuery & ": no duplicate')) 'Duplicate card recommends keeping the agent when nothing overlaps'
Assert-True ($topic.Contains('"Reuse before you build: start with "') -and $topic.Contains('"Build new: none of the "')) 'Reuse card recommends reuse or build'
Assert-True ($topic.Contains('text: =Topic.CardNextStep') -or $topic.Contains('text: Topic.CardNextStep')) 'Card next step comes from the recommendation'
$classification = [IO.File]::ReadAllText((Join-Path $root 'botcomponents\cap_catalogcurator_20261208.topic.CuratorExplicitClassification\data'))
Assert-True ($classification.Contains('"RECOMMENDATION"') -and $classification.Contains('"Not ready for the catalog yet. "') -and $classification.Contains('"Ready for intake. "')) 'Classification card gives a readiness recommendation'

# The Board topic uses the same ID fix and returns an action line the flow shows to the approver.
$board = [IO.File]::ReadAllText((Join-Path $root 'botcomponents\cap_catalogcurator_20261208.topic.CuratorBoardIntakeTriage\data'))
Assert-True ($board.Contains('If(CountRows(idMatches) = 1, First(idMatches).packageId, Proposed.packageId)')) 'Board topic maps a mistyped ID back to one examined agent'
$boardResults = [regex]::Matches($board, '="ADVISOR_RECOMMENDATION_V1 " & JSON\(').Count
Assert-True ($boardResults -ge 8) 'Board topic has its result templates'
Assert-True ([regex]::Matches($board, '\brecommendation: If\(Topic\.RiskTier = "unknown"').Count -eq $boardResults) 'Every Board result carries a recommendation'
$reviewFlow = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'src\CapstoneDiscoveryReviewProof\Workflows\CapstoneWorkbench-NativeReview-E0E0E0E0-0000-4000-8000-000000000018.json'))
Assert-True ($reviewFlow.Contains('"recommendation": "@if(outputs(''Advisor_valid'')')) 'Review flow carries the recommendation'
Assert-True ($reviewFlow.Contains("'Advisor recommendation (advice only, not a decision): ',outputs('Advisor_recommendation')?['recommendation']")) 'Approver sees the recommendation first'

# Colorado/California rule flags travel with the case, reach the approver and feed the Workbench readiness count.
$reviewDefinition = ($reviewFlow | ConvertFrom-Json).properties.definition.actions.Review_processing.actions.Check_new_owned_case.actions
$ruleChecks = $reviewDefinition.Rule_checks.inputs.from
foreach ($tag in 'Colorado ADMT', 'California ADMT', 'California risk assessment (sensitive data)', 'California risk assessment (check sharing, training, profiling)') {
    Assert-True ($ruleChecks.Contains("'$tag'")) "Review flow flags $tag"
}
Assert-True ($reviewDefinition.Policy_evaluation.runAfter.PSObject.Properties.Name -contains 'Rule_checks') 'Policy evaluation waits for the rule checks'
Assert-True ($reviewDefinition.Policy_evaluation.inputs.ruleChecks -eq "@body('Rule_checks')") 'Case record stores the rule checks'
Assert-True ($reviewFlow.Contains("'Rules to check with Legal: '")) 'Approver sees the rules to check with Legal'
$workbench = Join-Path $PSScriptRoot 'src\CapstoneDiscoveryReviewProof\CanvasApps\cap_capstonegovernanceworkbench_65491_DocumentUri.msapp.src'
foreach ($screen in 'Controls\32.json', 'Controls\56.json', 'Src\scrBoardPosture.pa.yaml') {
    $source = [IO.File]::ReadAllText((Join-Path $workbench $screen))
    $collects = [regex]::Matches($source, 'bcReceipt: Coalesce\(Text\(j\.receiptId\)').Count
    Assert-True ($collects -gt 0 -and [regex]::Matches($source, 'bcRules: IfError\(Concat\(Table\(j\.policy\.ruleChecks\)').Count -eq $collects) "$screen loads rule checks into every case collection"
}
$posture = [IO.File]::ReadAllText((Join-Path $workbench 'Src\scrBoardPosture.pa.yaml'))
Assert-True ($posture.Contains(""" decided   $([char]0x00B7)   ADMT ready """) -and $posture.Contains('"Colorado ADMT" in bcRules')) 'Board Posture shows ADMT readiness'

# People warning signs: Defender/Purview evidence can flag a "no" answer for a person to check.
$warningVariable = Join-Path $root 'environmentvariabledefinitions\cap_KitPeopleWarningSigns\environmentvariabledefinition.xml'
Assert-True ((Test-Path $warningVariable) -and ([IO.File]::ReadAllText((Join-Path $root 'solution.xml'))).Contains('schemaName="cap_KitPeopleWarningSigns"')) 'Warning-sign list is one environment variable in the solution'
Assert-True (([xml][IO.File]::ReadAllText($warningVariable)).environmentvariabledefinition.defaultvalue -match '\bWorkday\b') 'Warning-sign list ships a default'
foreach ($definition in Get-ChildItem (Join-Path $PSScriptRoot 'src') -Recurse -Filter 'environmentvariabledefinition.xml') {
    Assert-True (-not ([IO.File]::ReadAllText($definition.FullName).TrimStart([char]0xFEFF).StartsWith('<?xml'))) "$($definition.Directory.Name) has no XML declaration (solution import rejects it)"
}
foreach ($name in 'People_defender_text', 'People_purview_text') {
    $action = [regex]::Match($flow, '"' + $name + '":\s*\{.*?"secureData":\s*\{\s*"properties":\s*\[(?<p>[^\]]*)\]', 'Singleline')
    Assert-True ($action.Success -and ($action.Groups['p'].Value -replace '\s', '') -eq '"inputs"') "$name secures inputs only (Compose has no separate outputs to secure)"
}
$defenderScript = [IO.File]::ReadAllText((Join-Path $root 'Connector\new_capstone-20defender-20read_customcodeblobcontent.csx'))
Assert-True ($defenderScript.Contains("column_ifexists('DeclaredTools'") -and $defenderScript.Contains('PeopleSignalText') -and -not $defenderScript.Contains("'Instructions'")) 'Defender read returns documented people-signal text, not instructions'
Assert-True ($flow.Contains('cap_KitPeopleWarningSigns') -and $flow.Contains('"People_warning_signs_cell"') -and $flow.Contains('"dimension": "People warning signs"') -and $board.Contains('\*\*People warning signs\*\*\nFound: ')) 'Lookup flow adds a People warning signs row from the list'
Assert-True ($flow.Contains('A person needs to check.') -and $flow.Contains('This does not prove the agent makes no decisions about people.')) 'People warning signs row is plain English and not a clearance'
Assert-True ([regex]::Matches($board, 'peopleSignal: Topic\.PeopleSignal, peopleSigns: Topic\.PeopleSigns').Count -eq $boardResults) 'Every board result reports the people signal'
Assert-True ([regex]::Matches($board, 'pwarn: Topic\.PeopleSignal = "warning"').Count -eq 2 -and $board.Contains('Or pwarn')) 'Both risk expressions treat warning signs as high risk'
Assert-True ($board.Contains('Warning signs suggest this agent may make decisions about people') -and $board.Contains('A person needs to check')) 'Triage reason is plain English'
$policyChecks = $reviewDefinition.Policy_checks.inputs
Assert-True ($policyChecks.peopleDecisionsNo.Contains("not(equals(outputs('Advisor_recommendation')?['peopleSignal'],'warning'))")) 'Warning signs turn a "no" answer into a people case'
Assert-True ($reviewFlow.Contains("coalesce(actions('Advisor_parsed')?['outputs']?['peopleSignal'],'none')")) 'Missing peopleSignal from older Advisor output is treated as none'
Assert-True ($reviewFlow.Contains("'Warning signs suggest it may decide about people'") -and $reviewFlow.Contains("'Warning signs suggest this agent may make decisions about people (it uses '")) 'Approver sees why warning signs routed the case'
foreach ($screen in 'Controls\32.json', 'Controls\56.json', 'Src\scrBoardPosture.pa.yaml') {
    $source = [IO.File]::ReadAllText((Join-Path $workbench $screen))
    Assert-True ([regex]::Matches($source, 'bcPeopleWarning: If\(Text\(j\.advisor\.peopleSignal\)').Count -eq [regex]::Matches($source, 'bcRules: IfError\(').Count) "$screen loads warning signs into every case collection"
}
Assert-True ($posture.Contains('bcPeople <> "no" || !IsBlank(bcPeopleWarning)') -and $posture.Contains('" warning signs"')) 'Board Posture counts warning signs'
Assert-True ([IO.File]::ReadAllText((Join-Path $workbench 'Controls\163.json')).Contains('j.advisor.peopleSignal')) 'Case evidence shows warning signs'

# CO/CA AI-law status: recorded in Dataverse, shown as one Agent 365 tag action, and updated with Legal's answer.
[xml]$reviewCustomizations = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'src\CapstoneDiscoveryReviewProof\customizations.xml'))
$regAttribute = $reviewCustomizations.SelectSingleNode("//entity[@Name='Task']//attribute[@PhysicalName='cap_RegulatoryStatus']")
Assert-True ($null -ne $regAttribute -and $regAttribute.Type -eq 'picklist') 'Task table has a Regulatory status choice column'
$regLabels = @($regAttribute.SelectNodes('.//option/labels/label') | ForEach-Object { $_.description })
Assert-True (($regLabels -join '|') -eq 'Not flagged|Check needed|Covered (Legal confirmed)|Not covered (Legal confirmed)') 'Regulatory status has the four choices'
$checkTag = 'CO/CA AI law: check needed'
$policy = $reviewDefinition.Policy_evaluation.inputs
Assert-True ($policy.regulatoryStatus -eq "@if(outputs('Policy_checks')?['peopleDecisionsNo'],'Not flagged','Check needed')") 'Possible people cases get Check needed; others Not flagged'
Assert-True ($policy.registryTagAction.Contains("'','Action in Agent 365: open this agent in Agents > Registry and add the tag ""$checkTag"".'")) 'Only possible people cases get the add-tag instruction'
Assert-True ($reviewFlow.Contains('"item/cap_regulatorystatus": "@if(outputs(''Policy_checks'')?[''peopleDecisionsNo''],100000000,100000001)"')) 'Claimed case stores the status in Dataverse'
Assert-True ($reviewFlow.Contains("if(empty(outputs('Policy_evaluation')?['registryTagAction']),'',concat(decodeUriComponent('%0A%0A'),outputs('Policy_evaluation')?['registryTagAction']))")) 'Approver sees the tag instruction only when needed'
$caseScripts = @((Get-Content -Raw (Join-Path $workbench 'Controls\163.json') | ConvertFrom-Json).TopParent.Children | ForEach-Object { $_.Rules } | ForEach-Object { $_.InvariantScript }) -join "`n"
Assert-True ($caseScripts.Contains("add the tag """"$checkTag"""". Then ask Legal") -and $caseScripts.Contains('Replace the tag with ""CO/CA AI law: covered"".') -and $caseScripts.Contains("Remove the """"$checkTag"""" tag. Legal says this agent is not covered.")) 'Case screen shows the exact tag action for each status'
foreach ($answer in 'Covered (Legal confirmed)', 'Not covered (Legal confirmed)') {
    Assert-True ($caseScripts.Contains("Set(varLegalSaved, !IsError(Patch(Tasks, LookUp(Tasks, Task = varSelectedCase.Task), {'Regulatory status': 'Regulatory status (Tasks)'.'$answer'})))")) "Reviewer can record Legal's answer: $answer"
}
# Dataverse locks completed tasks, so Legal's later answer must reopen, save, then re-close a finished case.
$legalButtons = @($caseScripts -split "`n" | Where-Object { $_.Contains("Set(varLegalSaved,") })
Assert-True ($legalButtons.Count -eq 2) 'Both Legal buttons use the reopen-save-reclose save'
foreach ($script in $legalButtons) {
    $reopen = $script.IndexOf("If(wasDone, IfError(Patch(Tasks, LookUp(Tasks, Task = varSelectedCase.Task), {'Activity Status': 'Activity Status (Tasks)'.Open")
    $save = $script.IndexOf('Set(varLegalSaved,')
    $reclose = $script.IndexOf("Set(varLegalClosed, !wasDone || !IsError(Patch(Tasks, LookUp(Tasks, Task = varSelectedCase.Task), {'Activity Status': 'Activity Status (Tasks)'.Completed, 'Status Reason': 'Status Reason (Tasks)'.Completed})))")
    Assert-True ($reopen -ge 0 -and $reopen -lt $save -and $save -lt $reclose) 'Legal button reopens a finished case, saves, then marks it finished again'
}
Assert-True ([IO.File]::ReadAllText((Join-Path $workbench 'References\DataSources.json')).Contains('"task_cap_regulatorystatus"')) 'Workbench knows the Regulatory status choices'
foreach ($screen in 'Controls\32.json', 'Controls\56.json', 'Src\scrBoardPosture.pa.yaml') {
    $source = [IO.File]::ReadAllText((Join-Path $workbench $screen))
    Assert-True ([regex]::Matches($source, 'bcRegStatus: Coalesce\(').Count -eq [regex]::Matches($source, 'bcRules: IfError\(').Count) "$screen loads the regulatory status into every case collection"
}
Assert-True ($posture.Contains('bpRegCounts') -and $posture.Contains('"CO/CA AI law (Agent 365 tags): "') -and $posture.Contains('" not covered by Legal"')) 'Board Posture counts agents by CO/CA AI-law status'
Assert-True ($flow.Contains('"select": "@trim(take(item(),60))"') -and $flow.Contains('toLower(item())')) 'Warning signs keep their list casing but match any case'
$instructions = [IO.File]::ReadAllText((Join-Path $root 'botcomponents\cap_catalogcurator_20261208.gpt.default\data'))
Assert-True ($instructions.Contains('PEOPLE SIGNALS') -and $instructions.Contains('STYLE:') -and $instructions.Contains('| Impact on people |')) 'Advisor instructions cover people signals and plain style'
$instructionText = [regex]::Match($instructions, '(?s)instructions: \|-\r?\n(.*?)\r?\ngptCapabilities:').Groups[1].Value -replace '(?m)^  ', ''
Assert-True ($instructionText.Length -gt 1000 -and $instructionText.Length -lt 8000) 'Advisor instructions stay under 8000 characters'

# The prompt lives in source and treats signals as context only.
[xml]$customizations = [IO.File]::ReadAllText($customizationsPath)
$configuration = $customizations.SelectSingleNode("//AIConfiguration[msdyn_aiconfigurationid='{4ee3b82d-e203-4493-a638-8e2ffd2a2b38}']/msdyn_customconfiguration").InnerText | ConvertFrom-Json
$prompt = ($configuration.prompt | Where-Object { $_.type -eq 'literal' }).text
Assert-True ($prompt.Contains('READ-ONLY DEFENDER AND PURVIEW SIGNALS') -and $prompt.Contains('Do not change the disposition because of them')) 'Prompt treats signals as context, not disposition'
Assert-True ($prompt.Contains('Do not produce risk scores or replace Defender or Purview.')) 'Prompt still forbids risk scores'

# Every topic another topic hands off to ships in the solution.
$botcomponents = Join-Path $root 'botcomponents'
$contentTypes = [IO.File]::ReadAllText((Join-Path $root '[Content_Types].xml'))
foreach ($data in Get-ChildItem $botcomponents -Recurse -Filter data) {
    $source = [IO.File]::ReadAllText($data.FullName)
    foreach ($target in [regex]::Matches($source, '(?m)^\s*dialog: (\S+)\s*$') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique) {
        Assert-True (Test-Path (Join-Path $botcomponents "$target\data")) "$($data.Directory.Name) hands off to $target, which ships in the solution"
        Assert-True (Test-Path (Join-Path $botcomponents "$target\botcomponent.xml")) "$target has botcomponent.xml"
        Assert-True ($contentTypes.Contains("/botcomponents/$target/data")) "$target data is listed in [Content_Types].xml"
    }
}

Write-Output "Advisor duplicate review signal checks passed: $tests"
