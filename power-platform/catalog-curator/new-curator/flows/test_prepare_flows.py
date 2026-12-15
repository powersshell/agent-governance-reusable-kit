"""Focused offline checks. No cloud requests, captures, credentials or runtime."""

from copy import deepcopy
import json
import sys
import unittest

from prepare_flows import (
    BOT, CONNECTIONS, CONNECTORS, ENVIRONMENT, QUERY, ROOT, SOLUTION, TENANT,
    REGISTRY_API, REGISTRY_LIST, REGISTRY_RESPONSE, build_defender,
    add_registry_candidate_route, configure_registry_lookup, envelope, load_connector, readiness,
)

sys.path.insert(0, str(ROOT))
from local_contract import normalize_defender
import test_local_contract as contract_tests


def inputs():
    return {
        "tenantId": TENANT, "environmentId": ENVIRONMENT, "solution": SOLUTION,
        "botId": BOT, "connectorId": CONNECTORS["defender"],
        "connectionId": CONNECTIONS["defender"],
        "apiName": "shared_fixture_defender",
        "apiId": "/providers/Microsoft.PowerApps/apis/shared_fixture_defender",
        "connectionReferenceLogicalName": "cap_CuratorDefenderRead",
        "flowId": "f1f1f1f1-0000-4000-8000-000000000017",
        "connectionReferenceId": "f1f1f1f1-0000-4000-8000-000000000018",
    }


def walk(node):
    if isinstance(node, dict):
        yield node
        for child in node.values():
            yield from walk(child)
    elif isinstance(node, list):
        for child in node:
            yield from walk(child)


def registry_clientdata():
    return {"properties": {"connectionReferences": {REGISTRY_API: {"fixture": "preserved"}},
        "definition": {"triggers": {"manual": {
            "type": "Request", "kind": "Skills", "inputs": {"schema": {"properties": {}}},
        }}, "actions": {
            REGISTRY_LIST: {"type": "OpenApiConnection", "inputs": {"host": {
                "apiId": f"/providers/Microsoft.PowerApps/apis/{REGISTRY_API}",
                "operationId": "ListRegistryPackages", "connectionName": REGISTRY_API,
            }}},
            REGISTRY_RESPONSE: {"type": "Response", "kind": "Skills", "inputs": {}},
        }},
    }}


class RegistryLookupTests(unittest.TestCase):
    def test_candidate_route_preserves_lookup_and_protects_approval_boundary(self):
        draft = configure_registry_lookup(registry_clientdata())
        before = deepcopy(draft["properties"])
        props = add_registry_candidate_route(draft)["properties"]
        actions = props["definition"]["actions"]
        original = before["definition"]["actions"]
        route = actions["Search_registry"]
        self.assertEqual(props["connectionReferences"], before["connectionReferences"])
        self.assertEqual(props["definition"]["triggers"], before["definition"]["triggers"])
        self.assertEqual(actions[REGISTRY_RESPONSE], original[REGISTRY_RESPONSE])
        self.assertEqual(route["else"]["actions"]["Search_by_name_or_id"]["actions"],
                         original["Search_registry"]["actions"])
        candidate = route["actions"]["If_valid_candidate_page"]["actions"]
        self.assertNotIn("parameters", candidate["Read_candidate_inventory"]["inputs"])
        self.assertIn("'publish'", candidate["Filter_approval_or_org_publication"]["inputs"]["where"])
        predicate = candidate["Filter_shared_candidates"]["inputs"]["where"]
        self.assertIn("'shared'", predicate)
        self.assertIn("not(contains(body('Select_approval_identities')", predicate)
        envelope_value = candidate["Keep_candidate_evidence"]["inputs"]["value"]
        self.assertEqual(envelope_value["coverageStatus"], "unknown")
        self.assertIn("skip(sort(", envelope_value["records"])
        self.assertIn("@odata.nextLink", envelope_value["sourcePageHasContinuation"])
        self.assertEqual(candidate["Select_candidate_rows"]["inputs"]["select"]["risk"], "unknown")
        self.assertNotIn("owners", candidate["Select_candidate_rows"]["inputs"]["select"])
        with self.assertRaises((KeyError, ValueError)):
            add_registry_candidate_route(draft)

    def test_uses_existing_binding_and_returns_only_bounded_projected_matches(self):
        draft = registry_clientdata()
        refs = deepcopy(draft["properties"]["connectionReferences"])
        props = configure_registry_lookup(draft)["properties"]
        self.assertEqual(props["connectionReferences"], refs)
        definition = props["definition"]
        self.assertEqual(definition["triggers"]["manual"]["inputs"]["schema"]["required"], ["text"])
        actions = definition["actions"]
        scope = actions["Search_registry"]
        self.assertIn("lessOrEquals(length(outputs('Normalize_query')),128)", scope["expression"])
        shortlist = scope["actions"]["Project_shortlist"]["inputs"]
        self.assertEqual(shortlist["from"], "@take(body('Filter_matches'),4)")
        self.assertNotIn("owners", shortlist["select"])
        single = scope["actions"]["If_single_match"]
        self.assertIn("equals(length(body('Filter_matches')),1)", single["expression"])
        detail = single["actions"]["Read_detail"]["inputs"]
        self.assertEqual(detail["parameters"]["id"], "@first(body('Project_shortlist'))?['id']")
        self.assertEqual(detail["host"]["connectionName"], REGISTRY_API)
        self.assertIn("RegistryDetailIdentityMismatch", json.dumps(single))
        self.assertIn("deployedAgentCoverageStatus", actions["Initialize_lookup"]["inputs"]["variables"][0]["value"])
        response = actions[REGISTRY_RESPONSE]
        self.assertEqual(response["runAfter"], {"Keep_source_error": ["Succeeded", "Skipped"]})
        self.assertEqual(response["inputs"]["schema"]["properties"]["evidenceJson"]["type"], "string")
        self.assertNotIn("Asynchronous", response.get("operationOptions", ""))

    def test_refuses_to_overwrite_existing_work_or_accept_unscoped_list_parameters(self):
        draft = registry_clientdata()
        actions = draft["properties"]["definition"]["actions"]
        actions[REGISTRY_LIST]["inputs"]["parameters"] = {"X-Capstone-Registry-Continuation": "unverified"}
        with self.assertRaisesRegex(ValueError, "caller-controlled"):
            configure_registry_lookup(draft)
        actions["Some_existing_work"] = {}
        with self.assertRaisesRegex(ValueError, "no overwrite"):
            configure_registry_lookup(draft)


class FlowTests(unittest.TestCase):
    def definition(self):
        return json.loads(build_defender(inputs())["workflow"]["clientdata"])["properties"]["definition"]

    def test_registry_current_surface_is_blocked_not_fake_paginated(self):
        report = readiness()["ReadRegistryCatalog"]
        self.assertEqual(report["status"], "blocked")
        self.assertFalse(report["workflowEmitted"])
        self.assertEqual(report["observedOperations"],
                         ["ListRegistryPackages", "GetRegistryPackageDetails"])
        source = load_connector("registry")
        listing = source["paths"]["/v1.0/copilot/admin/catalog/packages"]["get"]
        self.assertIn("no continuation", report["prerequisite"])
        self.assertNotIn("x-ms-pageable", listing)
        self.assertIn("detail is null", report["mappingPrerequisite"])
        self.assertIn("not deployed agents", report["mappingPrerequisite"])

    def test_native_unresolved_table_remains_source_blocker_not_empty_inventory(self):
        source = readiness()["ReadDefenderAgentEvidence"]["nativeSourceObservation"]
        self.assertEqual(source["reportedHttpStatus"], 400)
        self.assertIn("cannot resolve AgentsInfo", source["interpretation"])
        self.assertIn("no legacy-table substitution", source["interpretation"])
        self.assertEqual(envelope()["collectionState"], "failed")
        self.assertEqual(envelope()["coverageStatus"], "unknown")

    def test_fixed_scope_and_no_secret_or_caller_selected_binding(self):
        for key in inputs():
            candidate = deepcopy(inputs())
            candidate[key] = "wrong"
            with self.subTest(key=key), self.assertRaises((ValueError, TypeError)):
                build_defender(candidate)
        candidate = inputs()
        candidate["secret"] = "must-not-be-accepted"
        with self.assertRaises(ValueError):
            build_defender(candidate)
        plan = build_defender(inputs())
        self.assertFalse(plan["activationAuthorized"])
        self.assertFalse(plan["runtimeProved"])
        self.assertEqual(plan["workflow"]["statecode"], 0)
        self.assertEqual(plan["connection_reference"]["connectionid"], CONNECTIONS["defender"])
        self.assertEqual(plan, build_defender(inputs()))

    def test_only_fixed_hunting_operation_and_synchronous_agent_contract(self):
        definition = self.definition()
        trigger = definition["triggers"]["manual"]
        self.assertEqual((trigger["type"], trigger["kind"]), ("Request", "Skills"))
        self.assertEqual(trigger["inputs"]["schema"]["properties"], {})
        self.assertFalse(trigger["inputs"]["schema"]["additionalProperties"])
        self.assertNotIn("runtimeConfiguration", trigger)
        actions = [node for node in walk(definition) if node.get("type") == "OpenApiConnection"]
        self.assertEqual(len(actions), 1)
        source = actions[0]
        self.assertEqual(source["inputs"]["host"]["operationId"], "ReadDefenderConfiguration")
        self.assertEqual(source["inputs"]["parameters"],
                         {"body": {"Query": QUERY, "Timespan": "P7D"}})
        self.assertEqual(source["inputs"]["retryPolicy"], {"type": "none"})
        self.assertEqual(source["limit"]["timeout"], "PT60S")
        response = definition["actions"]["Respond_to_the_agent"]
        self.assertEqual((response["type"], response["kind"]), ("Response", "Skills"))
        self.assertEqual(response["inputs"]["body"],
                         {"evidenceJson": "@string(variables('Evidence'))"})
        self.assertNotIn("operationOptions", response)

    def test_source_validation_and_failure_are_visible_before_response(self):
        definition = self.definition()
        collect = definition["actions"]["Collect"]["actions"]
        self.assertEqual(collect["Validate_response"]["runAfter"], {"Keep_response": ["Succeeded"]})
        row = collect["Validate_response"]["inputs"]["schema"]["properties"]["results"]["items"]
        self.assertEqual(row["required"], ["AgentId", "Timestamp"])
        self.assertFalse(row["additionalProperties"])
        self.assertEqual(row["properties"]["AgentId"]["pattern"], "\\S")
        check = collect["Validate_columns"]
        self.assertIn("not(contains(body('Query_Defender'),'error'))", check["expression"])
        self.assertIn("union(", check["expression"])
        self.assertIn("'EntraAgentId'", check["expression"])
        completed = check["actions"]["Completed_evidence"]["inputs"]
        self.assertIn("greaterOrEquals(length(body('Validate_response')?['results']),201)", completed)
        self.assertIn("'partial','complete'", completed)
        self.assertIn("query_row_cap", completed)
        failure = definition["actions"]["Failure"]
        self.assertEqual(failure["runAfter"], {"Collect": ["Failed", "TimedOut"]})
        self.assertIn("source_timeout", failure["actions"]["Failed_evidence"]["inputs"])
        self.assertEqual(definition["actions"]["Respond_to_the_agent"]["runAfter"],
                         {"Failure": ["Succeeded", "Skipped"]})

    def test_generated_expressions_and_local_run_after_graph_are_well_formed(self):
        # A lexical/dataflow check only, not a native Workflow Definition Language evaluator.
        def strings(node):
            if isinstance(node, dict):
                for child in node.values():
                    yield from strings(child)
            elif isinstance(node, list):
                for child in node:
                    yield from strings(child)
            elif isinstance(node, str) and node.startswith("@"):
                yield node

        for expression in strings(self.definition()):
            depth, quoted = 0, False
            for character in expression:
                if character == "'":
                    quoted = not quoted
                elif not quoted and character in "()":
                    depth += 1 if character == "(" else -1
                    self.assertGreaterEqual(depth, 0, expression)
            self.assertFalse(quoted, expression)
            self.assertEqual(depth, 0, expression)
        for node in walk(self.definition()):
            if "actions" not in node:
                continue
            siblings = node["actions"]
            for item in siblings.values():
                self.assertTrue(set(item.get("runAfter", {})).issubset(siblings))
                if item.get("type") == "SetVariable":
                    self.assertNotIn("variables('Evidence')", item["inputs"]["value"])

    def test_envelope_and_local_semantics_never_invent_risk(self):
        schema = json.loads((ROOT / "defender-response.schema.json").read_text())
        contract_tests.ContractTests().assert_contract(envelope(), schema)
        for count in (0, 1, 200, 201):
            raw = {
                "schema": [{"name": name} for name in ("AgentId", "EntraAgentId", "Timestamp")],
                "results": [{
                    "AgentId": f"fixture-{index}", "EntraAgentId": None,
                    "Timestamp": "2026-12-08T15:00:00Z",
                } for index in range(count)],
            }
            metadata = {key: value for key, value in envelope().items() if key in (
                "tenantId", "scopeId", "snapshotId", "collectedAt", "freshnessExpiresAt",
                "freshnessPolicyReference", "collectionState", "coverageStatus", "errors",
            )}
            metadata.update(collectionState="succeeded", coverageStatus="complete")
            output = normalize_defender(raw, metadata)
            contract_tests.ContractTests().assert_contract(output, schema)
            self.assertEqual(output["collectionState"], "partial" if count == 201 else "succeeded")
            self.assertIsNone(output["defenderReportedRisk"])
            self.assertEqual(output["policyClassification"]["status"], "not_evaluated")
            self.assertEqual(output["riskEvidenceStatus"], "unavailable")


if __name__ == "__main__":
    unittest.main()
