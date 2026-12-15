"""Synthetic captures only, not tenant/cloud proof.

From the repository root:
python -B -m unittest discover -s power-platform\\catalog-curator\\new-curator -p test_*.py
Power Automate uses the adjacent schemas in Parse JSON and cloud Condition
actions for semantic gates; it must not call this local Python helper.
"""

from copy import deepcopy
import json
from pathlib import Path
import unittest

from local_contract import REGISTRY_URL, normalize_defender, normalize_registry, review_link


ROOT = Path(__file__).parent
NOW = "2026-12-08T14:00:00Z"


def metadata(snapshot):
    return {
        "tenantId": "e0e0e0e0-0000-4000-8000-000000000001",
        "scopeId": "fixture-pilot-only", "snapshotId": snapshot,
        "collectedAt": "2026-12-08T13:00:00Z",
        "freshnessExpiresAt": "2026-12-08T15:00:00Z",
        "freshnessPolicyReference": "fixture-only-freshness/v1",
        "collectionState": "succeeded", "coverageStatus": "complete", "errors": [],
    }


def captures():
    pages = [{"value": [{"id": "package-1", "displayName": "Same name"}]}]
    details = {"package-1": {
        "id": "package-1", "displayName": "Same name", "version": "2",
        "lastModifiedDateTime": "2026-12-01T10:00:00Z",
        "agentIdentityId": "registry-candidate-1", "appId": "client-id-1",
        "owners": [{"id": "owner-reference"}], "isBlocked": False,
    }}
    row = {
        "AgentId": "defender-1", "EntraAgentId": "entra-object-1",
        "Timestamp": "2026-12-08T12:50:00Z", "AgentName": "Different name",
        "Permissions": ["fixture-permission"], "Guardrails": None,
    }
    hunting = {
        "schema": [{"name": name, "type": "String"} for name in row],
        "results": [row],
    }
    mapping = {
        "registryPackageId": "package-1",
        "registryAgentIdentityId": "registry-candidate-1",
        "defenderAgentId": "defender-1", "defenderEntraObjectId": "entra-object-1",
        "tenantId": metadata("registry-1")["tenantId"], "scopeId": "fixture-pilot-only",
        "registrySnapshotId": "registry-1", "defenderSnapshotId": "defender-1",
        "verificationStatus": "verified",
        "nativePlatformRecordId": "fixture-platform-record",
        "verificationEvidenceReference": "fixture-review-record/pairing-1",
        "verifiedAt": "2026-12-08T13:10:00Z",
        "expiresAt": "2026-12-08T15:00:00Z",
        "freshnessPolicyReference": "fixture-only-crosswalk-freshness/v1",
    }
    return pages, details, hunting, mapping


class ContractTests(unittest.TestCase):
    def assert_contract(self, value, schema, path="$"):
        """Check only the JSON Schema keywords used by these two contracts."""
        types = {
            "object": lambda item: isinstance(item, dict),
            "array": lambda item: isinstance(item, list),
            "string": lambda item: isinstance(item, str),
            "null": lambda item: item is None,
            "boolean": lambda item: isinstance(item, bool),
        }
        declared = schema.get("type")
        if declared:
            names = declared if isinstance(declared, list) else [declared]
            self.assertTrue(any(types[name](value) for name in names), path)
        if "enum" in schema:
            self.assertIn(value, schema["enum"], path)
        if isinstance(value, str) and "minLength" in schema:
            self.assertGreaterEqual(len(value), schema["minLength"], path)
        if isinstance(value, dict):
            self.assertTrue(set(schema.get("required", [])) <= value.keys(), path)
            properties = schema.get("properties", {})
            if schema.get("additionalProperties") is False:
                self.assertTrue(value.keys() <= properties.keys(), path)
            for key, child in value.items():
                if key in properties:
                    self.assert_contract(child, properties[key], f"{path}.{key}")
        if isinstance(value, list) and "items" in schema:
            for index, child in enumerate(value):
                self.assert_contract(child, schema["items"], f"{path}[{index}]")

    def normalized(self):
        pages, details, hunting, mapping = captures()
        return (normalize_registry(pages, details, metadata("registry-1")),
                normalize_defender(hunting, metadata("defender-1")), mapping)

    def assert_blocked(self, result, linked=False):
        self.assertEqual(result["identityStatus"], "linked" if linked else "unlinked")
        self.assertFalse(result["reusableRecommendation"])
        self.assertEqual(result["risk"], "unknown")
        self.assertEqual(result["disposition"], "insufficient evidence")
        self.assertTrue(result["securityReviewRequired"])

    def test_normalized_shapes_preserve_source_and_do_not_invent_risk(self):
        pages, details, hunting, mapping = captures()
        # Unknown properties are retained raw, never accepted as posture columns.
        hunting["results"][0]["RiskLevel"] = "Low"
        hunting["schema"].append({"name": "RiskLevel", "type": "String"})
        registry = normalize_registry(pages, details, metadata("registry-1"))
        defender = normalize_defender(hunting, metadata("defender-1"))
        for output, name in ((registry, "registry"), (defender, "defender")):
            with self.subTest(tool=name):
                schema = json.loads((ROOT / f"{name}-response.schema.json").read_text())
                self.assert_contract(json.loads(json.dumps(output)), schema)
        self.assertEqual(registry["sourceResponses"], pages)
        self.assertEqual(registry["records"][0]["rawDetailResponse"], details["package-1"])
        self.assertEqual(registry["records"][0]["packageVersion"], "2")
        self.assertNotEqual(registry["records"][0]["packageModifiedAt"], registry["collectedAt"])
        self.assertIsNone(registry["records"][0]["summary"])
        self.assertEqual(defender["sourceResponse"], hunting)
        self.assertEqual(defender["records"][0]["Permissions"], ["fixture-permission"])
        self.assertIsNone(defender["records"][0]["Guardrails"])
        self.assertIsNone(defender["defenderReportedRisk"])
        self.assertIsNone(defender["nativeRiskIndicators"])
        self.assertIsNone(defender["nativeRecommendations"])
        self.assertEqual(defender["policyClassification"]["status"], "not_evaluated")
        self.assert_blocked(review_link(registry, defender, "package-1", [mapping], NOW),
                            linked=True)

    def test_equal_ids_names_and_client_ids_never_replace_crosswalk(self):
        registry, defender, mapping = self.normalized()
        registry["records"][0]["registryAgentIdentityId"] = "entra-object-1"
        registry["records"][0]["applicationClientId"] = "entra-object-1"
        registry["records"][0]["name"] = defender["records"][0]["defenderName"]
        self.assert_blocked(review_link(registry, defender, "package-1", [], NOW))
        registry, defender, mapping = self.normalized()
        for field in ("registryAgentIdentityId", "defenderEntraObjectId",
                      "verificationEvidenceReference", "nativePlatformRecordId",
                      "freshnessPolicyReference", "verificationStatus",
                      "registrySnapshotId", "defenderSnapshotId", "scopeId", "tenantId"):
            with self.subTest(missing=field):
                candidate = deepcopy(mapping)
                candidate.pop(field)
                self.assert_blocked(review_link(registry, defender, "package-1",
                                                [candidate], NOW))

    def test_crosswalk_rejects_mismatch_ambiguity_expiry_and_changed_snapshots(self):
        for field, value in (
            ("registryAgentIdentityId", "client-id-1"),
            ("defenderEntraObjectId", "client-id-1"),
            ("defenderAgentId", "other-agent"),
            ("verificationStatus", "proposed"),
            ("registrySnapshotId", "old-snapshot"),
            ("defenderSnapshotId", "old-snapshot"),
            ("tenantId", "other-tenant"), ("scopeId", "other-scope"),
            ("expiresAt", NOW), ("verifiedAt", "2026-12-09T00:00:00Z"),
        ):
            with self.subTest(field=field, value=value):
                registry, defender, mapping = self.normalized()
                mapping[field] = value
                self.assert_blocked(review_link(registry, defender, "package-1",
                                                [mapping], NOW))
        registry, defender, mapping = self.normalized()
        self.assert_blocked(review_link(registry, defender, "package-1",
                                        [mapping, deepcopy(mapping)], NOW))
        defender["records"].append(deepcopy(defender["records"][0]))
        self.assert_blocked(review_link(registry, defender, "package-1", [mapping], NOW))
        defender["records"][1]["defenderAgentId"] = "different-agent-same-object"
        self.assert_blocked(review_link(registry, defender, "package-1", [mapping], NOW))

    def test_partial_failed_stale_missing_and_scope_limited_evidence_stays_blocked(self):
        for source in (0, 1):
            for field, value in (
                ("collectionState", "failed"), ("collectionState", "not_collected"),
                ("coverageStatus", "partial"), ("coverageStatus", "unknown"),
                ("freshnessExpiresAt", NOW), ("freshnessExpiresAt", None),
                ("freshnessPolicyReference", None),
                ("errors", [{"stage": "collector", "code": "ScopeIncomplete",
                             "sourceId": None, "message": "Synthetic partial scope"}]),
                ("collectedAt", "2026-12-09T00:00:00Z"),
                ("collectedAt", "2026-12-08T13:00:00"),
                ("tenantId", "other-tenant"), ("scopeId", "other-scope"),
            ):
                with self.subTest(source=source, field=field):
                    registry, defender, mapping = self.normalized()
                    (registry, defender)[source][field] = value
                    self.assert_blocked(review_link(registry, defender, "package-1",
                                                    [mapping], NOW))
        registry, defender, mapping = self.normalized()
        defender["records"][0]["defenderObservedAt"] = "2026-12-09T00:00:00Z"
        self.assert_blocked(review_link(registry, defender, "package-1", [mapping], NOW))

    def test_registry_continuation_missing_details_and_api_errors_are_not_complete(self):
        pages, details, _, _ = captures()
        for captured_pages, captured_details in (
            ([], details),
            ([{"error": {"code": "AccessDenied"}}], details),
            ([{**pages[0], "@odata.nextLink": "opaque-continuation"}], details),
            (pages, {}),
            (pages, {"package-1": {"id": "different-package"}}),
            (pages, {"package-1": {"error": {"code": "AccessDenied"}}}),
        ):
            with self.subTest(pages=captured_pages, details=captured_details):
                output = normalize_registry(captured_pages, captured_details,
                                            metadata("registry-1"))
                self.assertEqual(output["collectionState"], "partial")
                self.assertEqual(output["coverageStatus"], "partial")
                self.assertTrue(output["errors"])
                schema = json.loads((ROOT / "registry-response.schema.json").read_text())
                self.assert_contract(output, schema)
        failed = metadata("failed-1")
        failed.update(collectionState="failed", coverageStatus="unknown", errors=[
            {"stage": "connector", "code": "AccessDenied", "sourceId": None,
             "message": "Synthetic denied response"},
        ])
        output = normalize_registry([], {}, failed)
        self.assertEqual(output["collectionState"], "failed")
        self.assertEqual(output["coverageStatus"], "unknown")
        self.assertEqual(output["errors"][0], failed["errors"][0])

    def test_registry_sparse_details_preserve_list_identity_facts_and_raw_provenance(self):
        for detail_values in (
            {"appId": None, "manifestId": None, "assetId": None},
            {},
            {"appId": "client-list", "manifestId": "manifest-list", "assetId": "asset-list"},
        ):
            with self.subTest(details=detail_values):
                row = {
                    "id": "package-1", "appId": "client-list",
                    "manifestId": "manifest-list", "assetId": "asset-list",
                    "displayName": "List title",
                }
                pages = [{"@odata.count": 1, "value": [row]}]
                details = {"package-1": {
                    "id": "package-1", "displayName": "Detail title", **detail_values,
                }}
                before = deepcopy((pages, details))
                output = normalize_registry(pages, details, metadata("registry-1"))
                record = output["records"][0]
                self.assertEqual(record["applicationClientId"], "client-list")
                self.assertEqual(record["manifestId"], "manifest-list")
                self.assertEqual(record["name"], "Detail title")
                self.assertIsNone(record["registryAgentIdentityId"])
                self.assertEqual(record["rawListRecord"], row)
                self.assertEqual(record["rawListRecord"]["assetId"], "asset-list")
                self.assertEqual(record["rawDetailResponse"], details["package-1"])
                self.assertEqual(output["sourceResponses"], pages)
                self.assertEqual(output["errors"], [])
                self.assertEqual(len(output["records"]), 1)
                self.assertEqual((pages, details), before)
                self.assert_contract(output, json.loads(
                    (ROOT / "registry-response.schema.json").read_text()))
                record["rawListRecord"]["assetId"] = "output-only-change"
                self.assertEqual((pages, details), before)

    def test_registry_conflicting_identity_facts_are_explicit_and_unselected(self):
        for source_field, normalized_field in (
            ("appId", "applicationClientId"), ("manifestId", "manifestId"),
            ("assetId", None),
        ):
            with self.subTest(field=source_field):
                pages = [{"value": [{
                    "id": "package-1", source_field: "list-value",
                }]}]
                details = {"package-1": {
                    "id": "package-1", source_field: "detail-value",
                }}
                output = normalize_registry(pages, details, metadata("registry-1"))
                record = output["records"][0]
                if normalized_field:
                    self.assertIsNone(record[normalized_field])
                self.assertEqual(record["rawListRecord"][source_field], "list-value")
                self.assertEqual(record["rawDetailResponse"][source_field], "detail-value")
                self.assertEqual(output["collectionState"], "partial")
                self.assertEqual(output["coverageStatus"], "partial")
                error, = output["errors"]
                self.assertEqual(error["code"], f"{source_field}_source_conflict")
                self.assertEqual(error["sourceId"], "package-1")
                self.assertIn("rawListRecord", error["message"])
                self.assertIn("rawDetailResponse", error["message"])
                self.assert_contract(output, json.loads(
                    (ROOT / "registry-response.schema.json").read_text()))

    def test_registry_identity_fallback_never_uses_mismatched_details_or_infers_crosswalk(self):
        pages = [{"value": [{
            "id": "package-1", "appId": "client-list",
            "manifestId": "manifest-list", "assetId": "asset-list",
        }]}]
        for detail_id in ("package-1", "another-package"):
            with self.subTest(detail_id=detail_id):
                details = {"package-1": {
                    "id": detail_id, "appId": None, "manifestId": None, "assetId": None,
                    "agentIdentityId": "detail-candidate",
                }}
                registry = normalize_registry(pages, details, metadata("registry-1"))
                record = registry["records"][0]
                self.assertEqual(record["applicationClientId"], "client-list")
                self.assertEqual(record["manifestId"], "manifest-list")
                self.assertEqual(record["rawListRecord"]["assetId"], "asset-list")
                self.assertEqual(record["detailsState"],
                                 "available" if detail_id == "package-1" else "unavailable")
                self.assertEqual(record["registryAgentIdentityId"],
                                 "detail-candidate" if detail_id == "package-1" else None)
                _, _, hunting, _ = captures()
                defender = normalize_defender(hunting, metadata("defender-1"))
                self.assert_blocked(review_link(registry, defender, "package-1", [], NOW))
        details = {"package-1": {
            "id": "package-1", "appId": "client-detail",
            "manifestId": "manifest-detail", "assetId": "asset-detail",
        }}
        registry = normalize_registry([{"value": [{"id": "package-1"}]}],
                                      details, metadata("registry-1"))
        record = registry["records"][0]
        self.assertEqual(record["applicationClientId"], "client-detail")
        self.assertEqual(record["manifestId"], "manifest-detail")
        self.assertEqual(record["rawDetailResponse"]["assetId"], "asset-detail")
        self.assertEqual(registry["errors"], [])

    def test_registry_capture_chain_accepts_exact_opaque_links_not_traversal_proof(self):
        continuation = REGISTRY_URL + "?$skiptoken=opaque%2B%2F%3D&$top=1"
        pages = [
            {"@odata.count": 2, "value": [{"id": "p1"}], "@odata.nextLink": continuation},
            {"value": [{"id": "p2"}]},
        ]
        details = {name: {"id": name} for name in ("p1", "p2")}
        before = deepcopy(pages)
        output = normalize_registry(pages, details, metadata("r"), [REGISTRY_URL, continuation])
        self.assertEqual(output["errors"], [])
        self.assertEqual(output["collectionState"], "succeeded")
        self.assertEqual(output["sourceResponses"], before)
        self.assertEqual(pages, before)
        self.assertEqual([row["registryPackageId"] for row in output["records"]], ["p1", "p2"])
        self.assert_contract(output, json.loads((ROOT / "registry-response.schema.json").read_text()))
        unverified = normalize_registry(pages, details, metadata("r"))
        self.assertIn("unverified_page_sequence", [error["code"] for error in unverified["errors"]])
        self.assertEqual(unverified["coverageStatus"], "partial")

    def test_registry_malformed_cyclic_and_nonterminal_captures_fail_closed(self):
        next_url = REGISTRY_URL + "?$skiptoken=opaque"
        first = {"value": [{"id": "p1"}], "@odata.nextLink": next_url}
        last = {"value": [{"id": "p2"}]}
        details = {name: {"id": name} for name in ("p1", "p2")}
        cases = [
            (None, None, "invalid_page_sequence"),
            ({}, None, "invalid_page_sequence"),
            ([None], None, "invalid_response"),
            ([False], None, "invalid_response"),
            ([{"value": {}}], None, "invalid_response"),
            ([first], None, "unconsumed_continuation"),
            ([last, last], [REGISTRY_URL, next_url], "page_after_terminal_response"),
            ([first, last], [REGISTRY_URL, next_url + "changed"], "continuation_request_mismatch"),
            ([first, last], [REGISTRY_URL], "invalid_page_urls"),
            ([first, last], "not-a-url-list", "invalid_page_urls"),
            ([first, last], [REGISTRY_URL, "https://example.test/"], "invalid_page_url"),
            ([{**first, "@odata.nextLink": REGISTRY_URL}], None, "cyclic_page_sequence"),
            ([first, {**last, "@odata.nextLink": next_url}], [REGISTRY_URL, next_url],
             "cyclic_page_sequence"),
            ([first, {**last, "@odata.nextLink": REGISTRY_URL}, last],
             [REGISTRY_URL, next_url, REGISTRY_URL], "cyclic_page_sequence"),
        ]
        for invalid_link in (
            None, "", " ", 1, [], {}, "opaque-token",
            REGISTRY_URL + "#fragment", REGISTRY_URL + "\n",
            REGISTRY_URL.replace("https:", "http:"),
            REGISTRY_URL.replace("graph.microsoft.com", "graph.microsoft.com.evil.test"),
            REGISTRY_URL.replace("graph.microsoft.com", "user@graph.microsoft.com"),
            REGISTRY_URL.replace("graph.microsoft.com", "graph.microsoft.com:443"),
            REGISTRY_URL + "/other",
        ):
            cases.append(([{"value": [], "@odata.nextLink": invalid_link}], None,
                          "invalid_continuation"))
        schema = json.loads((ROOT / "registry-response.schema.json").read_text())
        for pages, urls, code in cases:
            with self.subTest(pages=pages, urls=urls, code=code):
                output = normalize_registry(pages, details, metadata("r"), urls)
                self.assertEqual(output["collectionState"], "partial")
                self.assertEqual(output["coverageStatus"], "partial")
                self.assertIn(code, [error["code"] for error in output["errors"]])
                self.assert_contract(output, schema)

    def test_registry_source_counts_check_distinct_packages_not_deployed_agents(self):
        for count in (None, True, False, -1, 1.0, "1", [], {}):
            with self.subTest(invalid_count=count):
                output = normalize_registry([{"value": [], "@odata.count": count}],
                                            {}, metadata("r"))
                self.assertIn("invalid_source_count", [error["code"] for error in output["errors"]])
                self.assertEqual(output["coverageStatus"], "partial")
        next_url = REGISTRY_URL + "?$skiptoken=count-fixture"
        cases = [
            ([{"value": [{"id": "p1"}], "@odata.count": 532}], None, "source_count_mismatch"),
            ([{"value": [{"id": "p1"}, {"id": "p1"}], "@odata.count": 2}],
             None, "source_count_mismatch"),
            ([{"value": [{"id": "p1"}], "@odata.count": 2, "@odata.nextLink": next_url},
              {"value": [{"id": "p2"}], "@odata.count": 3}],
             [REGISTRY_URL, next_url], "inconsistent_source_count"),
        ]
        details = {name: {"id": name} for name in ("p1", "p2")}
        for pages, urls, code in cases:
            with self.subTest(pages=pages):
                output = normalize_registry(pages, details, metadata("r"), urls)
                self.assertIn(code, [error["code"] for error in output["errors"]])
                self.assertEqual(output["coverageStatus"], "partial")
                self.assertEqual(output["sourceResponses"], pages)
        empty = normalize_registry([{"value": [], "@odata.count": 0}], {}, metadata("r"))
        self.assertEqual(empty["errors"], [])
        self.assertEqual(empty["records"], [])
        matching = normalize_registry([{"value": [{"id": "p1"}], "@odata.count": 1}],
                                      details, metadata("r"))
        self.assertEqual(matching["errors"], [])
        self.assertEqual(len(matching["records"]), 1)

    def test_hunting_schema_results_errors_empty_and_row_cap_fail_closed(self):
        registry, _, mapping = self.normalized()
        _, _, hunting, _ = captures()
        empty = {**hunting, "results": []}
        capped = {**hunting, "results": hunting["results"] * 201}
        wrong_schema = {**hunting, "schema": [{"name": "RiskLevel", "type": "String"}]}
        missing_timestamp = deepcopy(hunting)
        del missing_timestamp["results"][0]["Timestamp"]
        for capture in (None, {}, {"error": {"code": "Denied"}}, empty,
                        capped, wrong_schema, missing_timestamp):
            with self.subTest(capture_kind=list(capture) if capture else capture):
                defender = normalize_defender(capture, metadata("defender-1"))
                schema = json.loads((ROOT / "defender-response.schema.json").read_text())
                self.assert_contract(defender, schema)
                self.assert_blocked(review_link(registry, defender, "package-1",
                                                [mapping], NOW))
                self.assertEqual(defender["riskEvidenceStatus"], "unavailable")
                self.assertIsNone(defender["defenderReportedRisk"])
                self.assertEqual(defender["alertEvidenceStatus"], "unavailable")
                if capture is not empty:
                    self.assertTrue(defender["errors"])
        self.assertEqual(normalize_defender(empty, metadata("defender-1"))["records"], [])


if __name__ == "__main__":
    unittest.main()
