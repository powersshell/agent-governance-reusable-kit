r"""Offline solution-flow preparation; never authenticates, imports or executes.

From the repository root:
  python -B power-platform\catalog-curator\new-curator\flows\prepare_flows.py
  python -B power-platform\catalog-curator\new-curator\flows\prepare_flows.py --registry-transport-draft
  python -B -m unittest discover -s power-platform\catalog-curator\new-curator\flows -v
  python -B power-platform\catalog-curator\new-curator\flows\prepare_flows.py --help

Authoring provenance: discovery\prepare_discovery_flow.py and its local tests use
Dataverse workflow clientdata, embedded solution connection references, the
Request/Skills trigger and synchronous Response/Skills action. This generator
reuses that shape, not any other Curator implementation. Custom-connector
operation IDs and fixed query come from this new agent's adjacent OpenAPI.
This is a draft-record preparation object, NOT a PAC solution ZIP, deployment
script, verified custom-connector export, or Power Automate execution emulator.

--registry-transport-draft prints non-importable Skills boundary fragments and
a bounded transport plan. It does not emit a Registry workflow, connection
reference or normalized evidenceJson. See Registry-Transport.md for the gates.
--configure-registry-lookup transforms verified native Registry draft clientdata
from stdin, preserving its existing connection reference. It does not publish.

For Defender generation provide --defender-inputs <JSON> --output <NEW JSON>.
Inputs (exact keys, no credentials): tenantId, environmentId, solution, botId,
connectorId, connectionId, apiId, apiName, connectionReferenceLogicalName,
flowId, connectionReferenceId. Fixed deployment values are listed in readiness
output and this module. apiId/apiName must come from an actual supported export;
do not derive the runtime API name from the Dataverse connector GUID/name.
Use new, distinct flow/connection-reference GUIDs; reconcile any existing native
objects before reuse. Store generated files under .local-data, not in Git.

Remaining native steps belong to the coordinator: verify each actual connection
tenant and source/data authorization; obtain exact runtime API binding; create
the reference and OFF solution workflow under CapstoneCatalogCurator using a
supported solution authoring/import route; inspect the saved definition and
Asynchronous response OFF (no Asynchronous operationOptions); verify the 60s
source timeout/no retries and end-to-end response below 100s. Then, only with
separate activation/test authority, bind to the NEW bot and test allowed/denied
reviewers, empty/malformed/201/failure/timeout paths and actual identity/usage.
No botcomponent payload, binding, activation or publication is generated.

The 95s response target is an engineering budget, not measured/enforced SLA.
If the source/action cannot reliably meet it, keep the flow off and propose an
approved cloud snapshot reader instead; this task creates no refresh/schedule.
Freshness policy remains unset. Native posture, alerts, recommendations and
classification remain unavailable/unevaluated regardless of configuration facts.
"""

import argparse
import json
from pathlib import Path
import re
import sys
import uuid

import registry_transport as registry


ROOT = Path(__file__).resolve().parents[1]
TENANT = "e0e0e0e0-0000-4000-8000-000000000001"
ENVIRONMENT = "e0e0e0e0-0000-4000-8000-000000000003"
SOLUTION = "CapstoneCatalogCurator"
BOT = "e0e0e0e0-0000-4000-8000-000000000015"
CONNECTIONS = {
    "registry": "e0e0e0e0-0000-4000-8000-0000-00000041",
    "defender": "e0e0e0e0-0000-4000-8000-0000-00000042",
}
CONNECTORS = {
    "registry": "e0e0e0e0-0000-4000-8000-000000000026",
    "defender": "e0e0e0e0-0000-4000-8000-000000000027",
}
PROJECTION = (
    "Timestamp", "AgentId", "AgentName", "Platform", "SourceAgentId",
    "EntraAgentId", "PublishedStatus", "LifecycleStatus", "Availability",
    "ToolsAuthenticationType", "Permissions", "DeclaredTools",
    "DeclaredDataSources", "Guardrails",
)
QUERY = (
    "AgentsInfo | where Timestamp > ago(7d) | summarize arg_max(Timestamp, *) by AgentId "
    '| where LifecycleStatus != "Deleted" | project '
    + ", ".join(PROJECTION) + " | take 201"
)


def load_connector(name):
    return json.loads((ROOT / "connectors" / f"{name}.openapi.json").read_text())


def readiness():
    transport = registry.operations(load_connector("registry"))
    return {
        "tenantId": TENANT, "environmentId": ENVIRONMENT, "solution": SOLUTION,
        "botId": BOT, "connections": CONNECTIONS,
        "connectionBoundary": (
            "User reports Connected, tenant-scoped OAuth/identities verified; Registry "
            "list/detail HTTP 200. MOD Administrator is a broad lab identity, not "
            "least-privilege proof. This offline generator independently verifies none "
            "of those native facts; Defender hunting failed to resolve AgentsInfo."
        ),
        "ReadRegistryCatalog": {
            "status": "blocked", "workflowEmitted": False,
            "observedOperations": [transport["initial"]["operationId"],
                                   transport["detail"]["operationId"]],
            "transportDraftPrepared": True,
            "draftCommand": "--registry-transport-draft",
            "code": "opaque_continuation_transport_not_established",
            "prerequisite": (
                "A supported connector/flow operation must GET the validated absolute "
                "Graph @odata.nextLink verbatim, using the existing delegated Registry "
                "connection. After the designer save, PAC verified list-only scope. "
                "The native initial response contained 532 distinct packages and no "
                "continuation; bad input was rejected and sampled detail succeeded. "
                "Do not reconstruct skip tokens, call initial list again, or assume "
                "automatic pagination. Require supported authoring provenance and tests "
                "before generating this flow."
            ),
            "boundedAdjustment": (
                "The local Registry OpenAPI and registry-continuation.csx are a paired "
                "source pair for the existing list action. "
                "Keep model input empty. Validate HTTPS, exact graph.microsoft.com authority "
                "(no userinfo/port/fragment), and exact /v1.0/copilot/admin/catalog/packages "
                "path before sending the unmodified URL; reject loops, count/deadline limits "
                "and failures explicitly in the collector. The fixture transport plan "
                "does not implement native collection or normalization. Native continuation "
                "success and runtime binding remain unverified; no x-ms-pageable declaration "
                "or Registry workflow is emitted."
            ),
            "mappingPrerequisite": (
                "Observed same-package list appId/manifestId non-null but detail "
                "appId/manifestId/assetId null: retain both raw sources, preserve "
                "populated list facts when detail is null, expose non-null conflicts, "
                "and never infer an identity crosswalk. @odata.count 532 counts "
                "reported packages, not deployed agents or completeness."
            ),
        },
        "ReadDefenderAgentEvidence": {
            "status": "local_generator_only",
            "nativeSourceObservation": {
                "observedAt": "2026-12-08T16:04:47Z",
                "reportedHttpStatus": 400, "reportedCode": "BadRequest",
                "reportedMessage": (
                    "'where' operator: Failed to resolve table or column expression "
                    "named 'AgentsInfo'. Fix semantic errors in your query."
                ),
                "interpretation": (
                    "Current hunting context cannot resolve AgentsInfo; source/runtime "
                    "gate blocked. Not empty inventory, low risk, a proven licensing "
                    "cause or authorization to change onboarding/licenses. Retain the "
                    "documented AgentsInfo query; no legacy-table substitution."
                ),
            },
            "prerequisites": [
                "Exported runtime custom-connector apiId/apiName and chosen solution connection reference.",
                "Independently verify actual connection tenant, caller scope and approved identity.",
                "Resolve AgentsInfo availability through separately authorized investigation, then prove native source/schema.",
                "Native action timeout and under-100-second response proof.",
            ],
        },
        "runtimeProved": False, "activationAuthorized": False,
    }


def validate_inputs(inputs):
    expected = {
        "tenantId", "environmentId", "solution", "botId", "connectorId",
        "connectionId", "apiId", "apiName", "connectionReferenceLogicalName",
        "flowId", "connectionReferenceId",
    }
    if set(inputs) != expected:
        raise ValueError("Supply exactly the documented non-secret deployment inputs.")
    for key, value in {
        "tenantId": TENANT, "environmentId": ENVIRONMENT, "solution": SOLUTION,
        "botId": BOT, "connectorId": CONNECTORS["defender"],
        "connectionId": CONNECTIONS["defender"],
    }.items():
        if inputs[key] != value:
            raise ValueError(f"Fixed deployment scope mismatch: {key}")
    name = inputs["apiName"]
    if (not isinstance(name, str) or not re.fullmatch(r"shared_[A-Za-z0-9_-]+", name)
            or inputs["apiId"] != "/providers/Microsoft.PowerApps/apis/" + name):
        raise ValueError("Use the exact runtime API name/ID from supported export; do not infer it.")
    if not re.fullmatch(r"cap_[A-Za-z0-9_]+", inputs["connectionReferenceLogicalName"]):
        raise ValueError("A cap_ solution connection-reference logical name is required.")
    for key in ("flowId", "connectionReferenceId"):
        if str(uuid.UUID(inputs[key])) != inputs[key]:
            raise ValueError(f"Canonical new deployment GUID required: {key}")
    if inputs["flowId"] == inputs["connectionReferenceId"]:
        raise ValueError("Flow and connection reference IDs must be distinct.")


def action(action_type, inputs, after=None, **extra):
    return {"type": action_type, "inputs": inputs, "runAfter": after or {}, **extra}


def after(name, *statuses):
    return {name: list(statuses) or ["Succeeded"]}


def skills_trigger():
    return {"type": "Request", "kind": "Skills", "inputs": {"schema": {
        "type": "object", "properties": {}, "required": [], "additionalProperties": False,
    }}}


def skills_response(field, body, run_after):
    return action("Response", {
        "statusCode": 200, "body": {field: body},
        "schema": {"type": "object", "properties": {field: {
            "title": field, "type": "string", "x-ms-content-hint": "TEXT",
            "x-ms-dynamically-added": True,
        }}},
    }, run_after, kind="Skills")


REGISTRY_API = "shared_new-5fcapstone-20registry-20read-5fe0e0e0e000000043"
REGISTRY_LIST = "Read_one_Registry_package_page"
REGISTRY_RESPONSE = "Respond_to_the_agent"
REGISTRY_LIMIT = 4
CANDIDATE_PAGE_SIZE = 20
CANDIDATE_COMMAND = "catalog candidates"


def configure_registry_lookup(clientdata):
    """Patch only the verified native draft shape; preserve its platform bindings."""
    properties = clientdata["properties"]
    definition = properties["definition"]
    actions = definition["actions"]
    if set(actions) != {REGISTRY_LIST, REGISTRY_RESPONSE}:
        raise ValueError("Expected the exact Registry draft skeleton; no overwrite.")
    if set(properties["connectionReferences"]) != {REGISTRY_API}:
        raise ValueError("Unexpected Registry draft connection aliases.")
    listing = actions[REGISTRY_LIST]
    host = listing["inputs"]["host"]
    if (host.get("apiId") != f"/providers/Microsoft.PowerApps/apis/{REGISTRY_API}"
            or host.get("operationId") != "ListRegistryPackages"
            or host.get("connectionName") != REGISTRY_API
            or listing["inputs"].get("parameters")):
        raise ValueError("Unexpected Registry list operation or caller-controlled parameters.")
    trigger, = definition["triggers"].values()
    response = actions[REGISTRY_RESPONSE]
    if (trigger["type"], trigger["kind"], response["type"], response["kind"]) != (
            "Request", "Skills", "Response", "Skills"):
        raise ValueError("Expected a synchronous agent flow skeleton.")
    if "Asynchronous" in (response.get("operationOptions") or ""):
        raise ValueError("Asynchronous responses are not eligible for the Curator.")
    schema = trigger["inputs"]["schema"]
    if schema.get("properties"):
        raise ValueError("Unexpected existing trigger inputs; no overwrite.")
    schema["properties"] = {"text": {
        "title": "query", "type": "string", "x-ms-content-hint": "TEXT",
        "x-ms-dynamically-added": True,
    }}
    schema["required"] = ["text"]

    default = {
        "tool": "ReadRegistryCatalog", "sourceApi": "/v1.0/copilot/admin/catalog/packages",
        "collectionState": "failed", "coverageStatus": "unknown",
        "deployedAgentCoverageStatus": "unknown", "records": [], "detail": None,
        "errors": [{"code": "RegistryLookupFailed"}],
    }
    q = "outputs('Normalize_query')"
    rows = f"body('{REGISTRY_LIST}')?['value']"
    ids = ("id", "displayName", "manifestId", "agentIdentityId", "appId", "type",
           "deployedTo", "availableTo", "isBlocked")
    fields = {k: f"@item()?['{k}']" for k in ids}
    list_timeout = {"limit": {"timeout": "PT35S"}}
    listing.update(runAfter={}, **list_timeout)
    listing["inputs"]["retryPolicy"] = {"type": "none"}
    envelope_expr = (
        "@setProperty(setProperty(setProperty(setProperty(setProperty(variables('Evidence'),"
        "'collectionState','succeeded'),'errors',json('[]')),'records',body('Project_shortlist')),"
        "'matchedOnReturnedPage',length(body('Filter_matches'))),'sourcePageHasContinuation',"
        f"not(empty(body('{REGISTRY_LIST}')?['@odata.nextLink'])))"
    )
    detail_key = "first(body('Project_shortlist'))?['id']"
    detail_wdl = {
        "host": {**host, "operationId": "GetRegistryPackageDetails"},
        "parameters": {"id": f"@{detail_key}"}, "retryPolicy": {"type": "none"},
    }
    detail_match = f"@equals(body('Read_detail')?['id'],{detail_key})"
    lookup = {
        REGISTRY_LIST: listing,
        "Filter_matches": action("Query", {"from": f"@{rows}", "where": (
            f"@or(equals(toLower(coalesce(item()?['id'],'')),{q}),"
            f"contains(toLower(coalesce(item()?['displayName'],'')),{q}))"
        )}, after(REGISTRY_LIST)),
        "Project_shortlist": action("Select", {
            "from": f"@take(body('Filter_matches'),{REGISTRY_LIMIT})", "select": fields,
        }, after("Filter_matches")),
        "Build_list_evidence": action("Compose", envelope_expr, after("Project_shortlist")),
        "Keep_list_evidence": action("SetVariable", {
            "name": "Evidence", "value": "@outputs('Build_list_evidence')",
        }, after("Build_list_evidence")),
        "If_single_match": {
            "type": "If", "runAfter": after("Keep_list_evidence"),
            "expression": ("@and(equals(length(body('Filter_matches')),1),"
                           f"not(empty({detail_key})))"),
            "actions": {
                "Read_detail": action("OpenApiConnection", detail_wdl, **list_timeout),
                "If_matching_detail": {
                    "type": "If", "runAfter": after("Read_detail"), "expression": detail_match,
                    "actions": {
                        "Set_detail": action("SetVariable", {"name": "Detail", "value": {
                            "id": "@body('Read_detail')?['id']",
                            "shortDescription": ("@take(coalesce(body('Read_detail')"
                                                 "?['shortDescription'],''),400)"),
                        }}),
                    },
                    "else": {"actions": {
                        "Detail_identity_mismatch": action("Compose", "RegistryDetailIdentityMismatch"),
                        "Keep_detail_identity_error": action("SetVariable", {
                            "name": "LookupError", "value": "@outputs('Detail_identity_mismatch')",
                        }, after("Detail_identity_mismatch")),
                    }},
                },
            }, "else": {"actions": {}},
        },
    }
    native_response = skills_response("evidenceJson", (
        "@string(setProperty(setProperty(setProperty(variables('Evidence'),'detail',"
        "if(empty(variables('Detail')),null,variables('Detail'))),'collectionState',"
        "if(empty(variables('LookupError')),variables('Evidence')?['collectionState'],"
        "if(equals(variables('Evidence')?['collectionState'],'failed'),'failed','partial'))),"
        "'errors',if(empty(variables('LookupError')),variables('Evidence')?['errors'],"
        "createArray(setProperty(json('{}'),'code',variables('LookupError'))))))"
    ), after("Keep_source_error", "Succeeded", "Skipped"))
    response["inputs"].update(native_response["inputs"])
    response["runAfter"] = native_response["runAfter"]
    definition["actions"] = {
        "Initialize_lookup": action("InitializeVariable", {"variables": [
            {"name": "Evidence", "type": "object", "value": default},
            {"name": "Detail", "type": "object", "value": {}},
            {"name": "LookupError", "type": "string", "value": ""},
        ]}),
        "Normalize_query": action("Compose", "@toLower(trim(coalesce(triggerBody()?['text'],'')))",
                                  after("Initialize_lookup")),
        "Search_registry": {
            "type": "If", "runAfter": after("Normalize_query"),
            "expression": f"@and(greaterOrEquals(length({q}),3),lessOrEquals(length({q}),128))",
            "actions": lookup, "else": {"actions": {
                "Keep_invalid_query": action("SetVariable", {
                    "name": "LookupError", "value": "RegistryQueryMustBe3To128Characters",
                }),
            }},
        },
        "Keep_source_error": action("SetVariable", {
            "name": "LookupError", "value": "RegistrySourceOrDetailFailed",
        }, after("Search_registry", "Failed", "TimedOut")),
        REGISTRY_RESPONSE: response,
    }
    return clientdata


def add_registry_candidate_route(clientdata):
    """Extend the saved lookup without changing its named search or tool schema."""
    definition = clientdata["properties"]["definition"]
    actions = definition["actions"]
    if set(actions) != {"Initialize_lookup", "Normalize_query", "Search_registry",
                       "Keep_source_error", REGISTRY_RESPONSE}:
        raise ValueError("Expected the exact Registry lookup; no candidate overwrite.")
    lookup = actions["Search_registry"]
    listing = lookup["actions"][REGISTRY_LIST]
    expected_host = {"apiId": f"/providers/Microsoft.PowerApps/apis/{REGISTRY_API}",
                     "operationId": "ListRegistryPackages", "connectionName": REGISTRY_API}
    if (listing["inputs"]["host"] != expected_host or listing["inputs"].get("parameters")
            or set(clientdata["properties"]["connectionReferences"]) != {REGISTRY_API}):
        raise ValueError("Unexpected Registry inventory route or connection.")
    query = "outputs('Normalize_query')"
    prefix = f"{CANDIDATE_COMMAND} page "
    rows = "body('Read_candidate_inventory')?['value']"
    key = "toLower(trim(coalesce(item()?['agentIdentityId'],'')))"
    kind = "toLower(coalesce(item()?['type'],''))"
    request_approval = ("and(equals(item()?['requestType'],'publish'),"
                        "equals(item()?['requestStatus'],'approved'))")
    page_size = CANDIDATE_PAGE_SIZE
    items = "body('Select_candidate_rows')"
    sorted_items = f"sort({items},'packageId')"
    page = "outputs('Candidate_page')"
    offset = f"mul(sub({page},1),{page_size})"
    projection = {
        "packageId": "@item()?['id']",
        "name": "@take(coalesce(item()?['displayName'],''),160)",
        "registryAgentIdentityId": f"@{key}",
        "basis": "creator-shared; no linked approval observed on returned Registry page",
        "isBlocked": "@item()?['isBlocked']",
        "requestStatus": "@item()?['requestStatus']",
        "risk": "unknown",
    }
    candidate_actions = {
        "Candidate_page": action("Compose", f"@if(equals({query},'{CANDIDATE_COMMAND}'),"
                                 f"1,int(last(split({query},' '))))"),
        "Read_candidate_inventory": {**listing, "runAfter": after("Candidate_page")},
        "Filter_approval_or_org_publication": action("Query", {"from": f"@{rows}", "where": (
            f"@or({request_approval},equals({kind},'lob'),equals({kind},'custom'))"
        )}, after("Read_candidate_inventory")),
        "Select_approval_identities": action("Select", {
            "from": "@body('Filter_approval_or_org_publication')", "select": f"@{key}",
        }, after("Filter_approval_or_org_publication")),
        "Filter_unlinked_lifecycle_rows": action("Query", {"from": f"@{rows}", "where": (
            f"@and(empty({key}),or(equals({kind},'shared'),"
            f"equals({kind},'lob'),equals({kind},'custom'),{request_approval}))"
        )}, after("Select_approval_identities")),
        "Filter_shared_candidates": action("Query", {"from": f"@{rows}", "where": (
            f"@and(equals({kind},'shared'),not(empty({key})),not(empty(item()?['id'])),"
            f"not(contains(body('Select_approval_identities'),{key})))"
        )}, after("Filter_unlinked_lifecycle_rows")),
        "Select_candidate_rows": action("Select", {
            "from": "@body('Filter_shared_candidates')", "select": projection,
        }, after("Filter_shared_candidates")),
        "Select_candidate_identities": action("Select", {
            "from": f"@{items}", "select": "@item()?['registryAgentIdentityId']",
        }, after("Select_candidate_rows")),
        "Keep_candidate_evidence": action("SetVariable", {"name": "Evidence", "value": {
            "tool": "ReadRegistryCatalog",
            "operation": "catalogCandidates",
            "sourceApi": "/v1.0/copilot/admin/catalog/packages",
            "collectionState": "succeeded",
            "coverageStatus": "unknown",
            "deployedAgentCoverageStatus": "unknown",
            "sourcePageHasContinuation": (
                "@not(empty(body('Read_candidate_inventory')?['@odata.nextLink']))"),
            "scope": "Creator-shared Registry records; unregistered agents are not covered",
            "unlinkedLifecycleRows": "@length(body('Filter_unlinked_lifecycle_rows'))",
            "approvalOrOrgPublicationRowsOnReturnedPage": (
                "@length(body('Filter_approval_or_org_publication'))"),
            "candidatePackageCountOnReturnedPage": f"@length({items})",
            "distinctCandidateIdentitiesOnReturnedPage": (
                "@length(union(body('Select_candidate_identities'),"
                "body('Select_candidate_identities')))"),
            "page": f"@{page}",
            "hasMoreCandidatePages": f"@greater(length({items}),add({offset},{page_size}))",
            "records": f"@take(skip({sorted_items},{offset}),{page_size})",
            "errors": [],
        }}, after("Select_candidate_identities")),
    }
    actions["Search_registry"] = {
        "type": "If", "runAfter": after("Normalize_query"),
        "expression": (f"@or(equals({query},'{CANDIDATE_COMMAND}'),"
                       f"startsWith({query},'{prefix}'))"),
        "actions": {
            "If_valid_candidate_page": {
                "type": "If", "runAfter": {},
                "expression": (f"@or(equals({query},'{CANDIDATE_COMMAND}'),"
                               f"contains(range(1,999),int(if(isInt(last(split({query},' '))),"
                               f"last(split({query},' ')),'0'))))"),
                "actions": candidate_actions,
                "else": {"actions": {
                    "Keep_invalid_candidate_page": action("SetVariable", {
                        "name": "LookupError", "value": "CandidatePageMustBe1To999",
                    }),
                }},
            },
        },
        "else": {"actions": {
            "Search_by_name_or_id": {**lookup, "runAfter": {}},
        }},
    }
    return clientdata


def build_registry_transport_draft():
    transport = registry.operations(load_connector("registry"))
    return {
        "kind": "registry_transport_only_authoring_draft",
        "tenantId": TENANT, "environmentId": ENVIRONMENT, "solution": SOLUTION,
        "botId": BOT, "connectorId": CONNECTORS["registry"],
        "connectionId": CONNECTIONS["registry"], "tool": "ReadRegistryCatalog",
        "workflowEmitted": False, "runtimeProved": False, "activationAuthorized": False,
        "budget": registry.budget(), "sourceOperations": transport,
        "authoringFragments": {
            "manual": skills_trigger(),
            "Respond_to_the_agent": skills_response(
                registry.RESPONSE_FIELD, "@string(variables('Registry_transport'))",
                after("Finalize_transport")),
        },
        "missingFragment": (
            "Finalize_transport is an undefined authoring seam. Translate and validate the "
            "fixture state machine locally first; do not import this draft. transportJson "
            "is a review-only envelope, not an agent tool response or a complete snapshot."
        ),
        "collectionOrder": [
            "Start with one fixed list call and no parameters.",
            "Validate each page and continuation; use the exact previous link once.",
            "Require a terminal page, consistent reported counts if present, and enough "
            "detail budget before any detail request.",
            "Read detail serially by validated listed IDs; stop at first failure or conflict.",
            "Report transport completion separately from evidence coverage; never set freshness.",
        ],
        "generationGates": [
            "Retain native initial-list, invalid-continuation and detail results. "
            "Prove a distinct second page if Graph supplies a real continuation.",
            "Obtain exact runtime apiId/apiName and parameter keys from supported native "
            "readback/export; verify the existing delegated connection and reference scope.",
            "Author and validate native collector control flow and Registry evidenceJson "
            "normalization. Never bind this transport-only response as the agent tool.",
        ],
        "deploymentGates": [
            "Use an authorized solution authoring route and verify saved OFF definition, "
            "synchronous response, no retries, source timeouts, payload limits, and response "
            "under 100 seconds for success, incomplete and failure cases.",
            "Separate approval for publication, new-agent binding, and native acceptance "
            "including allowed/denied reviewers and evidence handling.",
        ],
    }


def envelope():
    return {
        "tool": "ReadDefenderAgentEvidence",
        "sourceApi": "/v1.0/security/runHuntingQuery",
        "tenantId": TENANT,
        "scopeId": "AgentsInfo:latest-per-AgentId:non-deleted:7d:201-sentinel",
        "snapshotId": "@workflow()?['run']?['name']",
        "collectedAt": "@utcNow('yyyy-MM-ddTHH:mm:ssZ')",
        "freshnessExpiresAt": None, "freshnessPolicyReference": None,
        "collectionState": "failed", "coverageStatus": "unknown", "errors": [],
        "sourceResponse": None, "records": [], "defenderReportedRisk": None,
        "riskEvidenceStatus": "unavailable", "nativeRiskIndicators": None,
        "nativeRecommendations": None, "alertEvidenceStatus": "unavailable",
        "policyClassification": {
            "status": "not_evaluated", "policyReference": None, "value": None,
        },
    }


def response_schema():
    return {
        "type": "object", "required": ["schema", "results"],
        "properties": {
            "schema": {
                "type": "array", "items": {
                    "type": "object", "required": ["name"],
                    "properties": {"name": {"type": "string", "minLength": 1}},
                },
            },
            "results": {
                "type": "array", "maxItems": 201,
                "items": {
                    "type": "object", "required": ["AgentId", "Timestamp"],
                    "additionalProperties": False,
                    "properties": {
                        **{name: {} for name in PROJECTION},
                        "AgentId": {"type": "string", "minLength": 1, "pattern": "\\S"},
                        "Timestamp": {"type": "string", "minLength": 1},
                        "EntraAgentId": {"type": ["string", "null"]},
                    },
                },
            },
        },
    }


def build_defender(inputs):
    validate_inputs(inputs)
    operation = load_connector("defender")["paths"]["/v1.0/security/runHuntingQuery"]["post"]
    body = operation["parameters"][0]["schema"]["properties"]
    if (operation["operationId"] != "ReadDefenderConfiguration"
            or body["Query"]["enum"] != [QUERY] or body["Timespan"]["enum"] != ["P7D"]):
        raise ValueError("Connector contract changed; reassess before generating.")
    mapping = {
        "defenderAgentId": "AgentId", "sourceAgentId": "SourceAgentId",
        "defenderPlatform": "Platform", "defenderEntraObjectId": "EntraAgentId",
        "defenderObservedAt": "Timestamp", "defenderName": "AgentName",
        **{name: name for name in PROJECTION[6:]},
    }
    selected = {target: f"@item()?['{source}']" for target, source in mapping.items()}
    selected["rawSource"] = "@item()"
    cap = "greaterOrEquals(length(body('Validate_response')?['results']),201)"
    complete = (
        "@setProperty(setProperty(setProperty(setProperty(setProperty(variables('Evidence'),"
        "'records',body('Map_records')),'collectionState',if(" + cap
        + ",'partial','succeeded')),'coverageStatus',if(" + cap
        + ",'partial','complete')),'errors',if(" + cap
        + ",createArray(json('{\"stage\":\"hunting\",\"code\":\"query_row_cap\","
        "\"sourceId\":null,\"message\":\"201 sentinel reached; coverage is partial.\"}')),json('[]'))),"
        "'collectedAt',utcNow('yyyy-MM-ddTHH:mm:ssZ'))"
    )
    collect = {
        "Query_Defender": action("OpenApiConnection", {
            "host": {
                "apiId": inputs["apiId"], "connectionName": inputs["apiName"],
                "operationId": operation["operationId"],
            },
            "parameters": {"body": {"Query": QUERY, "Timespan": "P7D"}},
            "authentication": "@parameters('$authentication')",
            "retryPolicy": {"type": "none"},
        }, limit={"timeout": "PT60S"}),
        "Capture_response": action(
            "Compose", "@setProperty(variables('Evidence'),'sourceResponse',body('Query_Defender'))",
            after("Query_Defender")),
        "Keep_response": action("SetVariable", {
            "name": "Evidence", "value": "@outputs('Capture_response')",
        }, after("Capture_response")),
        "Validate_response": action("ParseJson", {
            "content": "@body('Query_Defender')", "schema": response_schema(),
        }, after("Keep_response")),
        "Column_names": action("Select", {
            "from": "@body('Validate_response')?['schema']", "select": "@item()?['name']",
        }, after("Validate_response")),
        "Validate_columns": {
            "type": "If", "runAfter": after("Column_names"),
            "expression": "@and(not(contains(body('Query_Defender'),'error'))," + ",".join(
                f"contains(body('Column_names'),'{name}')" for name in PROJECTION
            ) + ",equals(length(body('Column_names')),length(union(body('Column_names'),"
            "body('Column_names')))))",
            "actions": {
                "Map_records": action("Select", {
                    "from": "@body('Validate_response')?['results']", "select": selected,
                }),
                "Completed_evidence": action("Compose", complete, after("Map_records")),
                "Keep_completed_evidence": action("SetVariable", {
                    "name": "Evidence", "value": "@outputs('Completed_evidence')",
                }, after("Completed_evidence")),
            },
            "else": {"actions": {
                "Unverified_schema": action(
                    "Compose", "@setProperty(variables('Evidence'),'errors',createArray("
                    "json('{\"stage\":\"hunting\",\"code\":\"unverified_schema\","
                    "\"sourceId\":null,\"message\":\"Source error or missing/duplicate projected columns.\"}')))"),
                "Keep_unverified_schema": action("SetVariable", {
                    "name": "Evidence", "value": "@outputs('Unverified_schema')",
                }, after("Unverified_schema")),
            }},
        },
    }
    failure = (
        "@setProperty(setProperty(setProperty(setProperty(variables('Evidence'),"
        "'collectionState','failed'),'coverageStatus','unknown'),'records',json('[]')),"
        "'errors',createArray(setProperty(json('{\"stage\":\"hunting\","
        "\"code\":\"source_or_validation_failed\",\"sourceId\":null,"
        "\"message\":\"Source call or response validation failed; inspect the scoped run history.\"}'),"
        "'code',if(equals(actions('Collect')?['status'],'TimedOut'),"
        "'source_timeout','source_or_validation_failed'))))"
    )
    definition = {
        "$schema": "https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#",
        "contentVersion": "1.0.0.0",
        "parameters": {
            "$connections": {"defaultValue": {}, "type": "Object"},
            "$authentication": {"defaultValue": {}, "type": "SecureObject"},
        },
        "triggers": {"manual": skills_trigger()},
        "actions": {
            "Initialize_evidence": action("InitializeVariable", {"variables": [{
                "name": "Evidence", "type": "object", "value": envelope(),
            }]}),
            "Collect": {
                "type": "Scope", "actions": collect, "runAfter": after("Initialize_evidence"),
            },
            "Failure": {
                "type": "Scope", "runAfter": after("Collect", "Failed", "TimedOut"),
                "actions": {
                    "Failed_evidence": action("Compose", failure),
                    "Keep_failure": action("SetVariable", {
                        "name": "Evidence", "value": "@outputs('Failed_evidence')",
                    }, after("Failed_evidence")),
                },
            },
            "Respond_to_the_agent": skills_response(
                "evidenceJson", "@string(variables('Evidence'))",
                after("Failure", "Succeeded", "Skipped")),
        },
        "outputs": {},
    }
    clientdata = {
        "properties": {
            "connectionReferences": {inputs["apiName"]: {
                "impersonation": {}, "runtimeSource": "embedded",
                "connection": {
                    "name": inputs["connectionId"],
                    "connectionReferenceLogicalName": inputs["connectionReferenceLogicalName"],
                },
                "api": {"name": inputs["apiName"]},
            }},
            "definition": definition,
        }, "schemaVersion": "1.0.0.0",
    }
    return {
        "tenantId": TENANT, "environmentId": ENVIRONMENT, "solution": SOLUTION,
        "botId": BOT, "runtimeProved": False, "activationAuthorized": False,
        "budget": {
            "sourceTimeoutSeconds": 60, "responseTargetSeconds": 95,
            "nativeTimingAndTimeoutProofRequired": True,
        },
        "connection_reference": {
            "connectionreferenceid": inputs["connectionReferenceId"],
            "connectionreferencelogicalname": inputs["connectionReferenceLogicalName"],
            "connectionreferencedisplayname": "Catalog Curator Defender read",
            "connectionid": inputs["connectionId"], "connectorid": inputs["apiId"],
        },
        "workflow": {
            "workflowid": inputs["flowId"], "name": "ReadDefenderAgentEvidence",
            "category": 5, "type": 1, "primaryentity": "none", "statecode": 0, "statuscode": 1,
            "description": "Local draft/off source; fixed seven-day configuration evidence, no risk scoring.",
            "clientdata": json.dumps(clientdata, separators=(",", ":")),
        },
    }


def main():
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--defender-inputs", type=Path)
    mode.add_argument("--registry-transport-draft", action="store_true")
    mode.add_argument("--configure-registry-lookup", action="store_true",
                      help="Transform verified native draft clientdata from stdin; no network.")
    mode.add_argument("--add-registry-candidate-route", action="store_true",
                      help="Extend the existing Registry lookup clientdata; no network.")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if bool(args.defender_inputs) != bool(args.output):
        parser.error("--defender-inputs and --output must be supplied together")
    if args.defender_inputs:
        result = build_defender(json.loads(args.defender_inputs.read_text(encoding="utf-8-sig")))
        # Exclusive create preserves earlier preparations for reconciliation.
        with args.output.open("x", encoding="utf-8") as target:
            target.write(json.dumps(result, indent=2) + "\n")
        print("Prepared local draft/off Defender flow only; no native binding or execution.")
    elif args.configure_registry_lookup:
        print(json.dumps(configure_registry_lookup(json.load(sys.stdin)), separators=(",", ":")))
    elif args.add_registry_candidate_route:
        print(json.dumps(add_registry_candidate_route(json.load(sys.stdin)), separators=(",", ":")))
    elif args.registry_transport_draft:
        print(json.dumps(build_registry_transport_draft(), indent=2))
    else:
        print(json.dumps(readiness(), indent=2))


if __name__ == "__main__":
    main()
