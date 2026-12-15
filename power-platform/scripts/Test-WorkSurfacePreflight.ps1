#requires -Version 7.0
$ErrorActionPreference = 'Stop'
$path = Join-Path $PSScriptRoot 'Invoke-WorkSurfacePreflight.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
foreach ($name in @('Assert-PrivateTeamRequest', 'Get-CheckedOperationUri',
    'Get-CompleteCollection', 'Get-PrivateTeamReadback')) {
    $nodes = @($ast.FindAll({
        param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $true))
    if ($nodes.Count -ne 1) { throw "Required function missing: $name" }
    . ([scriptblock]::Create($nodes[0].Extent.Text))
}
$tests = 0
function Expect-Rejection([scriptblock]$Action) {
    $rejected = $false
    try { & $Action | Out-Null } catch { $rejected = $true }
    if (-not $rejected) { throw 'Expected deployment guard rejection.' }
    $script:tests++
}
$actor = '11111111-2222-4333-8444-555555555555'
$request = [ordered]@{
    'template@odata.bind' = "https://graph.microsoft.com/v1.0/teamsTemplates('standard')"
    displayName = 'Capstone Agent Governance'
    visibility = 'Private'
    firstChannelName = 'Maker submissions'
    members = @(@{
        'user@odata.bind' = "https://graph.microsoft.com/v1.0/users('$actor')"
        roles = @('owner')
    })
}
Assert-PrivateTeamRequest $request
$tests++
foreach ($field in @('displayName', 'visibility', 'firstChannelName', 'template@odata.bind')) {
    $changed = $request | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    $changed.$field = 'off-contract'
    Expect-Rejection { Assert-PrivateTeamRequest $changed }
}
$changed = $request | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$changed.members = @($changed.members[0], $changed.members[0])
Expect-Rejection { Assert-PrivateTeamRequest $changed }
$changed = $request | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$changed.members[0].roles = @('member')
Expect-Rejection { Assert-PrivateTeamRequest $changed }
$changed = $request | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$changed.members[0].'user@odata.bind' = "https://graph.microsoft.com/v1.0/users('22222222-2222-4333-8444-555555555555')"
Expect-Rejection { Assert-PrivateTeamRequest $changed }
$location = "/teams('$actor')/operations('22222222-2222-4333-8444-555555555555')"
if ((Get-CheckedOperationUri $location) -cne ('https://graph.microsoft.com/v1.0' + $location)) {
    throw 'Relative operation endpoint was not safely normalized.'
}
$tests++
foreach ($invalid in @(
    'https://other.example/operations/id',
    ('https://graph.microsoft.com.evil.example/v1.0' + $location),
    ('//other.example' + $location),
    '/users',
    ($location + '?access_token=untrusted')
)) { Expect-Rejection { Get-CheckedOperationUri $invalid } }

$script:pages = @{}
$script:readCount = 0
function Get-FixedJson([string]$Uri, [hashtable]$Headers) {
    $script:readCount++
    if (-not $script:pages.ContainsKey($Uri)) { throw 'Unexpected mocked endpoint.' }
    return $script:pages[$Uri]
}
$uri = 'https://graph.microsoft.com/v1.0/groups?$select=id'
$next = $uri + '&$skiptoken=two'
$script:pages[$uri] = [pscustomobject]@{ value = @([pscustomobject]@{ id = 'one' }); '@odata.nextLink' = $next }
$script:pages[$next] = [pscustomobject]@{ value = @([pscustomobject]@{ id = 'two' }) }
$items = Get-CompleteCollection $uri @{}
if ($items.Count -ne 2 -or $script:readCount -ne 2) { throw 'Complete pagination was not retained.' }
$tests++
$script:pages[$uri] = [pscustomobject]@{ error = 'Forbidden' }
Expect-Rejection { Get-CompleteCollection $uri @{} }
$script:pages[$uri] = [pscustomobject]@{ value = @(); '@odata.nextLink' = 'https://other.example/groups' }
$script:readCount = 0
Expect-Rejection { Get-CompleteCollection $uri @{} }
if ($script:readCount -ne 1) { throw 'Authorization could escape through an external continuation.' }
$script:pages[$uri] = [pscustomobject]@{ value = @(); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/users' }
Expect-Rejection { Get-CompleteCollection $uri @{} }
$script:pages[$uri] = [pscustomobject]@{ value = @(); '@odata.nextLink' = $uri }
Expect-Rejection { Get-CompleteCollection $uri @{} }
$script:pages[$uri] = [pscustomobject]@{ value = @(); nextLink = $next }
Expect-Rejection { Get-CompleteCollection $uri @{} }
$teamUri = "https://graph.microsoft.com/v1.0/teams/$actor" + '?$select=id,displayName,visibility,webUrl'
$memberUri = "https://graph.microsoft.com/v1.0/teams/$actor/members"
$channelUri = "https://graph.microsoft.com/v1.0/teams/$actor/channels?" + '$select=id,displayName,membershipType'
$script:pages[$teamUri] = [pscustomobject]@{
    id = $actor; displayName = 'Capstone Agent Governance'; visibility = 'private'
}
$script:pages[$memberUri] = [pscustomobject]@{
    value = @([pscustomobject]@{ userId = $actor; roles = @('owner') })
}
$script:pages[$channelUri] = [pscustomobject]@{
    value = @([pscustomobject]@{ id = 'channel'; displayName = 'Maker submissions'; membershipType = 'standard' })
}
$verified = Get-PrivateTeamReadback $actor @{}
if ($verified.member_count -ne 1 -or $verified.channels.Count -ne 1) {
    throw 'Successful native readback projection was not retained.'
}
$tests++
$script:pages[$teamUri].visibility = 'public'
Expect-Rejection { Get-PrivateTeamReadback $actor @{} }
$script:pages[$teamUri].visibility = 'private'
$script:pages[$memberUri].value[0].roles = @('member')
Expect-Rejection { Get-PrivateTeamReadback $actor @{} }
$script:pages[$memberUri].value[0].roles = @('owner')
$script:pages[$channelUri].value[0].membershipType = 'private'
Expect-Rejection { Get-PrivateTeamReadback $actor @{} }
Expect-Rejection { Get-PrivateTeamReadback 'off-contract' @{} }
Write-Output "PASS: $tests offline work-surface guard cases; no authentication, network or native writes."
