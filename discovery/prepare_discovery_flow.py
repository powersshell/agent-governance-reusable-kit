"""Build the bounded, off-state native discovery/review flow; never deploy or run."""

import argparse
import json
from pathlib import Path
import uuid

from prepare_discovery import ENVIRONMENT, FIELDS, MAKER, MAKER_USER, SOLUTION, SOURCES, TENANT

RESOURCE = "https://example-org.crm.dynamics.com"
CONNECTOR = "/providers/Microsoft.PowerApps/apis/shared_commondataserviceforapps"
REFERENCE = "cap_DiscoveryMakerDataverse"
BOT = "e0e0e0e0-0000-4000-8000-000000000014"
TOOL_SCHEMA = "cap_discoveryproof.action.ObserveApprovedSources"
FLOW_ID = str(uuid.uuid5(uuid.UUID(TENANT), ENVIRONMENT + ":discovery-review-flow-v1"))
REPLACEMENT_FLOW_ID = str(uuid.uuid5(uuid.UUID(TENANT), ENVIRONMENT + ":discovery-review-flow-v2-replacement"))
REFERENCE_ID = str(uuid.uuid5(uuid.UUID(TENANT), ENVIRONMENT + ":discovery-connection-v1"))
TOOL_ID = str(uuid.uuid5(uuid.UUID(TENANT), ENVIRONMENT + ":discovery-review-tool-v1"))
OBSERVATIONS = {
    source: str(uuid.uuid5(uuid.UUID(TENANT), ENVIRONMENT + ":" + source))
    for source in SOURCES
}


def action(action_type, inputs, after=None, **extra):
    return {"type": action_type, "inputs": inputs, "runAfter": after or {}, **extra}


def succeeded(name):
    return {name: ["Succeeded"]}


def connector_action(operation, parameters, after=None):
    return action("OpenApiConnection", {
        "host": {
            "apiId": CONNECTOR, "connectionName": "shared_commondataserviceforapps",
            "operationId": operation,
        },
        "parameters": {"organization": RESOURCE, **parameters},
        "authentication": "@parameters('$authentication')",
        "retryPolicy": {"type": "none"},
    }, after)


def failure(code, message, after=None):
    return action("Terminate", {
        "runStatus": "Failed", "runError": {"code": code, "message": message},
    }, after)


def verification_marker(value):
    return action("AppendToArrayVariable", {"name": "Verified_observation_ids", "value": value})


def metadata_schema():
    properties = {
        field: {"type": ["string", "null"]} for field in FIELDS
    }
    properties.update({
        "botid": {"type": "string", "enum": list(SOURCES)},
        "name": {"type": "string", "minLength": 1, "maxLength": 160},
        "schemaname": {"type": "string", "minLength": 1, "maxLength": 160},
        "_ownerid_value": {"type": "string", "format": "uuid"},
        **{field: {"type": ["integer", "null"]} for field in (
            "authenticationmode", "authenticationtrigger", "accesscontrolpolicy",
        )},
    })
    return {
        "type": "object", "required": list(FIELDS),
        "properties": properties, "additionalProperties": False,
    }


def build(connection):
    if (connection["api_id"] != CONNECTOR
            or connection["environment_id"] != ENVIRONMENT
            or connection["creator_id"] != MAKER
            or connection["statuses"] != ["Connected"]
            or not connection["name"]
            or connection["id"] != CONNECTOR + "/connections/" + connection["name"]):
        raise ValueError("Current maker-owned connection metadata does not match the fixed scope")
    current = {field: f"@items('Reconcile_observations')?['{field}']" for field in FIELDS}
    canonical = (
        "@if(equals(items('Reconcile_observations')?['botid'],'" + SOURCES[0]
        + "'),'" + OBSERVATIONS[SOURCES[0]] + "','" + OBSERVATIONS[SOURCES[1]] + "')"
    )
    existing = "body('Read_owned_observation')"
    scope_checks = [
        f"equals({existing}?['_ownerid_value'],'{MAKER_USER}')",
        f"equals({existing}?['cap_tenantid'],'{TENANT}')",
        f"equals({existing}?['cap_environmentid'],'{ENVIRONMENT}')",
        f"equals({existing}?['cap_sourcebotid'],items('Reconcile_observations')?['botid'])",
        f"equals({existing}?['cap_governanceobservationid'],outputs('Canonical_id'))",
    ]
    update = connector_action("UpdateRecordWithOrganization", {
        "entityName": "cap_governanceobservations",
        "recordId": "@outputs('Canonical_id')",
        "item/cap_name": "@outputs('Current_metadata')?['name']",
        "item/cap_sourceschema": "@outputs('Current_metadata')?['schemaname']",
        "item/cap_metadatajson": "@string(outputs('Current_metadata'))",
        # Native hashing has not been verified. Never retain a digest for replaced JSON.
        "item/cap_sourcehash": None,
        "item/cap_observedat": "@outputs('Captured_at')",
        "item/cap_reviewstate": (
            "@if(equals(body('Parse_previous_metadata'),outputs('Current_metadata')),"
            "'needs_business_evidence','source_changed_needs_business_evidence')"
        ),
    }, succeeded("Parse_previous_metadata"))
    read_parameters = {
        "entityName": "cap_governanceobservations", "recordId": "@outputs('Canonical_id')",
        "$select": (
            "cap_governanceobservationid,_ownerid_value,cap_tenantid,cap_environmentid,"
            "cap_sourcebotid,cap_metadatajson,cap_sourcehash,cap_reviewstate,cap_observedat"
        ),
    }
    readback = "body('Read_written_observation')"
    written_checks = [
        check.replace(existing, readback) for check in scope_checks
    ] + [
        f"equals({readback}?['cap_metadatajson'],string(outputs('Current_metadata')))",
        f"equals({readback}?['cap_sourcehash'],null)",
        f"equals(ticks({readback}?['cap_observedat']),ticks(outputs('Captured_at')))",
        f"equals({readback}?['cap_reviewstate'],"
        "if(equals(body('Parse_previous_metadata'),outputs('Current_metadata')),"
        "'needs_business_evidence','source_changed_needs_business_evidence'))",
    ]
    loop_actions = {
        "Canonical_id": action("Compose", canonical),
        "Current_metadata": action("Compose", current, succeeded("Canonical_id")),
        "Read_owned_observation": connector_action(
            "GetItemWithOrganization", read_parameters, succeeded("Current_metadata")),
        "Check_owned_observation": {
            "type": "If", "expression": "@and(" + ",".join(scope_checks) + ")",
            "runAfter": succeeded("Read_owned_observation"),
            "actions": {
                "Parse_previous_metadata": action("ParseJson", {
                    "content": "@json(body('Read_owned_observation')?['cap_metadatajson'])",
                    "schema": metadata_schema(),
                }),
                "Write_review_metadata": update,
                "Read_written_observation": connector_action(
                    "GetItemWithOrganization", read_parameters, succeeded("Write_review_metadata")),
                "Check_written_observation": {
                    "type": "If", "expression": "@and(" + ",".join(written_checks) + ")",
                    "runAfter": succeeded("Read_written_observation"),
                    "actions": {"Record_verified_id": verification_marker("@outputs('Canonical_id')")},
                    "else": {"actions": {
                        "Readback_failed": verification_marker(
                            "@concat('readback_mismatch:',outputs('Canonical_id'))"),
                    }},
                },
            },
            "else": {"actions": {
                "Observation_scope_failed": verification_marker(
                    "@concat('observation_scope_mismatch:',outputs('Canonical_id'))"),
            }},
        },
    }
    collection = {
        "Read_approved_sources": connector_action("ListRecordsWithOrganization", {
            "entityName": "bots", "$select": ",".join(FIELDS),
            "$filter": " or ".join("botid eq " + source for source in SOURCES),
            "$top": 3,
        }),
        "Select_source_metadata": action("Select", {
            "from": "@body('Read_approved_sources')?['value']",
            "select": {field: f"@item()?['{field}']" for field in FIELDS},
        }, succeeded("Read_approved_sources")),
        "Validate_source_metadata": action("ParseJson", {
            "content": "@body('Select_source_metadata')",
            "schema": {
                "type": "array", "minItems": 2, "maxItems": 2, "items": metadata_schema(),
            },
        }, succeeded("Select_source_metadata")),
        "Captured_at": action(
            "Compose", "@utcNow('yyyy-MM-ddTHH:mm:ssZ')", succeeded("Validate_source_metadata")),
        "Check_distinct_sources": {
            "type": "If",
            "expression": (
                "@not(equals(first(body('Validate_source_metadata'))?['botid'],"
                "last(body('Validate_source_metadata'))?['botid']))"
            ),
            "runAfter": succeeded("Captured_at"),
            "actions": {
                "Reconcile_observations": {
                    "type": "Foreach", "foreach": "@body('Validate_source_metadata')",
                    "actions": loop_actions, "runAfter": {},
                    "runtimeConfiguration": {"concurrency": {"repetitions": 1}},
                },
                "Check_complete_capture": {
                    "type": "If", "runAfter": succeeded("Reconcile_observations"),
                    "expression": (
                        "@and(equals(length(variables('Verified_observation_ids')),2),"
                        + ",".join(
                            f"contains(variables('Verified_observation_ids'),'{value}')"
                            for value in OBSERVATIONS.values()) + ")"
                    ),
                    "actions": {},
                    "else": {"actions": {
                        "Capture_incomplete": failure(
                            "ObservationVerificationFailed",
                            "Ownership/scope or written evidence failed verification. Capture is incomplete."),
                    }},
                },
            },
            "else": {"actions": {
                "Sources_unavailable": failure(
                    "SourceScopeIncomplete", "Exactly two distinct approved sources are required."),
            }},
        },
    }
    result = {
        "scope": "two-approved-sandbox-agents", "tenant_id": TENANT,
        "environment_id": ENVIRONMENT, "observed_at": "@outputs('Captured_at')",
        "flow_run_id": "@workflow()?['run']?['name']",
        "source_records": "@body('Validate_source_metadata')",
        "observation_ids": list(OBSERVATIONS.values()),
        "requires_business_evidence": True, "approval_granted": False,
        "source_digest_status": "not_computed_by_native_flow",
    }
    definition = {
        "$schema": "https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#",
        "contentVersion": "1.0.0.0",
        "parameters": {
            "$connections": {"defaultValue": {}, "type": "Object"},
            "$authentication": {"defaultValue": {}, "type": "SecureObject"},
        },
        "triggers": {"manual": {
            "type": "Request", "kind": "Skills",
            "inputs": {"schema": {
                "type": "object", "properties": {}, "required": [], "additionalProperties": False,
            }},
        }},
        "actions": {
            "Initialize_verified_ids": action("InitializeVariable", {"variables": [{
                "name": "Verified_observation_ids", "type": "array", "value": [],
            }]}),
            "Discover_and_reconcile": {
                "type": "Scope", "actions": collection, "runAfter": succeeded("Initialize_verified_ids"),
            },
            "Capture_result": action("Compose", result, succeeded("Discover_and_reconcile")),
            "Respond_to_the_agent": action("Response", {
                "statusCode": 200,
                "body": {"result_json": "@string(outputs('Capture_result'))"},
                "schema": {"type": "object", "properties": {"result_json": {
                    "title": "result_json", "type": "string", "x-ms-content-hint": "TEXT",
                    "x-ms-dynamically-added": True,
                }}},
            }, succeeded("Capture_result"), kind="Skills"),
            "Discovery_failed": failure(
                "DiscoveryUnavailable",
                "Discovery/reconciliation failed or was partial. No complete observation or approval is established.",
                {"Discover_and_reconcile": ["Failed", "TimedOut"]}),
        },
        "outputs": {},
    }
    clientdata = {
        "properties": {
            "connectionReferences": {"shared_commondataserviceforapps": {
                "impersonation": {}, "runtimeSource": "embedded",
                "connection": {"name": connection["name"], "connectionReferenceLogicalName": REFERENCE},
                "api": {"name": "shared_commondataserviceforapps"},
            }},
            "definition": definition,
        },
        "schemaVersion": "1.0.0.0",
    }
    return {
        "contract_revision": 2,
        "revision_reason": "Synchronous Skills response cannot use Request-trigger concurrency control.",
        "tenant_id": TENANT, "environment_id": ENVIRONMENT, "solution": SOLUTION,
        "flow_id": FLOW_ID, "reference_id": REFERENCE_ID, "tool_id": TOOL_ID,
        "connection_reference": {
            "connectionreferenceid": REFERENCE_ID, "connectionreferencelogicalname": REFERENCE,
            "connectionreferencedisplayname": "Capstone Discovery maker Dataverse",
            "connectionid": connection["name"], "connectorid": CONNECTOR,
            "description": "Bounded pilot metadata/own-observation path; no approval authority.",
        },
        "workflow": {
            "workflowid": FLOW_ID, "name": "Capstone - Observe approved agents for review",
            "category": 5, "type": 1, "primaryentity": "none", "statecode": 0, "statuscode": 1,
            "description": "Draft/off. Two fixed sources, nine fields, existing owned observations only. No SHA-256 computed.",
            "clientdata": json.dumps(clientdata, separators=(",", ":")),
        },
        "tool": {
            "botcomponentid": TOOL_ID, "name": "Observe approved pilot agents",
            "schemaname": TOOL_SCHEMA, "componenttype": 9, "language": 1033,
            "statecode": 1, "statuscode": 2,
            "parentbotid@odata.bind": f"/bots({BOT})",
            "data": (
                "kind: TaskDialog\nmodelDisplayName: Observe approved pilot agents\n"
                "modelDescription: Collect fixed pilot metadata and prepare owned observations for review. "
                "No business facts or approval. Off-state flow; runtime proof still required.\n"
                "outputs:\n  - propertyName: result_json\n"
                f"action:\n  kind: InvokeFlowTaskAction\n  flowId: {FLOW_ID}\noutputMode: All\n"
            ),
        },
        "runtime_proved": False, "activation_authorized": False, "model_runs_authorized": 0,
        "digest_boundary": "Native flow clears sourcehash when replacing JSON; do not claim Python SHA-256 parity or approve unhashed evidence.",
    }


def build_replacement(connection):
    plan = build(connection)
    plan["replaces_flow_id"] = FLOW_ID
    plan["flow_id"] = REPLACEMENT_FLOW_ID
    plan["workflow"]["workflowid"] = REPLACEMENT_FLOW_ID
    plan["workflow"]["name"] += " v2"
    plan["tool"]["data"] = plan["tool"]["data"].replace(FLOW_ID, REPLACEMENT_FLOW_ID)
    return plan


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--replacement", action="store_true")
    args = parser.parse_args()
    directory = Path(__file__).resolve().parents[1] / ".local-data"
    target = directory / ("discovery-native-flow-replacement-preparation.json" if args.replacement
                          else "discovery-native-flow-preparation-v2.json")
    if target.exists():
        raise FileExistsError("Preserve existing native flow preparation; do not rebuild blindly")
    receipt = json.loads((directory / "pilot-user-native-connections-created-20261104.json").read_text())
    if (receipt["tenant_id"] != TENANT or receipt["actual_actor_id"] != MAKER
            or receipt["environment_id"] != ENVIRONMENT
            or receipt["native_dataverse_connection_count"] != 1):
        raise ValueError("Exactly one independently inspected maker connection required")
    builder = build_replacement if args.replacement else build
    plan = builder(receipt["native_dataverse_connections"][0])
    target.write_text(json.dumps(plan, indent=2) + "\n", encoding="utf-8")
    print("Prepared off-state flow/inactive tool; no cloud writes or runtime proof.")


if __name__ == "__main__":
    main()
