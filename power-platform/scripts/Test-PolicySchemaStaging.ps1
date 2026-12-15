#requires -Version 7.0
$ErrorActionPreference = 'Stop'
$runner = Join-Path $PSScriptRoot 'Invoke-PolicySchemaStaging.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($runner, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'Schema runner has parse errors.' }
$functions = $ast.FindAll({
    param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -in @('Assert-StagingRequest', 'Assert-ReceiptKeyRecoveryPlan')
}, $true)
foreach ($function in $functions) { Invoke-Expression $function.Extent.Text }
$tables = @('cap_standingpolicyrevision', 'cap_policyevaluationreceipt', 'cap_authorityhead')
$count = 0
function Denied([scriptblock]$Action, [string]$Expected) {
    try { & $Action } catch {
        if ($_.Exception.Message -notlike "*$Expected*") { throw }
        $script:count++
        return
    }
    throw 'Expected fail-closed denial.'
}
foreach ($request in @(
    @{ kind = 'row'; table = $tables[0]; path = 'cap_standingpolicyrevisions'; body = @{} },
    @{ kind = 'table'; table = 'cap_unreviewed'; path = 'EntityDefinitions'; body = @{ SchemaName = 'cap_Unreviewed' } },
    @{ kind = 'key'; table = $tables[0]; path = 'PublishAllXml'; body = @{} },
    @{ kind = 'attribute'; table = 'cap_authorityhead'
        path = "EntityDefinitions(LogicalName='cap_authorityhead')/Attributes"
        body = @{ SchemaName = 'cap_locktoken' } }
)) {
    Denied { Assert-StagingRequest $request } 'scope'
}
Denied { Assert-ReceiptKeyRecoveryPlan @{requests=@();pending_keys=@()} @{tables=@()} } 'one missing key'
$keyRequest = @{kind='key';table='cap_policyevaluationreceipt'
    path="EntityDefinitions(LogicalName='cap_policyevaluationreceipt')/Keys"
    body=@{SchemaName='cap_PolicyReceiptRequestKey';KeyAttributes=@('cap_requestid')}}
Denied { Assert-ReceiptKeyRecoveryPlan @{requests=@($keyRequest);pending_keys=@()} @{
    tables=@(@{LogicalName='cap_policyevaluationreceipt';MetadataId=[guid]::NewGuid().ToString()})
} } 'one acknowledged receipt'
$output = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString() + '.json')
Denied { & $runner -OutputPath $output -Phase Apply } 'explicit authorization'
Denied { & $runner -OutputPath $output -AuthorizeSchemaStaging } 'read-only phase'
if (Test-Path -LiteralPath $output) { throw 'Rejected arguments unexpectedly produced a receipt.' }

. (Join-Path $PSScriptRoot 'WorkloadContext.ps1')
function Get-AzAccessToken { param($TenantId, $ResourceUrl, $DefaultProfile, $Verbose, $Debug) $script:mockToken }
$expectedTenant = '11111111-2222-4333-8444-555555555555'
$expectedActor = '22222222-2222-4333-8444-555555555555'
foreach ($bad in @('tid', 'oid', 'aud', 'exp')) {
    $claims = @{ tid = $expectedTenant; oid = $expectedActor; aud = 'https://example.invalid/'
        exp = [DateTimeOffset]::UtcNow.AddHours(1).ToUnixTimeSeconds() }
    if ($bad -eq 'exp') { $claims.exp = 0 } else { $claims[$bad] = 'wrong' }
    $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(
        ($claims | ConvertTo-Json -Compress))).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    $script:mockToken = @{ TenantId = $expectedTenant; ExpiresOn = [DateTimeOffset]::UtcNow.AddHours(1)
        Token = ConvertTo-SecureString ("header.$payload.signature") -AsPlainText -Force }
    Denied { Get-CapstoneWorkloadContext 'https://example.invalid/' $null $expectedTenant $expectedActor } 'differs'
}
"PASS: $count offline schema/tenant guard denials; no authentication, network or native writes."
