from copy import deepcopy
import unittest

from prepare_work_surface_review import ACTOR, TENANT, build, decision_schema
from prepare_work_surface_app import FIELDS, SOURCES


def fixtures():
    context = {"tenant_id": TENANT, "caller_object_id": ACTOR}
    basic = {
        "status": "complete", "connection_name": "e0e0e0e0000040008000000000000040",
        "contexts": [context],
        "schemas": {"webhookInputs": {"entityType": "Basic", "schema": {"properties": {
            key: {"type": "string" if key in ("title", "assignedTo") else "boolean"}
            for key in ("title", "assignedTo", "enableNotifications", "enableReassignment")
        }}}},
    }
    callback = {
        "context": context,
        "result": {"entityType": "Basic", "metadataType": "WebhookOutputs", "schema": {
            "type": "object", "properties": {
                **{name: {"type": "string"} for name in ("name", "outcome", "completionDate", "title")},
                "responses": {"type": "array", "items": {"type": "object", "properties": {
                    "responder": {"type": "object", "properties": {
                        "id": {"type": "string"}, "tenantId": {"type": "string"},
                    }},
                    "approverResponse": {"type": "string"}, "responseDate": {"type": "string"},
                }}},
            },
        }},
    }
    api = {"properties": {"swagger": {"paths": {"/fixture": {
        "patch": {"operationId": "UpdateOnlyRecordWithOrganization", "parameters": [
            {"name": "If-Match", "required": True},
        ]},
        "post": {"operationId": "SubscribeWebhookTrigger"},
    }}}}}
    tables = {
        "context": context,
        "table": {
            "LogicalName": "task", "EntitySetName": "tasks", "OwnershipType": "UserOwned",
            "IsOptimisticConcurrencyEnabled": True,
        },
        "fields": [{"LogicalName": name, "IsValidForUpdate": True}
                   for name in ("description", "subcategory", "statecode", "statuscode")],
        "options": [
            {"name": "message", "options": [{"value": 1, "label": "Added"}]},
            {"name": "scope", "options": [{"value": 1, "label": "User"}]},
        ],
    }
    return basic, callback, api, tables


def all_actions(actions):
    for name, value in actions.items():
        yield name, value
        yield from all_actions(value.get("actions", {}))
        yield from all_actions(value.get("else", {}).get("actions", {}))


class ReviewPreparationTests(unittest.TestCase):
    def test_intake_schema_accepts_omitted_or_empty_measure_and_preserves_historical_values(self):
        actions = dict(all_actions(build(*fixtures(), "operator@example.invalid")["actions"]))
        schema = actions["Parse_intake"]["inputs"]["schema"]
        self.assertNotIn("successMeasure", schema["required"])
        self.assertEqual(schema["properties"]["successMeasure"], {
            "type": "string", "maxLength": 2000,
        })
        expected = (
            "sourceAgentId", "businessPurpose", "businessOutcome", "usageBoundary",
            "declaredDataAccess", "declaredAutonomy", "declaredPeopleDecisions",
        )
        self.assertEqual(set(schema["required"]), {*expected, "contractVersion"})
        for key, field in zip(expected, FIELDS, strict=True):
            with self.subTest(field=key):
                self.assertEqual(schema["properties"][key]["type"], "string")
                self.assertEqual(schema["properties"][key]["minLength"], 1)
                self.assertEqual(schema["properties"][key]["maxLength"], field[2])
        self.assertFalse(schema["additionalProperties"])
        self.assertEqual(schema["properties"]["declaredPeopleDecisions"]["enum"], ["yes", "no", "unknown"])
        self.assertEqual(schema["properties"]["contractVersion"]["enum"], [1])
        self.assertEqual(actions["Pending_packet"]["inputs"]["intake"], "@body('Parse_intake')")
        self.assertEqual(actions["Decision_packet"]["inputs"]["intake"], "@body('Parse_intake')")

    def test_both_source_schema_sites_share_only_the_workbench_allowlist(self):
        definition = build(*fixtures(), "operator@example.invalid")
        source_enums = []

        def visit(value):
            if isinstance(value, dict):
                for key, child in value.items():
                    if key in ("sourceAgentId", "botid") and isinstance(child, dict):
                        source_enums.append(child["enum"])
                    visit(child)
            elif isinstance(value, list):
                for child in value:
                    visit(child)

        visit(definition)
        self.assertEqual(source_enums, [list(SOURCES), list(SOURCES)])

    def test_server_case_id_is_independent_of_the_immutable_submission_reference(self):
        definition = build(*fixtures(), "operator@example.invalid")
        actions = dict(all_actions(definition["actions"]))
        trigger = actions["Validate_trigger"]["inputs"]["schema"]
        reference = "Demo agent review | f1f1f1f1-0000-4000-8000-000000000015"
        self.assertIn("subject", trigger["required"])
        schema = trigger["properties"]["subject"]
        self.assertEqual(schema["minLength"], len(reference))
        self.assertEqual(schema["maxLength"], len(reference))
        self.assertNotIn("pattern", schema)
        for name in ("Check_new_owned_case", "Verify_pending_case", "Check_fresh_decision",
                     "Verify_final_projection", "Check_attention_ownership"):
            expression = actions[name]["expression"]
            self.assertIn("body('Validate_trigger')?['subject']", expression)
            self.assertIn("body('Validate_trigger')?['activityid']", expression)
            self.assertIn("startsWith(body('Validate_trigger')?['subject'],'Demo agent review | ')", expression)
        self.assertEqual(actions["Native_review"]["inputs"]["parameters"][
            "WebhookApprovalCreationInput/title"], "@outputs('Original_case')?['subject']")

    def test_refuses_foreign_schema_and_missing_native_concurrency(self):
        for mutation in ("foreign", "no-concurrency", "non-writable", "no-if-match"):
            evidence = deepcopy(fixtures())
            if mutation == "foreign":
                evidence[0]["contexts"][0]["tenant_id"] = "other-tenant"
            elif mutation == "no-concurrency":
                evidence[3]["table"]["IsOptimisticConcurrencyEnabled"] = False
            elif mutation == "non-writable":
                evidence[3]["fields"][0]["IsValidForUpdate"] = False
            else:
                evidence[2]["properties"]["swagger"]["paths"]["/fixture"]["patch"]["parameters"] = []
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                build(*evidence, "operator@example.invalid")

    def test_decision_requires_one_exact_actor_and_preserves_native_schema(self):
        callback = fixtures()[1]
        original = deepcopy(callback)
        schema = decision_schema(callback)
        response = schema["properties"]["responses"]
        self.assertEqual((response["minItems"], response["maxItems"]), (1, 1))
        responder = response["items"]["properties"]["responder"]
        self.assertEqual(responder["properties"]["id"]["enum"], [ACTOR])
        self.assertEqual(responder["properties"]["tenantId"]["enum"], [TENANT])
        self.assertIn("approverResponse", response["items"]["required"])
        self.assertEqual(callback, original)

    def test_all_writes_use_update_only_and_the_current_read_etag(self):
        definition = build(*fixtures(), "operator@example.invalid")
        actions = dict(all_actions(definition["actions"]))
        updates = [
            item["inputs"]["parameters"] for item in actions.values()
            if isinstance(item.get("inputs"), dict)
            and item["inputs"].get("host", {}).get("operationId") == "UpdateOnlyRecordWithOrganization"
        ]
        self.assertEqual(len(updates), 3)
        for parameters in updates:
            self.assertEqual(parameters["entityName"], "tasks")
            self.assertRegex(parameters["If-Match"], r"^@body\('Read_[a-z_]+'\)\?\['@odata.etag'\]$")
            self.assertNotIn("item/ownerid", parameters)
        for item in actions.values():
            inputs = item.get("inputs", {})
            if isinstance(inputs, dict) and "host" in inputs:
                self.assertNotIn("authentication", inputs)
                self.assertEqual(inputs["retryPolicy"], {"type": "none"})
                self.assertNotEqual(inputs["host"]["operationId"], "UpdateRecordWithOrganization")

    def test_approval_is_inside_confirmed_claim_and_errors_reach_finalizer(self):
        definition = build(*fixtures(), "operator@example.invalid")
        actions = dict(all_actions(definition["actions"]))
        self.assertIn("Native_review", actions["Verify_pending_case"]["actions"])
        self.assertEqual(actions["Read_pending_case"]["runAfter"], {"Claim_case": ["Succeeded"]})
        self.assertFalse(actions["Native_review"]["inputs"]["parameters"][
            "WebhookApprovalCreationInput/enableReassignment"])
        self.assertEqual(actions["Native_review"]["limit"]["timeout"], "PT30M")
        handler = actions["Handle_review_result"]
        self.assertEqual(handler["runAfter"]["Review_processing"], ["Succeeded", "Failed", "TimedOut"])
        self.assertIn("Projection_verified", actions["Check_review_completed"]["expression"])
        for name in ("Pending_projection_mismatch", "Stale_or_unbound_decision", "Final_projection_mismatch"):
            self.assertNotEqual(actions[name]["type"], "Terminate")
        self.assertEqual(actions["Review_failed"]["inputs"]["runStatus"], "Failed")
        self.assertIn("modifiedon", actions["Check_fresh_decision"]["expression"])

    def test_dependencies_are_siblings_and_action_names_are_unique(self):
        definition = build(*fixtures(), "operator@example.invalid")
        names = [name for name, _ in all_actions(definition["actions"])]
        self.assertEqual(len(names), len(set(names)))

        def verify(container):
            for value in container.values():
                self.assertTrue(set(value.get("runAfter", {})).issubset(container))
                verify(value.get("actions", {}))
                verify(value.get("else", {}).get("actions", {}))

        verify(definition["actions"])

    def test_native_etag_is_an_expression_not_an_at_prefixed_schema_literal(self):
        definition = build(*fixtures(), "operator@example.invalid")
        shape = dict(all_actions(definition["actions"]))["Validate_case_shape"]["inputs"]
        self.assertEqual(shape["content"]["etag"], "@body('Read_case')?['@odata.etag']")
        self.assertIn("etag", shape["schema"]["required"])
        self.assertFalse(any(name.startswith("@") for name in shape["schema"]["required"]))


if __name__ == "__main__":
    unittest.main()
