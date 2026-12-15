"""Fixture preparation only: translate these mappings to Power Automate actions.

No hosting, network, credentials, deployment or cloud runtime integration.
Inputs are captured Graph JSON bodies plus independently supplied collector
metadata. No freshness duration, risk policy or native posture feed is invented.
See the adjacent schemas for the evidenceJson contracts and mapping boundaries.
"""

from copy import deepcopy
from datetime import datetime
from urllib.parse import urlsplit


REGISTRY_URL = "https://graph.microsoft.com/v1.0/copilot/admin/catalog/packages"


def _error(output, stage, code, source_id=None):
    output["errors"].append({
        "stage": stage, "code": code, "sourceId": source_id,
        "message": "Captured evidence is incomplete or invalid; review the source.",
    })
    if output["collectionState"] == "succeeded":
        output["collectionState"] = "partial"
    if output["coverageStatus"] == "complete":
        output["coverageStatus"] = "partial"


def _registry_page_url(value):
    if not isinstance(value, str) or any(character.isspace() for character in value):
        return False
    try:
        parsed = urlsplit(value)
        return (parsed.scheme == "https" and parsed.netloc == "graph.microsoft.com"
                and parsed.path == "/v1.0/copilot/admin/catalog/packages"
                and not parsed.fragment)
    except ValueError:
        return False


def normalize_registry(pages, details, metadata, page_urls=None):
    """Map matching package captures; never fetch a URL or infer an agent join.

    Null/missing detail appId and manifestId do not erase populated list values.
    Raw list/detail bodies retain provenance, including assetId (which has no
    normalized field in this contract). Conflicting non-null identity facts
    produce field-specific errors and no chosen normalized identity value.

    Multi-page captures require page_urls: the ordered, unmodified request URLs.
    These fixture declarations only check exact continuation linkage and cycles,
    not actual HTTP traversal, connection scope or native completeness. Every
    supplied @odata.count must agree with the distinct captured package count.
    Non-object pages cannot fit sourceResponses and are reported, not retained.
    """
    output = deepcopy(metadata)
    output.update(tool="ReadRegistryCatalog",
                  sourceApi="/v1.0/copilot/admin/catalog/packages",
                  sourceResponses=[], records=[])
    if not isinstance(pages, list):
        _error(output, "list", "invalid_page_sequence")
        pages = []
    output["sourceResponses"] = deepcopy([page for page in pages if isinstance(page, dict)])
    fields = {
        "name": "displayName", "summary": "shortDescription",
        "description": "longDescription", "platform": "platform",
        "publisher": "publisher", "supportedHosts": "supportedHosts",
        "elementTypes": "elementTypes", "packageVersion": "version",
        "packageModifiedAt": "lastModifiedDateTime",
        "applicationClientId": "appId",
        "registryAgentIdentityId": "agentIdentityId", "manifestId": "manifestId",
        "technicalOwnerReferences": "owners", "isBlocked": "isBlocked",
        "availableTo": "availableTo", "deployedTo": "deployedTo",
    }
    if not pages:
        _error(output, "list", "missing_response")
    if page_urls is None:
        if len(pages) > 1:
            _error(output, "list", "unverified_page_sequence")
    elif not isinstance(page_urls, list) or len(page_urls) != len(pages):
        _error(output, "list", "invalid_page_urls")
    else:
        requested = set()
        for index, url in enumerate(page_urls):
            if not _registry_page_url(url) or (index == 0 and url != REGISTRY_URL):
                _error(output, "list", "invalid_page_url")
                continue
            if url in requested:
                _error(output, "list", "cyclic_page_sequence")
            requested.add(url)
            if index > 0 and (
                    not isinstance(pages[index - 1], dict)
                    or pages[index - 1].get("@odata.nextLink") != url):
                _error(output, "list", "continuation_request_mismatch")
    seen = set()
    continuations = {REGISTRY_URL}
    counts = set()
    for index, page in enumerate(pages):
        if not isinstance(page, dict):
            _error(output, "list", "invalid_response")
            continue
        if "@odata.count" in page:
            count = page["@odata.count"]
            if type(count) is not int or count < 0:
                _error(output, "list", "invalid_source_count")
            else:
                counts.add(count)
        if "@odata.nextLink" in page:
            continuation = page["@odata.nextLink"]
            if not _registry_page_url(continuation):
                _error(output, "list", "invalid_continuation")
            else:
                if continuation in continuations:
                    _error(output, "list", "cyclic_page_sequence")
                continuations.add(continuation)
            if index == len(pages) - 1:
                _error(output, "list", "unconsumed_continuation")
        elif index < len(pages) - 1:
            _error(output, "list", "page_after_terminal_response")
        rows = page.get("value")
        if "error" in page or not isinstance(rows, list):
            _error(output, "list", "invalid_response")
            continue
        for row in rows:
            package_id = row.get("id") if isinstance(row, dict) else None
            if not isinstance(package_id, str) or not package_id.strip():
                _error(output, "list", "missing_package_id")
                continue
            if package_id in seen:
                _error(output, "list", "duplicate_package_id", package_id)
            seen.add(package_id)
            detail = details.get(package_id)
            available = (isinstance(detail, dict) and "error" not in detail
                         and detail.get("id") == package_id)
            if not available:
                _error(output, "details", "missing_or_mismatched_details", package_id)
            source = {**row, **detail} if available else row
            if available:
                for field in ("appId", "manifestId", "assetId"):
                    listed, detailed = row.get(field), detail.get(field)
                    if listed is not None and detailed is not None and listed != detailed:
                        _error(output, "details", f"{field}_source_conflict", package_id)
                        output["errors"][-1]["message"] = (
                            f"Conflicting non-null {field} in rawListRecord and "
                            "rawDetailResponse; no identity value was selected."
                        )
                        source[field] = None
                    elif detailed is None:
                        source[field] = listed
            record = {target: deepcopy(source.get(origin))
                      for target, origin in fields.items()}
            for identity in ("applicationClientId", "registryAgentIdentityId"):
                if record[identity] is not None and not isinstance(record[identity], str):
                    _error(output, "details", "invalid_identity_type", package_id)
                    record[identity] = None
            record.update(registryPackageId=package_id,
                          detailsState="available" if available else "unavailable",
                          rawListRecord=deepcopy(row),
                          rawDetailResponse=deepcopy(detail))
            output["records"].append(record)
    if len(counts) > 1:
        _error(output, "list", "inconsistent_source_count")
    if any(count != len(seen) for count in counts):
        _error(output, "list", "source_count_mismatch")
    return output


def normalize_defender(capture, metadata):
    """Map Graph /v1.0/security/runHuntingQuery schema/results, not ATP tables."""
    output = deepcopy(metadata)
    output.update(tool="ReadDefenderAgentEvidence",
                  sourceApi="/v1.0/security/runHuntingQuery",
                  sourceResponse=deepcopy(capture), records=[],
                  defenderReportedRisk=None, riskEvidenceStatus="unavailable",
                  nativeRiskIndicators=None, nativeRecommendations=None,
                  alertEvidenceStatus="unavailable",
                  policyClassification={"status": "not_evaluated",
                                        "policyReference": None, "value": None})
    schema = capture.get("schema") if isinstance(capture, dict) else None
    rows = capture.get("results") if isinstance(capture, dict) else None
    if (not isinstance(schema, list) or not isinstance(rows, list)
            or "error" in capture):
        _error(output, "hunting", "invalid_response")
        return output
    columns = [column.get("name") for column in schema
               if isinstance(column, dict)]
    if (len(columns) != len(schema)
            or any(not isinstance(name, str) for name in columns)
            or len(set(columns)) != len(columns)
            or not {"AgentId", "EntraAgentId", "Timestamp"}.issubset(columns)):
        _error(output, "hunting", "unverified_schema")
        return output
    # 201 is the documented fixed query's truncation sentinel, not a risk rule.
    if len(rows) >= 201:
        _error(output, "hunting", "query_row_cap")
    fields = {
        "defenderAgentId": "AgentId", "sourceAgentId": "SourceAgentId",
        "defenderPlatform": "Platform", "defenderEntraObjectId": "EntraAgentId",
        "defenderObservedAt": "Timestamp", "defenderName": "AgentName",
        **{name: name for name in (
            "PublishedStatus", "LifecycleStatus", "Availability",
            "ToolsAuthenticationType", "Permissions", "DeclaredTools",
            "DeclaredDataSources", "Guardrails")},
    }
    for row in rows:
        if (not isinstance(row, dict)
                or not isinstance(row.get("AgentId"), str) or not row["AgentId"].strip()
                or not isinstance(row.get("Timestamp"), str)
                or (row.get("EntraAgentId") is not None
                    and not isinstance(row["EntraAgentId"], str))
                or not set(row).issubset(columns)):
            _error(output, "hunting", "invalid_row")
            continue
        record = {target: deepcopy(row.get(origin))
                  for target, origin in fields.items()}
        record["rawSource"] = deepcopy(row)
        output["records"].append(record)
    return output


def _time(value):
    parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if parsed.tzinfo is None:
        raise ValueError("An explicit time zone is required.")
    return parsed


def review_link(registry, defender, package_id, crosswalks, as_of):
    """Fail-closed local gate; never a reuse approval or risk classifier.

    Crosswalks are explicit reviewer-verified native-platform pairings, bound to
    tenant, scope, both snapshots, verification evidence and policy-derived expiry.
    Supplying that declaration in a fixture is NOT native verification.
    No crosswalk is inferred from equal names, client IDs or candidate IDs.
    Even a linked inventory record cannot become reusable here: no supported
    posture feed or approved classification/reuse policy has been supplied.
    """
    result = {
        "identityStatus": "unlinked", "disposition": "insufficient evidence",
        "reusableRecommendation": False, "risk": "unknown",
        "securityReviewRequired": True,
        "reasons": ["native_posture_unavailable", "risk_and_reuse_policy_not_supplied"],
    }
    try:
        now = _time(as_of)
        for evidence in (registry, defender):
            if (evidence["collectionState"] != "succeeded"
                    or evidence["coverageStatus"] != "complete"
                    or evidence["errors"]):
                raise ValueError("incomplete_collection")
            if (not evidence["freshnessPolicyReference"]
                    or not _time(evidence["collectedAt"]) <= now
                    < _time(evidence["freshnessExpiresAt"])):
                raise ValueError("stale_or_unevaluated_snapshot")
        if (registry["tenantId"] != "e0e0e0e0-0000-4000-8000-000000000001"
                or registry["tenantId"] != defender["tenantId"]
                or registry["scopeId"] != defender["scopeId"]):
            raise ValueError("scope_mismatch")
        packages = [row for row in registry["records"]
                    if row["registryPackageId"] == package_id]
        mappings = [row for row in crosswalks
                    if row.get("registryPackageId") == package_id]
        if len(packages) != 1 or len(mappings) != 1:
            raise ValueError("missing_or_ambiguous_crosswalk")
        package, mapping = packages[0], mappings[0]
        if (package["detailsState"] != "available"
                or not package["registryAgentIdentityId"]
                or mapping.get("registryAgentIdentityId")
                != package["registryAgentIdentityId"]
                or mapping.get("verificationStatus") != "verified"
                or not mapping.get("nativePlatformRecordId")
                or not mapping.get("verificationEvidenceReference")
                or not mapping.get("freshnessPolicyReference")
                or not _time(mapping["verifiedAt"]) <= now < _time(mapping["expiresAt"])):
            raise ValueError("unverified_or_stale_crosswalk")
        for key in ("tenantId", "scopeId"):
            if mapping.get(key) != registry[key]:
                raise ValueError("crosswalk_scope_mismatch")
        if (mapping.get("registrySnapshotId") != registry["snapshotId"]
                or mapping.get("defenderSnapshotId") != defender["snapshotId"]):
            raise ValueError("crosswalk_snapshot_mismatch")
        agents = [row for row in defender["records"]
                  if row["defenderAgentId"] == mapping.get("defenderAgentId")]
        if len(agents) != 1:
            raise ValueError("missing_or_ambiguous_defender_identity")
        agent = agents[0]
        object_id = agent["defenderEntraObjectId"]
        if (not object_id or mapping.get("defenderEntraObjectId") != object_id
                or sum(row["defenderEntraObjectId"] == object_id
                       for row in defender["records"]) != 1
                or not _time(agent["defenderObservedAt"])
                <= _time(defender["collectedAt"]) <= now):
            raise ValueError("unverified_defender_identity_or_time")
        result["identityStatus"] = "linked"
    except (KeyError, TypeError, ValueError, AttributeError) as error:
        result["reasons"].append(str(error) if isinstance(error, ValueError)
                                 else "missing_or_invalid_contract_data")
    return result
