"""Bounded Registry transport draft and offline fixture interpreter; no I/O."""

from copy import deepcopy
from dataclasses import dataclass
import json
import re


LIST_PATH = "/v1.0/copilot/admin/catalog/packages"
DETAIL_PATH = LIST_PATH + "/{id}"
URL = "https://graph.microsoft.com" + LIST_PATH
HEADER = "X-Capstone-Registry-Continuation"
LIST = "ListRegistryPackages"
DETAIL = "GetRegistryPackageDetails"
PAGES = 2
DETAILS = 4
CALL_TIMEOUT = 12
COLLECTOR_CUTOFF = 85
RESPONSE_TARGET = 95
RESPONSE_FIELD = "transportJson"
MAX_BODY_BYTES = 256 * 1024
MAX_ROWS_PER_PAGE = 200


def operations(connector):
    list_action = connector["paths"][LIST_PATH]["get"]
    detail_action = connector["paths"][DETAIL_PATH]["get"]
    if (
        connector["host"] != "graph.microsoft.com" or connector["basePath"] != "/"
        or connector["schemes"] != ["https"]
        or set(connector["paths"]) != {LIST_PATH, DETAIL_PATH}
        or any(set(path) != {"get"} for path in connector["paths"].values())
        or "x-ms-pageable" in list_action
        or list_action["operationId"] != LIST or detail_action["operationId"] != DETAIL
        or [(p["name"], p["in"], p["required"], p["type"])
            for p in list_action["parameters"]] != [(HEADER, "header", False, "string")]
        or [(p["name"], p["in"], p["required"], p["type"])
            for p in detail_action["parameters"]] != [("id", "path", True, "string")]
    ):
        raise ValueError("Registry connector contract changed; reassess the transport draft.")
    return {
        "initial": {"operationId": LIST, "path": LIST_PATH, "parameters": {}},
        "continuation": {"operationId": LIST, "path": LIST_PATH, "header": HEADER,
                         "value": "exact preceding @odata.nextLink after validation"},
        "detail": {"operationId": DETAIL, "path": DETAIL_PATH,
                   "id": "exact validated id from accepted list pages"},
    }


def budget():
    return {
        "maxListCalls": PAGES, "maxDetailCalls": DETAILS,
        "maxRowsPerPage": MAX_ROWS_PER_PAGE, "maxBodyBytes": MAX_BODY_BYTES,
        "sourceTimeoutSeconds": CALL_TIMEOUT, "maxParallelSourceCalls": 1,
        "retryPolicy": {"type": "none"},
        "maxSequentialSourceSeconds": (PAGES + DETAILS) * CALL_TIMEOUT,
        "collectorCutoffSeconds": COLLECTOR_CUTOFF,
        "responseTargetSeconds": RESPONSE_TARGET, "agentLimitSeconds": 100,
        "nativeTimingAndTimeoutProofRequired": True,
    }


@dataclass(frozen=True)
class Exchange:
    """One scripted response; times are integer seconds relative to trigger."""

    operation: str
    parameters: dict
    body: object
    status: int = 200
    duration: int = 0
    delay: int = 0


def valid_continuation(link):
    # Conservative subset of the connector's URI checks; the connector remains the final guard.
    if not isinstance(link, str) or not link.startswith(URL + "?"):
        return False
    query = link[len(URL) + 1:]
    return (
        bool(re.fullmatch(r"(?:[A-Za-z0-9._~!$&'()*+,;=:@/?-]|%[0-9A-Fa-f]{2})+", query))
        and len(link) <= 8192
    )


def valid_package_id(value):
    return (
        isinstance(value, str) and value not in (".", "..")
        and bool(re.fullmatch(r"[A-Za-z0-9._~-]{1,256}", value))
    )


def collect_fixture(exchanges):
    """Evaluate the proposed control flow, not Power Automate or a native snapshot.

    Each fixture exchange declares the exact expected operation and parameters.
    No arbitrary fetch callback, agent inputs, API binding or credentials exist.
    """
    result = {
        "draftOnly": True, "tool": "ReadRegistryCatalog", "sourceApi": LIST_PATH,
        "transportState": "failed", "coverageStatus": "unknown",
        "freshnessExpiresAt": None, "freshnessPolicyReference": None,
        "listExhausted": False, "detailsExhausted": False,
        "sourceResponses": [], "detailResponses": [], "errors": [],
    }
    exchanges = iter(exchanges)
    elapsed = 0

    def stop(stage, code, source_id=None):
        if result["sourceResponses"]:
            result.update(transportState="incomplete", coverageStatus="partial")
        result["errors"].append({"stage": stage, "code": code, "sourceId": source_id})
        return respond(result)

    def read(operation, parameters):
        nonlocal elapsed
        exchange = next(exchanges, None)
        if exchange is None:
            raise AssertionError("Missing scripted Registry call.")
        for time in (exchange.delay, exchange.duration):
            if type(time) is not int or time < 0:
                raise ValueError("Fixture timings must be nonnegative integer seconds.")
        elapsed += exchange.delay
        if elapsed + CALL_TIMEOUT > COLLECTOR_CUTOFF:
            return None, "deadline_budget_exhausted"
        if (exchange.operation, exchange.parameters) != (operation, parameters):
            raise AssertionError(f"Unexpected Registry call: {operation} (parameters differ or wrong operation).")
        elapsed += min(exchange.duration, CALL_TIMEOUT)
        if exchange.duration >= CALL_TIMEOUT:
            return None, "source_timeout"
        if exchange.status != 200:
            return None, "source_http_failure"
        if not isinstance(exchange.body, dict) or "error" in exchange.body:
            return None, "invalid_source_response"
        try:
            payload_bytes = len(json.dumps(exchange.body, allow_nan=False, ensure_ascii=False,
                                           separators=(",", ":")).encode("utf-8"))
        except (TypeError, ValueError, RecursionError):
            return None, "invalid_source_response"
        if payload_bytes > MAX_BODY_BYTES:
            return None, "source_body_cap"
        return deepcopy(exchange.body), None

    packages = {}
    seen_links = set()
    source_count = None
    parameters = {}
    for _ in range(PAGES):
        page, error = read(LIST, parameters)
        if error:
            return stop("list", error)
        rows = page.get("value")
        if not isinstance(rows, list):
            return stop("list", "invalid_page_rows")
        if len(rows) > MAX_ROWS_PER_PAGE:
            return stop("list", "page_row_cap")
        result["sourceResponses"].append(page)
        if "@odata.count" in page:
            count = page["@odata.count"]
            if type(count) is not int or count < 0:
                return stop("list", "invalid_source_count")
            if source_count is not None and count != source_count:
                return stop("list", "inconsistent_source_count")
            source_count = count
        for row in rows:
            package_id = row.get("id") if isinstance(row, dict) else None
            if not valid_package_id(package_id):
                return stop("list", "invalid_package_id")
            if package_id in packages:
                return stop("list", "duplicate_package_id", package_id)
            packages[package_id] = row
        if "@odata.nextLink" not in page:
            result["listExhausted"] = True
            break
        link = page["@odata.nextLink"]
        if not valid_continuation(link):
            return stop("list", "invalid_continuation")
        if link in seen_links:
            return stop("list", "cyclic_page_sequence")
        seen_links.add(link)
        parameters = {HEADER: link}
    else:
        return stop("list", "list_call_cap")
    if source_count is not None and source_count != len(packages):
        return stop("list", "source_count_mismatch")
    if len(packages) > DETAILS:
        return stop("details", "detail_call_cap")
    for package_id, row in packages.items():
        detail, error = read(DETAIL, {"id": package_id})
        if error:
            return stop("details", error, package_id)
        result["detailResponses"].append({"packageId": package_id, "body": detail})
        if detail.get("id") != package_id:
            return stop("details", "mismatched_detail_id", package_id)
        for field in ("appId", "manifestId", "assetId", "agentIdentityId"):
            if row.get(field) is not None and detail.get(field) is not None and row[field] != detail[field]:
                return stop("details", f"{field}_source_conflict", package_id)
    result.update(transportState="finished", detailsExhausted=True)
    return respond(result)


def respond(result):
    return {RESPONSE_FIELD: json.dumps(result, separators=(",", ":"))}
