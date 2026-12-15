import copy
import json
import unittest
import uuid

import prepare_discovery as source
import prepare_discovery_flow as flow


class DiscoveryFlowTests(unittest.TestCase):
    def connection(self):
        name = "fixture-native-connection"
        return {
            "name": name, "id": flow.CONNECTOR + "/connections/" + name,
            "api_id": flow.CONNECTOR, "environment_id": flow.ENVIRONMENT,
            "creator_id": flow.MAKER, "statuses": ["Connected"],
        }

    def plan(self):
        return flow.build(self.connection())

    def test_connection_scope_is_not_substitutable(self):
        for field in ("api_id", "environment_id", "creator_id", "name", "id", "statuses"):
            connection = self.connection()
            connection[field] = [] if field == "statuses" else "unapproved"
            with self.subTest(field=field), self.assertRaises(ValueError):
                flow.build(connection)

    def test_flow_off_tool_inactive_and_no_caller_selected_scope(self):
        plan = self.plan()
        self.assertEqual((plan["workflow"]["statecode"], plan["tool"]["statecode"]), (0, 1))
        definition = json.loads(plan["workflow"]["clientdata"])["properties"]["definition"]
        trigger = definition["triggers"]["manual"]
        self.assertEqual((trigger["type"], trigger["kind"]), ("Request", "Skills"))
        self.assertEqual(trigger["inputs"]["schema"]["properties"], {})
        self.assertFalse(trigger["inputs"]["schema"]["additionalProperties"])
        self.assertFalse(plan["activation_authorized"])
        self.assertEqual(plan["model_runs_authorized"], 0)
        self.assertIn("kind: InvokeFlowTaskAction", plan["tool"]["data"])
        self.assertIn(flow.FLOW_ID, plan["tool"]["data"])

    def walk(self, node):
        if isinstance(node, dict):
            yield node
            for value in node.values():
                yield from self.walk(value)
        elif isinstance(node, list):
            for value in node:
                yield from self.walk(value)

    def test_all_connector_operations_pin_environment_and_allowed_surfaces(self):
        definition = json.loads(self.plan()["workflow"]["clientdata"])
        actions = [node for node in self.walk(definition) if node.get("type") == "OpenApiConnection"]
        self.assertEqual(len(actions), 4)
        for node in actions:
            inputs = node["inputs"]
            self.assertEqual(inputs["host"]["apiId"], flow.CONNECTOR)
            self.assertEqual(inputs["parameters"]["organization"], flow.RESOURCE)
            operation = inputs["host"]["operationId"]
            if operation == "ListRecordsWithOrganization":
                self.assertEqual(inputs["parameters"]["entityName"], "bots")
                self.assertEqual(inputs["parameters"]["$select"].split(","), list(source.FIELDS))
                self.assertEqual(inputs["parameters"]["$filter"],
                                 " or ".join("botid eq " + item for item in source.SOURCES))
            else:
                self.assertIn(operation, ("GetItemWithOrganization", "UpdateRecordWithOrganization"))
                self.assertEqual(inputs["parameters"]["entityName"], "cap_governanceobservations")
                self.assertEqual(inputs["parameters"]["recordId"], "@outputs('Canonical_id')")

    def test_native_digest_is_explicitly_unavailable_not_reused(self):
        definition = json.loads(self.plan()["workflow"]["clientdata"])
        update = next(node for node in self.walk(definition)
                      if node.get("type") == "OpenApiConnection"
                      and node["inputs"]["host"]["operationId"]
                      == "UpdateRecordWithOrganization")
        parameters = update["inputs"]["parameters"]
        self.assertIsNone(parameters["item/cap_sourcehash"])
        self.assertNotIn("item/ownerid", parameters)
        self.assertIn("source_changed_needs_business_evidence", parameters["item/cap_reviewstate"])
        self.assertFalse(any("risk" in key or "approved" in key for key in parameters))
        result = definition["properties"]["definition"]["actions"]["Capture_result"]["inputs"]
        self.assertFalse(result["approval_granted"])
        self.assertEqual(result["source_digest_status"], "not_computed_by_native_flow")

    def test_validation_precedes_writes_and_failures_cannot_return_success(self):
        definition = json.loads(self.plan()["workflow"]["clientdata"])["properties"]["definition"]
        actions = definition["actions"]
        scope = actions["Discover_and_reconcile"]["actions"]
        schema = scope["Validate_source_metadata"]["inputs"]["schema"]
        self.assertEqual((schema["minItems"], schema["maxItems"]), (2, 2))
        self.assertEqual(schema["items"]["properties"]["botid"]["enum"], list(source.SOURCES))
        self.assertEqual(set(schema["items"]["required"]), set(source.FIELDS))
        self.assertFalse(schema["items"]["additionalProperties"])
        self.assertIn("first(", scope["Check_distinct_sources"]["expression"])
        loop = scope["Check_distinct_sources"]["actions"]["Reconcile_observations"]
        self.assertFalse(any(node.get("type") == "Terminate" for node in self.walk(loop)))
        completion = scope["Check_distinct_sources"]["actions"]["Check_complete_capture"]
        for observation_id in flow.OBSERVATIONS.values():
            self.assertIn(observation_id, completion["expression"])
        self.assertEqual(completion["else"]["actions"]["Capture_incomplete"]["inputs"]["runStatus"],
                         "Failed")
        check = loop["actions"]["Check_owned_observation"]
        for expected in (flow.MAKER_USER, flow.TENANT, flow.ENVIRONMENT):
            self.assertIn(expected, check["expression"])
        self.assertIn("cap_sourcebotid", check["expression"])
        self.assertIn("cap_governanceobservationid", check["expression"])
        write = check["actions"]["Write_review_metadata"]
        self.assertEqual(write["runAfter"], flow.succeeded("Parse_previous_metadata"))
        self.assertEqual(actions["Capture_result"]["runAfter"], flow.succeeded("Discover_and_reconcile"))
        self.assertEqual(actions["Discovery_failed"]["inputs"]["runStatus"], "Failed")
        response = actions["Respond_to_the_agent"]
        self.assertEqual((response["type"], response["kind"]), ("Response", "Skills"))
        self.assertNotIn("operationOptions", response)

    def test_canonical_identity_matches_manual_proof_contract(self):
        for source_id, observation_id in flow.OBSERVATIONS.items():
            self.assertEqual(observation_id, str(uuid.uuid5(
                uuid.UUID(source.TENANT), source.ENVIRONMENT + ":" + source_id)))
        self.assertEqual(flow.build(copy.deepcopy(self.connection())), self.plan())

    def test_synchronous_response_does_not_enable_trigger_concurrency(self):
        definition = json.loads(self.plan()["workflow"]["clientdata"])["properties"]["definition"]
        self.assertNotIn("runtimeConfiguration", definition["triggers"]["manual"])
        self.assertNotIn("operationOptions", definition["actions"]["Respond_to_the_agent"])
        loop = definition["actions"]["Discover_and_reconcile"]["actions"][
            "Check_distinct_sources"]["actions"]["Reconcile_observations"]
        self.assertEqual(loop["runtimeConfiguration"]["concurrency"]["repetitions"], 1)

    def test_replacement_retains_every_source_connection_and_observation_boundary(self):
        original = self.plan()
        replacement = flow.build_replacement(self.connection())
        self.assertNotEqual(replacement["flow_id"], original["flow_id"])
        self.assertEqual(replacement["replaces_flow_id"], original["flow_id"])
        self.assertEqual(replacement["workflow"]["workflowid"], flow.REPLACEMENT_FLOW_ID)
        self.assertEqual(replacement["workflow"]["clientdata"], original["workflow"]["clientdata"])
        self.assertEqual(replacement["connection_reference"], original["connection_reference"])
        self.assertEqual(replacement["tool_id"], original["tool_id"])
        self.assertEqual(replacement["tool"]["statecode"], 1)
        self.assertEqual(replacement["tool"]["data"],
                         original["tool"]["data"].replace(flow.FLOW_ID, flow.REPLACEMENT_FLOW_ID))


if __name__ == "__main__":
    unittest.main()
