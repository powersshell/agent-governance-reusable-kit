"""Prepare the existing workbench's Off review definition; never deploy or run."""

import argparse
from copy import deepcopy
import hashlib
import json
from pathlib import Path
import re

import kit_paths  # noqa: F401  (adds ../../discovery to sys.path)
from prepare_discovery import ENVIRONMENT, TENANT
from prepare_discovery_flow import action, connector_action as discovery_connector_action, failure, succeeded
from prepare_work_surface_app import FIELDS, MARKER, SOURCES

ACTOR = "e0e0e0e0-0000-4000-8000-000000000005"
USER = "e0e0e0e0-0000-4000-8000-000000000006"
FLOW = "e0e0e0e0-0000-4000-8000-000000000018"
APPROVALS = "/providers/Microsoft.PowerApps/apis/shared_approvals"
CASE_COLUMNS = (
    "activityid,subject,category,subcategory,description,statecode,statuscode,"
    "_ownerid_value,_createdby_value,createdon"
)


def connector_action(operation, parameters, after=None):
    result = discovery_connector_action(operation, parameters, after)
    # The current authoring contract rejects the Flow API's read-injected auth placeholder.
    del result["inputs"]["authentication"]
    return result


def conjunction(*expressions):
    return "@and(" + ",".join(expressions) + ")"


def condition(expression, yes, no, after=None):
    return {
        "type": "If", "expression": expression, "actions": yes,
        "else": {"actions": no}, "runAfter": after or {},
    }


def rejected_review(code, message):
    # Terminate here would bypass the finalizer that projects Needs attention and fails the run.
    return action("Compose", {"reviewAccepted": False, "code": code, "message": message})


def case_read(after=None):
    return connector_action("GetItemWithOrganization", {
        "entityName": "tasks", "recordId": "@body('Validate_trigger')?['activityid']",
        "$select": CASE_COLUMNS, "x-ms-odata-metadata-full": True,
    }, after)


def case_write(read, status, description, after=None):
    completed = status in ("Approve", "Reject")
    return connector_action("UpdateOnlyRecordWithOrganization", {
        "entityName": "tasks", "recordId": "@body('Validate_trigger')?['activityid']",
        "If-Match": f"@body('{read}')?['@odata.etag']",
        "item/subcategory": status,
        "item/description": description,
        "item/statecode": 1 if completed else 0,
        "item/statuscode": 5 if completed else 7 if status == "Needs attention" else 3,
    }, after)


def owned_case(read):
    value = f"body('{read}')"
    return [
        f"equals({value}?['activityid'],body('Validate_trigger')?['activityid'])",
        f"equals({value}?['category'],'{MARKER}')",
        f"equals({value}?['_ownerid_value'],'{USER}')",
        f"equals({value}?['_createdby_value'],'{USER}')",
        f"equals({value}?['subject'],body('Validate_trigger')?['subject'])",
        "startsWith(body('Validate_trigger')?['subject'],'Demo agent review | ')",
        f"not(empty({value}?['@odata.etag']))",
        f"not(equals({value}?['@odata.etag'],'*'))",
    ]


def pending_case(read):
    value = f"body('{read}')"
    return owned_case(read) + [
        f"equals({value}?['subcategory'],'Approval pending')",
        f"equals({value}?['statecode'],0)",
        f"equals({value}?['statuscode'],3)",
        f"equals({value}?['description'],string(outputs('Pending_packet')))",
        f"equals({value}?['createdon'],outputs('Original_case')?['createdon'])",
    ]


def intake_schema():
    keys = (
        "sourceAgentId", "businessPurpose", "businessOutcome",
        "usageBoundary", "declaredDataAccess", "declaredAutonomy", "declaredPeopleDecisions",
    )
    properties = {
        key: {"type": "string", "minLength": 1, "maxLength": field[2]}
        for key, field in zip(keys, FIELDS)
    }
    properties["sourceAgentId"]["enum"] = list(SOURCES)
    properties["declaredPeopleDecisions"]["enum"] = ["yes", "no", "unknown"]
    properties["contractVersion"] = {"type": "integer", "enum": [1]}
    required = list(properties)
    # Historical v1 cases retain their measure; new intake need not supply one.
    properties["successMeasure"] = {"type": "string", "maxLength": 2000}
    return {
        "type": "object", "required": required, "properties": properties,
        "additionalProperties": False,
    }


def decision_schema(native):
    schema = deepcopy(native["result"]["schema"])
    schema["required"] = ["name", "outcome", "responses", "completionDate"]
    for field in ("name", "completionDate"):
        schema["properties"][field]["minLength"] = 1
    schema["properties"]["outcome"]["enum"] = ["Approve", "Reject"]
    responses = schema["properties"]["responses"]
    responses.update(minItems=1, maxItems=1)
    response = responses["items"]
    response["required"] = ["responder", "approverResponse", "responseDate"]
    response["properties"]["approverResponse"]["enum"] = ["Approve", "Reject"]
    responder = response["properties"]["responder"]
    responder["required"] = ["id", "tenantId"]
    responder["properties"]["id"]["enum"] = [ACTOR]
    responder["properties"]["tenantId"]["enum"] = [TENANT]
    return schema


def validate_metadata(basic, callback, api, tables):
    for receipt in (basic, callback, tables):
        contexts = receipt.get("contexts", [receipt.get("context", {})])
        if not contexts or any(
            item.get("tenant_id") != TENANT or item.get("caller_object_id") != ACTOR
            for item in contexts
        ):
            raise ValueError("Native schema evidence has the wrong tenant or caller")
    if basic.get("status") != "complete" or basic.get("connection_name") != "e0e0e0e0000040008000000000000040":
        raise ValueError("The exact owned Basic approval metadata is required")
    inputs = basic["schemas"]["webhookInputs"]
    if inputs["entityType"] != "Basic" or not {
        "title", "assignedTo", "enableNotifications", "enableReassignment",
    }.issubset(inputs["schema"]["properties"]):
        raise ValueError("Native approval inputs differ")
    output = callback["result"]
    if output["entityType"] != "Basic" or output["metadataType"] != "WebhookOutputs":
        raise ValueError("The current Basic callback schema is required")
    props = output["schema"]["properties"]
    if not {"name", "outcome", "responses", "completionDate"}.issubset(props):
        raise ValueError("Native approval response correlation fields are missing")
    table = tables["table"]
    fields = {item["LogicalName"]: item["IsValidForUpdate"] for item in tables["fields"]}
    if (
        table["LogicalName"] != "task" or table["EntitySetName"] != "tasks"
        or table["OwnershipType"] != "UserOwned"
        or table["IsOptimisticConcurrencyEnabled"] is not True
        or any(fields.get(name) is not True for name in ("description", "subcategory", "statecode", "statuscode"))
    ):
        raise ValueError("Task update-only/concurrency prerequisites are not established")
    options = {
        item["name"]: {option["value"]: option["label"] for option in item["options"]}
        for item in tables["options"]
    }
    if options["message"].get(1) != "Added" or options["scope"].get(1) != "User":
        raise ValueError("Native create-only/user-scope options differ")
    operations = {
        operation.get("operationId"): operation
        for methods in api["properties"]["swagger"]["paths"].values()
        for operation in methods.values() if isinstance(operation, dict)
    }
    update = operations["UpdateOnlyRecordWithOrganization"]
    if not any(item.get("name") == "If-Match" and item.get("required") is True
               for item in update["parameters"]):
        raise ValueError("The native update-only action must support required If-Match")
    if "SubscribeWebhookTrigger" not in operations:
        raise ValueError("The native Dataverse event trigger is required")


def build(basic, callback, api, tables, reviewer_upn):
    validate_metadata(basic, callback, api, tables)
    if not re.fullmatch(r"[^@\s]+@[^@\s]+", reviewer_upn):
        raise ValueError("Supply the verified existing reviewer's UPN")
    run_id = "@workflow()?['run']?['name']"
    pending = {
        "contractVersion": 1, "intake": "@body('Parse_intake')",
        "workflow": {
            "state": "Approval pending", "flowRunId": run_id, "startedAt": "@utcNow()",
            "singleOperatorDemo": True, "authoritativePolicyDecision": False,
        },
        "sourceSnapshot": "@outputs('Source_snapshot')",
    }
    decision = {
        "contractVersion": 1, "intake": "@body('Parse_intake')",
        "workflow": {
            "state": "@body('Validate_decision')?['outcome']", "flowRunId": run_id,
            "singleOperatorDemo": True, "authoritativePolicyDecision": False,
            "approvalId": "@body('Validate_decision')?['name']",
            "completedAt": "@body('Validate_decision')?['completionDate']",
            "responderId": "@first(body('Validate_decision')?['responses'])?['responder']?['id']",
            "responderTenantId": "@first(body('Validate_decision')?['responses'])?['responder']?['tenantId']",
        },
        "sourceSnapshot": "@outputs('Source_snapshot')",
    }
    approval = action("OpenApiConnectionWebhook", {
        "host": {
            "apiId": APPROVALS, "connectionName": "shared_approvals",
            "operationId": "StartAndWaitForAnApproval",
        },
        "parameters": {
            "approvalType": "Basic", "WebhookApprovalCreationInput/assignedTo": reviewer_upn,
            "WebhookApprovalCreationInput/title": (
                "@outputs('Original_case')?['subject']"
            ),
            "WebhookApprovalCreationInput/details": (
                "@concat('Private single-operator demo. This decision does not publish an agent "
                "or activate policy authority. Maker declarations below are not verified classification.',"
                "decodeUriComponent('%0A%0A'),"
                "'Review the case and native agent evidence before deciding. Case: ',"
                "body('Validate_trigger')?['activityid'],decodeUriComponent('%0A'),'Source: ',"
                "body('Parse_intake')?['sourceAgentId'],decodeUriComponent('%0A%0A'),'```json',"
                "decodeUriComponent('%0A'),replace(outputs('Original_case')?['description'],'`','\\u0060'),"
                "decodeUriComponent('%0A'),'```')"
            ),
            "WebhookApprovalCreationInput/enableNotifications": True,
            "WebhookApprovalCreationInput/enableReassignment": False,
        },
        "retryPolicy": {"type": "none"},
    })
    approval["limit"] = {"timeout": "PT30M"}
    final = case_write(
        "Read_case_after_decision", "@body('Validate_decision')?['outcome']",
        "@string(outputs('Decision_packet'))", succeeded("Decision_packet"),
    )
    final["inputs"]["parameters"].update({"item/statecode": 1, "item/statuscode": 5})
    decision_actions = {
        "Decision_packet": action("Compose", decision),
        "Project_decision": final,
        "Read_final_case": case_read(succeeded("Project_decision")),
        "Verify_final_projection": condition(
            conjunction(*owned_case("Read_final_case"),
                "equals(body('Read_final_case')?['subcategory'],body('Validate_decision')?['outcome'])",
                "equals(body('Read_final_case')?['statecode'],1)",
                "equals(body('Read_final_case')?['statuscode'],5)",
                "equals(body('Read_final_case')?['description'],string(outputs('Decision_packet')))"),
            {"Projection_verified": action("Compose", {
                "caseId": "@body('Validate_trigger')?['activityid']",
                "approvalId": "@body('Validate_decision')?['name']",
                "outcome": "@body('Validate_decision')?['outcome']",
                "policyAuthorityActivated": False,
            })},
            {"Final_projection_mismatch": rejected_review(
                "ProjectionReadbackMismatch", "Native Task projection readback differs; inspect this run.")},
            succeeded("Read_final_case"),
        ),
    }
    review_actions = {
        "Native_review": approval,
        "Validate_decision": action("ParseJson", {
            "content": "@body('Native_review')", "schema": decision_schema(callback),
        }, succeeded("Native_review")),
        "Read_case_after_decision": case_read(succeeded("Validate_decision")),
        "Read_source_after_decision": connector_action("GetItemWithOrganization", {
            "entityName": "bots", "recordId": "@body('Parse_intake')?['sourceAgentId']",
            "$select": "botid,name,modifiedon",
        }, succeeded("Read_case_after_decision")),
        "Check_fresh_decision": condition(
            conjunction(*pending_case("Read_case_after_decision"),
                "equals(body('Read_source_after_decision')?['botid'],outputs('Source_snapshot')?['botid'])",
                "equals(body('Read_source_after_decision')?['modifiedon'],outputs('Source_snapshot')?['modifiedon'])",
                "equals(body('Read_source_after_decision')?['name'],outputs('Source_snapshot')?['name'])",
                "equals(body('Validate_decision')?['title'],outputs('Original_case')?['subject'])",
                "equals(body('Validate_decision')?['outcome'],first(body('Validate_decision')?['responses'])?['approverResponse'])"),
            decision_actions,
            {"Stale_or_unbound_decision": rejected_review(
                "ReviewEvidenceChanged", "Case/source evidence or native decision binding changed; no decision projected.")},
            succeeded("Read_source_after_decision"),
        ),
    }
    intake_actions = {
        "Original_case": action("Compose", "@body('Read_case')"),
        "Parse_intake": action("ParseJson", {
            "content": "@outputs('Original_case')?['description']", "schema": intake_schema(),
        }, succeeded("Original_case")),
        "Read_source": connector_action("GetItemWithOrganization", {
            "entityName": "bots", "recordId": "@body('Parse_intake')?['sourceAgentId']",
            "$select": "botid,name,modifiedon",
        }, succeeded("Parse_intake")),
        "Validate_source": action("ParseJson", {
            "content": "@body('Read_source')",
            "schema": {
                "type": "object", "required": ["botid", "name", "modifiedon"],
                "properties": {
                    "botid": {"type": "string", "enum": list(SOURCES)},
                    "name": {"type": "string", "minLength": 1},
                    "modifiedon": {"type": "string", "minLength": 1},
                },
            },
        }, succeeded("Read_source")),
        "Source_snapshot": action("Compose", {
            "botid": "@body('Validate_source')?['botid']",
            "name": "@body('Validate_source')?['name']",
            "modifiedon": "@body('Validate_source')?['modifiedon']",
        }, succeeded("Validate_source")),
        "Pending_packet": action("Compose", pending, succeeded("Source_snapshot")),
        "Claim_case": case_write(
            "Read_case", "Approval pending", "@string(outputs('Pending_packet'))", succeeded("Pending_packet")),
        "Read_pending_case": case_read(succeeded("Claim_case")),
        "Verify_pending_case": condition(
            conjunction(*pending_case("Read_pending_case"),
                "equals(outputs('Source_snapshot')?['botid'],body('Parse_intake')?['sourceAgentId'])"),
            review_actions,
            {"Pending_projection_mismatch": rejected_review(
                "PendingReadbackMismatch", "Pending case was not confirmed; no approval is requested.")},
            succeeded("Read_pending_case"),
        ),
    }
    initial = owned_case("Read_case") + [
        "equals(body('Read_case')?['subcategory'],'Submitted')",
        "equals(body('Read_case')?['statecode'],0)",
        "equals(body('Read_case')?['statuscode'],2)",
    ]
    safe_original = "actions('Original_case')?['outputs']"
    safe_pending = "actions('Pending_packet')?['outputs']"
    attention = {
        "contractVersion": 1,
        "originalIntake": f"@{safe_original}?['description']",
        "workflow": {
            "state": "Needs attention", "flowRunId": run_id, "observedAt": "@utcNow()",
            "singleOperatorDemo": True, "authoritativePolicyDecision": False,
            "reason": "Review failed, timed out or failed a correlation/freshness check. Do not retry approval creation. Inspect the native flow run and Approvals.",
        },
    }
    attention_actions = {
        "Attention_packet": action("Compose", attention),
        "Mark_needs_attention": case_write(
            "Read_attention_case", "Needs attention", "@string(outputs('Attention_packet'))",
            succeeded("Attention_packet")),
    }
    catch = {
        "Read_attention_case": case_read(),
        "Check_attention_ownership": condition(
            conjunction(*owned_case("Read_attention_case"),
                f"equals({safe_original}?['activityid'],body('Validate_trigger')?['activityid'])",
                "equals(body('Read_attention_case')?['statecode'],0)",
                f"or(and(equals(body('Read_attention_case')?['subcategory'],'Submitted'),"
                f"equals(body('Read_attention_case')?['description'],{safe_original}?['description'])),"
                "and(equals(body('Read_attention_case')?['subcategory'],'Approval pending'),"
                f"equals(body('Read_attention_case')?['description'],string({safe_pending}))))"),
            attention_actions,
            {"Attention_conflict": action("Compose",
                "Case is no longer this run's unchanged intake/pending projection; no overwrite attempted.")},
            succeeded("Read_attention_case"),
        ),
        "Review_failed": failure(
            "ReviewIncomplete", "Review incomplete. Inspect native run and case; never automatically recreate an approval.",
            succeeded("Check_attention_ownership")),
    }
    return {
        "$schema": "https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#",
        "contentVersion": "1.0.0.0",
        "parameters": {
            "$connections": {"defaultValue": {}, "type": "Object"},
            "$authentication": {"defaultValue": {}, "type": "SecureObject"},
        },
        "triggers": {
            "When_demo_case_is_added": {
                "type": "OpenApiConnectionWebhook",
                "inputs": {
                    "host": {
                        "apiId": "/providers/Microsoft.PowerApps/apis/shared_commondataserviceforapps",
                        "connectionName": "shared_commondataserviceforapps",
                        "operationId": "SubscribeWebhookTrigger",
                    },
                    "parameters": {
                        "subscriptionRequest/message": 1, "subscriptionRequest/entityname": "task",
                        "subscriptionRequest/scope": 1,
                        "subscriptionRequest/filterexpression": (
                            f"category eq '{MARKER}' and subcategory eq 'Submitted' and statecode eq 0"
                        ),
                    },
                    "retryPolicy": {"type": "none"},
                },
                "runtimeConfiguration": {"concurrency": {"runs": 1}},
            },
        },
        "actions": {
            "Validate_trigger": action("ParseJson", {
                "content": "@triggerBody()", "schema": {
                    "type": "object", "required": ["activityid", "subject"],
                    "properties": {
                        "activityid": {"type": "string", "format": "uuid"},
                        "subject": {
                            "type": "string", "minLength": 56, "maxLength": 56,
                        },
                    },
                },
            }),
            "Review_processing": {
                "type": "Scope", "runAfter": succeeded("Validate_trigger"), "actions": {
                    "Read_case": case_read(),
                    "Validate_case_shape": action("ParseJson", {
                        "content": {
                            "caseId": "@body('Read_case')?['activityid']",
                            "etag": "@body('Read_case')?['@odata.etag']",
                            "createdOn": "@body('Read_case')?['createdon']",
                            "description": "@body('Read_case')?['description']",
                        },
                        "schema": {
                            "type": "object",
                            "required": ["caseId", "etag", "createdOn", "description"],
                            "properties": {
                                name: {"type": "string", "minLength": 1}
                                for name in ("caseId", "etag", "createdOn", "description")
                            },
                        },
                    }, succeeded("Read_case")),
                    "Check_new_owned_case": condition(
                        conjunction(*initial), intake_actions, {
                            "Ignored_case_reason": action("Compose",
                                "Duplicate, changed or out-of-scope case; no approval request or write."),
                            "Ignore_case": action("Terminate", {"runStatus": "Cancelled"},
                                                  succeeded("Ignored_case_reason")),
                        }, succeeded("Validate_case_shape")),
                },
            },
            "Handle_review_result": {
                "type": "Scope", "runAfter": {"Review_processing": ["Succeeded", "Failed", "TimedOut"]},
                "actions": {
                    "Check_review_completed": condition(
                        "@not(equals(actions('Projection_verified')?['status'],'Succeeded'))",
                        catch, {},
                    ),
                },
            },
        },
        "outputs": {},
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--metadata-directory", type=Path, required=True)
    parser.add_argument("--reviewer-upn", required=True)
    parser.add_argument("--output-directory", type=Path, required=True)
    args = parser.parse_args()
    files = [
        "work-surface-approvals-dynamic-schema-20261209-01.json",
        "work-surface-approvals-webhook-output-20261209-01.json",
        "work-surface-dataverse-api-20261209-01.json",
        "work-surface-dataverse-review-metadata-20261209-02.json",
    ]
    evidence = [json.loads((args.metadata_directory / name).read_text(encoding="utf-8-sig"))
                for name in files]
    definition = build(*evidence, args.reviewer_upn)
    args.output_directory.mkdir(parents=True, exist_ok=False)
    content = json.dumps(definition, indent=2) + "\n"
    (args.output_directory / "definition.json").write_text(content, encoding="utf-8", newline="\n")
    manifest = {
        "workflow_id": FLOW, "tenant_id": TENANT, "environment_id": ENVIRONMENT,
        "definition_sha256": hashlib.sha256(content.encode("utf-8")).hexdigest(),
        "metadata_sources": {
            name: hashlib.sha256((args.metadata_directory / name).read_bytes()).hexdigest()
            for name in files
        },
        "native_execution_proved": False, "activation_authorized": False,
        "boundary": "Off definition preparation only. Task projections are not approval or policy authority.",
        "concurrency": "One demo case at a time; a review waits at most 30 minutes. Not an enterprise queue design.",
    }
    (args.output_directory / "manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print("Prepared exact existing-flow definition; no cloud writes or approval requests.")


if __name__ == "__main__":
    main()
