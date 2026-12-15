"""Registry transport contract tests. No network or runtime binding."""

import json
import unittest

from prepare_flows import (
    BOT, CONNECTIONS, CONNECTORS, ENVIRONMENT, SOLUTION, TENANT,
    build_registry_transport_draft, load_connector, readiness,
)
from registry_transport import (
    DETAIL, DETAILS, HEADER, LIST, LIST_PATH, MAX_BODY_BYTES, MAX_ROWS_PER_PAGE,
    URL, Exchange, collect_fixture, operations,
)


NEXT = URL + "?%24skiptoken=A%2fb+Z%3D"


def list_page(rows, *, params=None, **fields):
    return Exchange(LIST, params or {}, {"value": rows, **fields})


class RegistryTransportTests(unittest.TestCase):
    def capture(self, *exchanges):
        def exact_script():
            yield from exchanges
            self.fail("Collector attempted an unexpected additional call.")

        response = collect_fixture(exact_script())
        self.assertEqual(set(response), {"transportJson"})
        self.assertIsInstance(response["transportJson"], str)
        result = json.loads(response["transportJson"])
        self.assertEqual(set(result), {
            "draftOnly", "tool", "sourceApi", "transportState", "coverageStatus",
            "freshnessExpiresAt", "freshnessPolicyReference", "listExhausted",
            "detailsExhausted", "sourceResponses", "detailResponses", "errors",
        })
        self.assertTrue(result["draftOnly"])
        self.assertEqual(result["sourceApi"], LIST_PATH)
        self.assertIsNone(result["freshnessExpiresAt"])
        self.assertIsNone(result["freshnessPolicyReference"])
        self.assertNotEqual(result["coverageStatus"], "complete")
        return result

    def test_authoring_fragments_are_fixed_synchronous_and_not_importable(self):
        draft = build_registry_transport_draft()
        self.assertEqual(
            [draft[key] for key in ("tenantId", "environmentId", "solution", "botId",
                                   "connectorId", "connectionId")],
            [TENANT, ENVIRONMENT, SOLUTION, BOT, CONNECTORS["registry"], CONNECTIONS["registry"]],
        )
        self.assertFalse(draft["workflowEmitted"])
        self.assertFalse(draft["activationAuthorized"])
        self.assertFalse(draft["runtimeProved"])
        self.assertEqual(readiness()["ReadRegistryCatalog"]["status"], "blocked")
        self.assertNotIn("workflow", draft)
        self.assertNotIn("connection_reference", draft)
        self.assertNotIn("apiId", draft["sourceOperations"])
        self.assertEqual(draft["sourceOperations"]["initial"],
                         {"operationId": LIST, "path": LIST_PATH, "parameters": {}})
        fragments = draft["authoringFragments"]
        self.assertEqual(set(fragments), {"manual", "Respond_to_the_agent"})
        trigger = fragments["manual"]
        self.assertEqual((trigger["type"], trigger["kind"]), ("Request", "Skills"))
        self.assertEqual(trigger["inputs"]["schema"]["properties"], {})
        self.assertFalse(trigger["inputs"]["schema"]["additionalProperties"])
        response = fragments["Respond_to_the_agent"]
        self.assertEqual((response["type"], response["kind"]), ("Response", "Skills"))
        self.assertNotIn("operationOptions", response)
        self.assertEqual(response["runAfter"], {"Finalize_transport": ["Succeeded"]})
        self.assertEqual(response["inputs"]["schema"]["properties"]["transportJson"]["type"], "string")
        self.assertEqual(set(response["inputs"]["body"]), {"transportJson"})
        budget = draft["budget"]
        self.assertEqual(budget["retryPolicy"], {"type": "none"})
        self.assertEqual(budget["maxParallelSourceCalls"], 1)
        self.assertLess((budget["maxListCalls"] + budget["maxDetailCalls"])
                        * budget["sourceTimeoutSeconds"], budget["collectorCutoffSeconds"])
        self.assertLess(budget["collectorCutoffSeconds"], budget["responseTargetSeconds"])
        self.assertLess(budget["responseTargetSeconds"], 100)

    def test_connector_drift_cannot_add_caller_scope_or_implicit_paging(self):
        connector = load_connector("registry")
        connector["paths"][LIST_PATH]["get"]["x-ms-pageable"] = {"nextLinkName": "@odata.nextLink"}
        with self.assertRaises(ValueError):
            operations(connector)
        connector = load_connector("registry")
        connector["paths"][LIST_PATH]["get"]["parameters"].append(
            {"name": "$filter", "in": "query", "required": False, "type": "string"})
        with self.assertRaises(ValueError):
            operations(connector)

    def test_two_page_transport_uses_exact_opaque_link_and_only_listed_details(self):
        listed = {"id": "p1", "appId": "from-list", "manifestId": "list-manifest"}
        detailed = {"id": "p1", "appId": None, "manifestId": None}
        first = list_page([listed], **{"@odata.nextLink": NEXT, "@odata.count": 2})
        second = list_page([{"id": "p2"}], params={HEADER: NEXT}, **{"@odata.count": 2})
        result = self.capture(first, second, Exchange(DETAIL, {"id": "p1"}, detailed),
                              Exchange(DETAIL, {"id": "p2"}, {"id": "p2"}))
        self.assertEqual(result["transportState"], "finished")
        self.assertEqual(result["coverageStatus"], "unknown")
        self.assertTrue(result["listExhausted"])
        self.assertTrue(result["detailsExhausted"])
        self.assertEqual(result["sourceResponses"], [first.body, second.body])
        self.assertEqual(result["detailResponses"][0], {"packageId": "p1", "body": detailed})
        self.assertEqual(result["errors"], [])

    def test_invalid_repeated_and_unconsumed_links_stop_without_more_calls(self):
        for link in (None, URL, URL + "?", NEXT + "#", NEXT + "\\",
                     NEXT.replace("%2f", "%zz"),
                     NEXT.replace("graph.microsoft.com", "graph.microsoft.com:443"),
                     NEXT.replace("graph.microsoft.com", "graph.microsoft.com@other.example"),
                     NEXT.replace("/packages?", "/packages/p1?")):
            with self.subTest(link=link):
                result = self.capture(list_page([], **{"@odata.nextLink": link}))
                self.assertEqual(result["errors"][0]["code"], "invalid_continuation")
                self.assertFalse(result["listExhausted"])
        for link, reason in ((NEXT, "cyclic_page_sequence"), (NEXT + "new", "list_call_cap")):
            with self.subTest(reason=reason):
                result = self.capture(
                    list_page([{"id": "p1"}], **{"@odata.nextLink": NEXT}),
                    list_page([{"id": "p2"}], params={HEADER: NEXT}, **{"@odata.nextLink": link}),
                )
                self.assertEqual(result["transportState"], "incomplete")
                self.assertEqual(result["errors"][0]["code"], reason)
                self.assertEqual(result["detailResponses"], [])

    def test_terminal_page_requires_valid_rows_counts_and_sufficient_detail_budget(self):
        for exchange, code in (
            (list_page([{"id": "p1"}], **{"@odata.count": 532}), "source_count_mismatch"),
            (list_page([{"id": "p1"}, {"id": "p1"}]), "duplicate_package_id"),
            (list_page([{"id": "../p1"}]), "invalid_package_id"),
            (list_page([{"id": f"p{i}"} for i in range(DETAILS + 1)]), "detail_call_cap"),
            (list_page([{"id": f"p{i}"} for i in range(MAX_ROWS_PER_PAGE + 1)]), "page_row_cap"),
            (Exchange(LIST, {}, {"value": [], "excess": "a" * MAX_BODY_BYTES}), "source_body_cap"),
        ):
            with self.subTest(code=code):
                result = self.capture(exchange)
                self.assertEqual(result["errors"][0]["code"], code)
                self.assertFalse(result["detailsExhausted"])
                self.assertEqual(result["detailResponses"], [])
        empty = self.capture(list_page([], **{"@odata.count": 0}))
        self.assertEqual(empty["transportState"], "finished")
        self.assertEqual(empty["coverageStatus"], "unknown")

    def test_deadline_and_timeout_on_continuation_do_not_relist_or_read_details(self):
        first = Exchange(LIST, {}, {"value": [{"id": "p1"}], "@odata.nextLink": NEXT},
                         duration=11)
        for duration, delay, code in (
            (12, 0, "source_timeout"),
            (0, 63, "deadline_budget_exhausted"),
        ):
            with self.subTest(code=code):
                result = self.capture(first, Exchange(LIST, {HEADER: NEXT}, None,
                                                      duration=duration, delay=delay))
                self.assertEqual(result["transportState"], "incomplete")
                self.assertEqual(result["sourceResponses"], [first.body])
                self.assertFalse(result["listExhausted"])
                self.assertEqual(result["errors"], [{"stage": "list", "code": code, "sourceId": None}])

    def test_first_failure_is_not_an_empty_success_and_detail_failure_retains_list(self):
        for exchange, code in (
            (Exchange(LIST, {}, {"value": []}, status=403), "source_http_failure"),
            (Exchange(LIST, {}, {"error": {}}, status=200), "invalid_source_response"),
            (Exchange(LIST, {}, {"value": []}, duration=12), "source_timeout"),
            (Exchange(LIST, {}, None, delay=74), "deadline_budget_exhausted"),
        ):
            with self.subTest(code=code):
                result = self.capture(exchange)
                self.assertEqual(result["transportState"], "failed")
                self.assertEqual(result["coverageStatus"], "unknown")
                self.assertEqual(result["errors"][0]["code"], code)
        page = list_page([{"id": "p1", "appId": "list-id"}, {"id": "p2"}])
        for exchange, code in (
            (Exchange(DETAIL, {"id": "p1"}, {}, status=429), "source_http_failure"),
            (Exchange(DETAIL, {"id": "p1"}, {"id": "different"}), "mismatched_detail_id"),
            (Exchange(DETAIL, {"id": "p1"}, {"id": "p1", "appId": "different"}),
             "appId_source_conflict"),
        ):
            with self.subTest(code=code):
                result = self.capture(page, exchange)
                self.assertEqual(result["transportState"], "incomplete")
                self.assertEqual(result["coverageStatus"], "partial")
                self.assertTrue(result["listExhausted"])
                self.assertFalse(result["detailsExhausted"])
                self.assertEqual(result["sourceResponses"], [page.body])
                self.assertEqual(result["errors"], [{"stage": "details", "code": code, "sourceId": "p1"}])


if __name__ == "__main__":
    unittest.main()
