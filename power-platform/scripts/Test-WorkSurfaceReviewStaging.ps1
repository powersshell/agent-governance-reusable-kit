#requires -Version 7.0
$ErrorActionPreference = 'Stop'
$tokens = $null
$errors = $null
$source = Join-Path $PSScriptRoot 'Invoke-WorkSurfaceReviewStaging.ps1'
$ast = [Management.Automation.Language.Parser]::ParseFile($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw "Staging script parse errors: $errors" }
$builder = $ast.Find({
    param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -eq 'Get-WorkSurfaceReviewDraft'
}, $true)
if (-not $builder) { throw 'Draft builder missing.' }
. ([scriptblock]::Create($builder.Extent.Text))
$canonical = $ast.Find({
    param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -eq 'ConvertTo-ReviewCanonicalJson'
}, $true)
if (-not $canonical) { throw 'Semantic JSON comparison missing.' }
. ([scriptblock]::Create($canonical.Extent.Text))
$configuredBuilder = $ast.Find({
    param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -eq 'Get-WorkSurfaceReviewConfiguredDraft'
}, $true)
if (-not $configuredBuilder) { throw 'Scoped configuration builder missing.' }
. ([scriptblock]::Create($configuredBuilder.Extent.Text))
$draft = Get-WorkSurfaceReviewDraft
$client = $draft.workflow.clientdata | ConvertFrom-Json
if ($draft.references.Count -ne 2 -or
    @($draft.references.connectionid | Sort-Object -Unique).Count -ne 2 -or
    $draft.references.connectionid -contains 'f1f1f1f1000040008000000000000022') {
    throw 'Draft must bind exactly the two approved connections, never the inaccessible old Approvals connection.'
}
if ($draft.workflow.statecode -ne 0 -or $draft.workflow.statuscode -ne 1 -or
    $draft.workflow.workflowid -ne 'e0e0e0e0-0000-4000-8000-000000000018') {
    throw 'Draft identity or inactive state drifted.'
}
if (@($client.properties.definition.triggers.PSObject.Properties).Count -ne 1 -or
    $client.properties.definition.triggers.manual.kind -cne 'Button' -or
    @($client.properties.definition.actions.PSObject.Properties).Count -ne 1 -or
    $client.properties.definition.actions.Draft_only.type -cne 'Compose') {
    throw 'Schema-inspection scaffold must have no event subscription, approval action or data write.'
}
foreach ($reference in $draft.references) {
    $api = $reference.connectorid.Split('/')[-1]
    $binding = $client.properties.connectionReferences.$api.connection
    if ($binding.name -cne $reference.connectionid -or
        $binding.connectionReferenceLogicalName -cne $reference.connectionreferencelogicalname) {
        throw 'Definition does not use its dedicated reviewed reference.'
    }
}
if ((ConvertTo-ReviewCanonicalJson '{"b":[null,{"x":1}],"a":true}') -cne
    (ConvertTo-ReviewCanonicalJson '{ "a": true, "b": [null, { "x": 1 }] }') -or
    (ConvertTo-ReviewCanonicalJson '{"actions":["read","write"]}') -ceq
    (ConvertTo-ReviewCanonicalJson '{"actions":["write","read"]}') -or
    (ConvertTo-ReviewCanonicalJson '{"state":0}') -ceq
    (ConvertTo-ReviewCanonicalJson '{"state":1}')) {
    throw 'Ignore object formatting/key order, but preserve ordered actions and state differences.'
}
$fixture = @{
    triggers = @{
        When_demo_case_is_added = @{
            type = 'OpenApiConnectionWebhook'
            runtimeConfiguration = @{ concurrency = @{ runs = 1 } }
            inputs = @{
                host = @{
                    apiId = '/providers/Microsoft.PowerApps/apis/shared_commondataserviceforapps'
                    connectionName = 'shared_commondataserviceforapps'
                    operationId = 'SubscribeWebhookTrigger'
                }
                parameters = @{
                    'subscriptionRequest/entityname' = 'task'
                    'subscriptionRequest/message' = 1; 'subscriptionRequest/scope' = 1
                    'subscriptionRequest/filterexpression' = "category eq 'capstone.agent-review.v1' and subcategory eq 'Submitted' and statecode eq 0"
                }
            }
        }
    }
    actions = @{
        Review = @{
            type = 'OpenApiConnectionWebhook'; limit = @{ timeout = 'PT30M' }
            inputs = @{
                retryPolicy = @{ type = 'none' }
                host = @{
                    apiId = '/providers/Microsoft.PowerApps/apis/shared_approvals'
                    connectionName = 'shared_approvals'; operationId = 'StartAndWaitForAnApproval'
                }
                parameters = @{
                    approvalType = 'Basic'
                    'WebhookApprovalCreationInput/enableReassignment' = $false
                    'WebhookApprovalCreationInput/assignedTo' = 'operator@example.invalid'
                }
            }
        }
    }
}
foreach ($number in 1..3) {
    $fixture.actions["Update$number"] = @{
        type = 'OpenApiConnection'
        inputs = @{
            retryPolicy = @{ type = 'none' }
            host = @{
                apiId = '/providers/Microsoft.PowerApps/apis/shared_commondataserviceforapps'
                connectionName = 'shared_commondataserviceforapps'
                operationId = 'UpdateOnlyRecordWithOrganization'
            }
            parameters = @{
                organization = 'https://example-org.crm.dynamics.com'
                entityName = 'tasks'; recordId = "@body('Validate_trigger')?['activityid']"
                'If-Match' = "@body('Read_case')?['@odata.etag']"
                'item/subcategory' = 'Approval pending'
            }
        }
    }
}
$fixtureJson = $fixture | ConvertTo-Json -Depth 30
$configured = Get-WorkSurfaceReviewConfiguredDraft $fixtureJson
if ($configured.workflow.statecode -ne 0 -or $configured.workflow.statuscode -ne 1 -or
    $configured.references[1].connectionid -cne $draft.references[1].connectionid -or
    $configured.workflow.workflowid -cne $draft.workflow.workflowid) { throw 'Configuration changed inactive identity/bindings.' }
foreach ($mutation in @('authority', 'wildcard', 'owner', 'upsert', 'organization-scope', 'http')) {
    $bad = $fixtureJson | ConvertFrom-Json -AsHashtable
    switch ($mutation) {
        authority { $bad.actions.Update1.inputs.parameters.entityName = 'cap_authorityheads' }
        wildcard { $bad.actions.Update1.inputs.parameters.'If-Match' = '*' }
        owner { $bad.actions.Update1.inputs.parameters.'item/ownerid' = 'different-owner' }
        upsert { $bad.actions.Update1.inputs.host.operationId = 'UpdateRecordWithOrganization' }
        organization-scope { $bad.triggers.When_demo_case_is_added.inputs.parameters.'subscriptionRequest/scope' = 4 }
        http { $bad.actions.Review.type = 'Http' }
    }
    $rejected = $false
    try { Get-WorkSurfaceReviewConfiguredDraft ($bad | ConvertTo-Json -Depth 30) | Out-Null }
    catch { $rejected = $true }
    if (-not $rejected) { throw "Configuration scope mutation accepted: $mutation" }
}
Write-Output 'Offline checks passed: inert creation, scoped Off configuration, immutable bindings, semantic JSON and six rejected scope expansions. No cloud calls.'
