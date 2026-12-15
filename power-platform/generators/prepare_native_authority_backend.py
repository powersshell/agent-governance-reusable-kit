"""Offline Dataverse metadata authoring, not a governance engine or deployment.

Run from the project root:
  python power-platform\\generators\\prepare_native_authority_backend.py prepare --output .local-data\\native-authority-package
  python -m unittest discover -s power-platform\\generators -p test_prepare_native_authority_backend.py

Only new local authoring files are written. No network, credentials, business
records, role assignments, source-bot changes, publication or model calls.
"""

from __future__ import annotations

import argparse
import copy
from datetime import datetime, timezone, timedelta
import hashlib
import json
from pathlib import Path
import re
import uuid

import kit_paths  # noqa: F401  (adds ../../discovery to sys.path)
from prepare_discovery import ENVIRONMENT, SOLUTION, SOURCES, TENANT, column, label


NAMESPACE = "Microsoft.Dynamics.CRM."
SCOPE = "cap_businessscopeversion"
SPONSOR = "cap_sponsorattestation"
BOARD = "cap_boarddecision"
TABLES = (SCOPE, SPONSOR, BOARD)
DEPTHS = {"Basic": 0, "Local": 1, "Deep": 2, "Global": 3}
ALLOWED_PRIVILEGES = {"Create", "Read", "Append", "AppendTo"}
SYSTEM_COLUMNS = {
    "createdby": "Lookup", "createdon": "DateTime",
    "modifiedby": "Lookup", "modifiedon": "DateTime",
    "ownerid": "Owner", "owningbusinessunit": "Lookup", "versionnumber": "BigInt",
    "createdonbehalfby": "Lookup", "modifiedonbehalfby": "Lookup",
}
# Observed 2026-11-10 on e0e0e0e0-0000-4000-8000-000000000035. This
# exception is only for the non-authoritative primary display title, not inputs.
OBSERVED_PRIMARY_TITLE_NORMALIZATION = ("None", 850)
AUDIT_REPAIR_LOOKUP_ID = "e0e0e0e0-0000-4000-8000-000000000032"
AUDIT_REPAIR_TABLE_ID = "e0e0e0e0-0000-4000-8000-000000000031"
AUDIT_REPAIR_RELATION_ID = "e0e0e0e0-0000-4000-8000-000000000033"
AUDIT_REPAIR_SCHEMA = "cap_businessscopeversion_sponsorattestation"
AUDIT_REPAIR_PATH = (
    "EntityDefinitions(LogicalName='cap_sponsorattestation')/Attributes(" + AUDIT_REPAIR_LOOKUP_ID + ")"
)
AUTHORITY_TABLE_METADATA_IDS = {
    SCOPE: "e0e0e0e0-0000-4000-8000-000000000035",
    SPONSOR: AUDIT_REPAIR_TABLE_ID,
    BOARD: "e0e0e0e0-0000-4000-8000-000000000034",
}
DOC_ROOT = "https://learn.microsoft.com/en-us/power-apps/developer/data-platform/"
DOCS = {
    "tables": DOC_ROOT + "webapi/create-update-entity-definitions-using-web-api",
    "relationships": DOC_ROOT + "webapi/create-update-entity-relationships-using-web-api",
    "metadata_privileges": DOC_ROOT + "webapi/reference/securityprivilegemetadata",
    "role_create": DOC_ROOT + "webapi/reference/role",
    "role_replace": DOC_ROOT + "webapi/reference/replaceprivilegesrole",
    "role_readback": DOC_ROOT + "webapi/reference/retrieveroleprivilegesrole",
    "depths": DOC_ROOT + "webapi/reference/privilegedepth",
    "concurrency": DOC_ROOT + "webapi/perform-conditional-operations-using-web-api",
    "required_fields": DOC_ROOT + "entity-attribute-metadata#column-requirement-level",
    "transactions": DOC_ROOT + "scalable-customization-design/database-transactions",
    "custom_api": DOC_ROOT + "custom-api",
    "audit": DOC_ROOT + "auditing/overview",
}
GAPS = [
    "AUTHORING ONLY: table metadata and unassigned role definitions are not native authorization.",
    "ApplicationRequired is a client requirement, not server-side mandatory-field enforcement.",
    "No transaction/custom API/synchronous plug-in is implemented. Before ANY human authority "
    "records are accepted, implement and test server validation for required fields, source "
    "allowlist, exact source ETag, unique increasing scope version per agent, canonical evidence "
    "hash, immutable scope/sponsor/board content, cross-record agreement and concurrency.",
    "Sponsor/board Create privileges cannot distinguish a human from automation. Enforce an "
    "approved human caller and sponsor/board decision rights in the server transaction; bind "
    "createdby/createdon to the actual non-impersonated caller. Never trust a submitted actor name, "
    "owner, client timestamp, maker/service identity or existing administrator access as acceptance.",
    "Reject create-on-behalf, import, update, delete, reassociation and other write paths that "
    "could bypass the authority invariant. Remove alternative effective grants where necessary. "
    "No Write/Delete/Assign/Share/ActOnBehalf privileges are requested here; that alone does not "
    "make rows immutable or defeat administrators.",
    "In one server transaction re-read exact scope and accepted sponsor records, compare "
    "their row versions, source agent/version and evidence bindings, validate conditions and "
    "caller eligibility, and create the final board decision. Reject stale or replayed changed "
    "inputs. Scope changes require a NEW scope version and NEW human decisions, not edits.",
    "Current scope resolution, revocation/supersession and policy/condition evaluation require "
    "a server-side design and tests. An old approved decision must not authorize a changed source.",
    "Audit flags request table/column auditing only. Organization audit settings, retention, "
    "audit visibility and tamper-resistance are separate native gates; no org setting is changed.",
    "Basic means owned/team-accessible records; Local means the explicitly verified business unit. "
    "No cross-BU escalation is automatic. Participant group/Teams membership, app sharing, role "
    "assignment and licensing are separate, unperformed gates; these roles have no base app rights.",
    "Steward/Curator read only for preparation. Catalogue visibility is never source execution "
    "permission. Source-bot runtime access/enforcement requires separate native proof.",
    "No business rows, accepted sponsorship, board approvals or source observations are seeded. "
    "cap_governanceobservation remains technical evidence only.",
]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def guid(value):
    require(type(value) is str, "Expected GUID text")
    try:
        parsed = uuid.UUID(value)
    except (ValueError, AttributeError):
        raise ValueError("Invalid GUID") from None
    require(str(parsed) == value and parsed.int != 0, "Expected nonzero canonical lowercase GUID")
    return value


def strict_json(text):
    def pairs(items):
        result = {}
        for key, value in items:
            require(key not in result, "Duplicate JSON property")
            result[key] = value
        return result

    def constant(_):
        raise ValueError("Nonfinite JSON number")

    require(type(text) is str and len(text.encode("utf-8")) <= 10485760,
            "JSON input exceeds 10 MiB or is not text")
    return json.loads(text, object_pairs_hook=pairs, parse_constant=constant)


def validate_evidence_json(text):
    """Local input shape check only; the future server must independently repeat it."""
    require(type(text) is str and len(text) <= 32000, "Evidence exceeds memo length")
    value = strict_json(text)
    require(type(value) is dict and set(value) == {"schema_version", "items"},
            "Evidence envelope properties differ")
    require(type(value["schema_version"]) is int and value["schema_version"] == 1,
            "Only explicit integer evidence schema_version 1 is supported")
    items = value["items"]
    require(type(items) is list and 1 <= len(items) <= 20, "Expected 1..20 evidence references")
    seen = set()
    for item in items:
        require(type(item) is dict and set(item) == {"kind", "record_id", "row_version", "sha256"},
                "Evidence reference properties differ")
        require(item["kind"] == "governance_observation", "Only technical observation references")
        guid(item["record_id"])
        require(type(item["row_version"]) is str
                and re.fullmatch(r"[1-9][0-9]{0,18}", item["row_version"]),
                "Expected positive Dataverse rowversion decimal text")
        require(type(item["sha256"]) is str and re.fullmatch(r"[0-9a-f]{64}", item["sha256"]),
                "Expected lowercase SHA-256")
        require(item["record_id"] not in seen, "Duplicate evidence record")
        seen.add(item["record_id"])
    return value


def attribute(name, title, *, kind="String", length=160, primary=False):
    if kind == "Integer":
        result = {
            "@odata.type": NAMESPACE + "IntegerAttributeMetadata",
            "SchemaName": name, "AttributeType": kind,
            "AttributeTypeName": {"Value": "IntegerType"},
            "DisplayName": label(title), "MinValue": 1, "MaxValue": 2147483647,
            "Format": "None",
        }
    else:
        result = column(name, title, kind=kind, length=length, primary=primary)
    result["RequiredLevel"] = {"Value": "ApplicationRequired"}
    result["IsAuditEnabled"] = {"Value": True}
    return result


def choice(name, title, options):
    return {
        "@odata.type": NAMESPACE + "PicklistAttributeMetadata",
        "SchemaName": name, "AttributeType": "Picklist",
        "AttributeTypeName": {"Value": "PicklistType"},
        "DisplayName": label(title), "RequiredLevel": {"Value": "ApplicationRequired"},
        "IsAuditEnabled": {"Value": True},
        "DefaultFormValue": -1,
        "OptionSet": {
            "@odata.type": NAMESPACE + "OptionSetMetadata", "IsGlobal": False,
            "OptionSetType": "Picklist",
            "Options": [{"Value": value, "Label": label(text)} for value, text in options],
        },
    }


def table_definitions():
    common = [
        attribute("cap_Name", "Record title", primary=True),
        attribute("cap_SourceBotId", "Exact source agent GUID", length=36),
        attribute("cap_SourceETag", "Exact native source ETag", length=80),
        attribute("cap_ScopeVersion", "Business scope version", kind="Integer"),
        attribute("cap_EvidenceHash", "Server-derived evidence binding SHA-256", length=64),
    ]
    fields = {
        SCOPE: [
            attribute("cap_BusinessPurpose", "Business purpose", kind="Memo", length=4000),
            attribute("cap_BusinessOutcome", "Business outcome and accountable function",
                      kind="Memo", length=4000),
            attribute("cap_SuccessMeasure", "Measure, target and review gate",
                      kind="Memo", length=2000),
            attribute("cap_UsageBoundary", "Audience, locale, data and permitted actions",
                      kind="Memo", length=8000),
            attribute("cap_EvidenceJson", "Technical evidence references, schema version 1",
                      kind="Memo", length=32000),
        ],
        SPONSOR: [
            attribute("cap_ScopeRowVersion", "Exact referenced scope rowversion", length=20),
            choice("cap_Attestation", "Human sponsorship decision",
                   [(100000000, "Accepted"), (100000001, "Declined")]),
            attribute("cap_SponsorConditions", "Human sponsorship conditions",
                      kind="Memo", length=4000),
        ],
        BOARD: [
            attribute("cap_ScopeRowVersion", "Exact referenced scope rowversion", length=20),
            attribute("cap_SponsorRowVersion", "Exact referenced sponsor rowversion", length=20),
            choice("cap_Decision", "Human board decision",
                   [(100000000, "Approved"), (100000001, "Rejected")]),
            attribute("cap_ApprovalConditions", "Exact approval conditions or explicit none",
                      kind="Memo", length=8000),
            attribute("cap_DecisionRationale", "Human decision rationale",
                      kind="Memo", length=4000),
        ],
    }
    names = {
        SCOPE: ("cap_BusinessScopeVersion", "Business Scope Version"),
        SPONSOR: ("cap_SponsorAttestation", "Sponsor Attestation"),
        BOARD: ("cap_BoardDecision", "Board Decision"),
    }
    return {
        logical: {
            "@odata.type": NAMESPACE + "EntityMetadata",
            "SchemaName": names[logical][0], "EntitySetName": logical + "s",
            "DisplayName": label(names[logical][1]),
            "DisplayCollectionName": label(names[logical][1] + "s"),
            "Description": label(
                "Human authority storage authoring only. No accepted record is authoritative "
                "until independent server identity, immutability and binding enforcement is proved."
            ),
            "OwnershipType": "UserOwned", "HasActivities": False, "HasNotes": False,
            "IsActivity": False, "IsOptimisticConcurrencyEnabled": True,
            "IsAuditEnabled": {"Value": True},
            "Attributes": copy.deepcopy(common) + fields[logical],
        }
        for logical in TABLES
    }


def relationship_definitions():
    result = []
    for source, target, lookup in (
        (SCOPE, SPONSOR, "cap_ScopeVersionId"),
        (SCOPE, BOARD, "cap_ScopeVersionId"),
        (SPONSOR, BOARD, "cap_SponsorAttestationId"),
    ):
        schema = "cap_" + source.removeprefix("cap_") + "_" + target.removeprefix("cap_")
        result.append({
            "@odata.type": NAMESPACE + "OneToManyRelationshipMetadata",
            "SchemaName": schema,
            "ReferencedEntity": source, "ReferencedAttribute": source + "id",
            "ReferencingEntity": target,
            "ReferencingEntityNavigationPropertyName": lookup,
            "ReferencedEntityNavigationPropertyName": schema,
            "AssociatedMenuConfiguration": {"Behavior": "DoNotDisplay", "Group": "Details",
                                            "Order": 10000},
            "CascadeConfiguration": {
                "Assign": "NoCascade", "Delete": "Restrict", "Merge": "NoCascade",
                "Reparent": "NoCascade", "Share": "NoCascade", "Unshare": "NoCascade",
            },
            "Lookup": {
                "@odata.type": NAMESPACE + "LookupAttributeMetadata",
                "SchemaName": lookup, "AttributeType": "Lookup",
                "AttributeTypeName": {"Value": "LookupType"},
                "DisplayName": label(lookup.removeprefix("cap_")),
                "RequiredLevel": {"Value": "ApplicationRequired"},
                "IsAuditEnabled": {"Value": True},
            },
        })
    return result


def role_requests():
    """Unassigned, table-only definitions, not an additive effective-rights claim."""
    return {
        "Capstone Authority Scope Submitter": {
            SCOPE: {"Create": "Basic", "Read": "Basic"},
        },
        "Capstone Authority Human Sponsor": {
            SCOPE: {"Read": "Local", "AppendTo": "Local"},
            SPONSOR: {"Create": "Basic", "Read": "Basic", "Append": "Basic"},
        },
        "Capstone Authority Human Board Recorder": {
            SCOPE: {"Read": "Local", "AppendTo": "Local"},
            SPONSOR: {"Read": "Local", "AppendTo": "Local"},
            BOARD: {"Create": "Basic", "Read": "Basic", "Append": "Basic"},
        },
        "Capstone Authority Preparation Reader": {
            table: {"Read": "Local"} for table in TABLES
        },
    }


def collection(value):
    require(type(value) is dict and type(value.get("value")) is list
            and "@odata.nextLink" not in value, "Expected complete, unpaged Web API collection")
    require(all(type(row) is dict for row in value["value"]), "Invalid collection row")
    return value["value"]


def _assert_subset(expected, actual, location):
    if isinstance(expected, dict):
        require(isinstance(actual, dict), location + ": object missing")
        for key, value in expected.items():
            if key == "@odata.type":
                require(str(actual.get(key, "")).lstrip("#") == value,
                        location + ": metadata type differs")
            else:
                require(key in actual, location + ": missing " + key)
                _assert_subset(value, actual[key], location + "." + key)
    elif isinstance(expected, list):
        require(isinstance(actual, list) and len(actual) >= len(expected), location + ": list differs")
        for item in expected:
            matches = [row for row in actual if isinstance(row, dict)
                       and all(row.get(key) == item[key] for key in ("LanguageCode", "Value")
                               if key in item)]
            require(len(matches) == 1, location + ": ambiguous list item")
            _assert_subset(item, matches[0], location)
    else:
        require(type(actual) is type(expected) and actual == expected, location + ": value differs")


def _attribute_expectations(definition, actual=None):
    expected = {key: value for key, value in definition.items()
                if key not in {"DisplayName", "Description", "OptionSet"}}
    if (definition.get("SchemaName") == "cap_Name"
            and definition.get("IsPrimaryName") is True
            and isinstance(actual, dict)
            and (actual.get("RequiredLevel", {}).get("Value"), actual.get("MaxLength"))
            == OBSERVED_PRIMARY_TITLE_NORMALIZATION):
        expected["RequiredLevel"] = {"Value": OBSERVED_PRIMARY_TITLE_NORMALIZATION[0]}
        expected["MaxLength"] = OBSERVED_PRIMARY_TITLE_NORMALIZATION[1]
    return expected


def _check_derived_choice_label(table, logical, actual, attributes, definitions):
    """Validate the observed read-only Virtual label, never a suffix-only exception."""
    parents = {
        definition["SchemaName"].lower(): definition
        for definition in definitions if definition.get("AttributeType") == "Picklist"
    }
    candidates = {name + "name": name for name in parents}
    if logical not in candidates:
        return False
    parent_name = candidates[logical]
    parent = attributes.get(parent_name)
    require(isinstance(parent, dict), "Derived choice label has no declared parent")
    _assert_subset({
        "@odata.type": NAMESPACE + "PicklistAttributeMetadata",
        "AttributeType": "Picklist", "AttributeTypeName": {"Value": "PicklistType"},
        "AttributeOf": None, "IsLogical": False, "IsCustomAttribute": True,
        "IsValidForCreate": True, "IsValidForRead": True, "IsValidForUpdate": True,
    }, parent, table + "." + parent_name)
    _assert_subset({
        "LogicalName": logical, "SchemaName": parent_name + "Name",
        "EntityLogicalName": table, "AttributeOf": parent_name,
        "AttributeType": "Virtual", "AttributeTypeName": {"Value": "VirtualType"},
        "IsLogical": True, "IsCustomAttribute": True, "IsPrimaryId": False,
        "IsPrimaryName": False, "IsValidForCreate": False, "IsValidForUpdate": False,
        "IsValidForRead": True, "IsValidODataAttribute": False,
        "SourceType": None, "IsAuditEnabled": {"Value": False},
    }, actual, table + "." + logical)
    if "@odata.type" in actual:
        _assert_subset({"@odata.type": NAMESPACE + "AttributeMetadata"}, actual, table + "." + logical)
    guid(actual.get("MetadataId"))
    require(actual["MetadataId"] != parent.get("MetadataId"),
            "Derived choice label metadata ID collides with its parent")
    return True


def _check_derived_lookup_label(table, logical, actual, attributes):
    """Validate a read-only String projection of one of the three declared lookups."""
    candidates = [
        relation for relation in relationship_definitions()
        if relation["ReferencingEntity"] == table
        and relation["Lookup"]["SchemaName"].lower() + "name" == logical
    ]
    if not candidates:
        return False
    require(len(candidates) == 1, "Ambiguous declared lookup label")
    relation = candidates[0]
    parent_name = relation["Lookup"]["SchemaName"].lower()
    parent = attributes.get(parent_name)
    require(type(parent) is dict, "Derived lookup label has no declared parent")
    check_relationship_lookup(parent, relation["SchemaName"])
    _assert_subset({"IsCustomAttribute": True}, parent, table + "." + parent_name)
    _assert_subset({
        "@odata.type": NAMESPACE + "StringAttributeMetadata",
        "LogicalName": logical, "SchemaName": relation["Lookup"]["SchemaName"] + "Name",
        "EntityLogicalName": table, "AttributeOf": parent_name,
        "AttributeType": "String", "AttributeTypeName": {"Value": "StringType"},
        "IsLogical": True, "IsCustomAttribute": True, "IsPrimaryId": False,
        "IsPrimaryName": False, "IsValidForCreate": False, "IsValidForUpdate": False,
        "IsValidForRead": True, "IsValidODataAttribute": False,
        "SourceType": 0, "Format": "Text", "FormatName": {"Value": "Text"},
        "RequiredLevel": {"Value": "None"}, "IsAuditEnabled": {"Value": True},
    }, actual, table + "." + logical)
    guid(actual.get("MetadataId"))
    require(all(actual["MetadataId"] != attribute.get("MetadataId")
                for name, attribute in attributes.items() if name != logical),
            "Derived lookup label metadata ID collides with another column")
    return True


def check_tables(response, *, readback=False, relationships=False):
    """Reject drift; absence is create-only, exact presence reuse-only, never upsert."""
    rows = collection(response)
    require(len({row.get("LogicalName") for row in rows}) == len(rows), "Duplicate table metadata")
    by_name = {row.get("LogicalName"): row for row in rows}
    require(set(by_name) <= set(TABLES), "Unexpected table in fixed metadata response")
    definitions = table_definitions()
    result = {}
    for name in TABLES:
        if name not in by_name:
            require(not readback, "Missing created table: " + name)
            result[name] = "create_only_after_fresh_native_preflight"
            continue
        row = by_name[name]
        guid(row.get("MetadataId"))
        for key in ("SchemaName", "EntitySetName", "OwnershipType", "IsActivity",
                    "HasActivities", "HasNotes", "IsOptimisticConcurrencyEnabled", "IsAuditEnabled"):
            _assert_subset(definitions[name][key], row.get(key), name + "." + key)
        require(row.get("PrimaryIdAttribute") == name + "id"
                and row.get("PrimaryNameAttribute") == "cap_name", "Primary columns differ")
        attrs = row.get("Attributes")
        require(type(attrs) is list and all(type(a) is dict for a in attrs),
                "Expanded Attributes required")
        require(len({a.get("LogicalName") for a in attrs}) == len(attrs), "Duplicate attributes")
        by_attr = {a.get("LogicalName"): a for a in attrs}
        expected = list(definitions[name]["Attributes"])
        lookups = [r["Lookup"] for r in relationship_definitions()
                   if r["ReferencingEntity"] == name]
        if relationships:
            expected += lookups
        allowed = {a["SchemaName"].lower() for a in expected + lookups} | {name + "id"}
        derived_choice_labels = 0
        derived_lookup_labels = 0
        for logical in sorted({a for a in by_attr if a and a.startswith("cap_")} - allowed):
            if _check_derived_choice_label(name, logical, by_attr[logical], by_attr, expected):
                derived_choice_labels += 1
            elif _check_derived_lookup_label(name, logical, by_attr[logical], by_attr):
                derived_lookup_labels += 1
            else:
                require(False, f"Unexpected custom column in {name}: {logical}; review collision, never adopt")
        normalized_primary_title = False
        for attr in expected:
            logical = attr["SchemaName"].lower()
            require(logical in by_attr, "Missing custom column: " + logical)
            expectations = _attribute_expectations(attr, by_attr[logical])
            normalized_primary_title |= expectations != _attribute_expectations(attr)
            _assert_subset(expectations, by_attr[logical], name + "." + logical)
        for logical, kind in SYSTEM_COLUMNS.items():
            require(logical in by_attr and by_attr[logical].get("AttributeType") == kind,
                    "Native actor/owner/time/rowversion metadata missing: " + logical)
        require(by_attr.get(name + "id", {}).get("AttributeType") == "Uniqueidentifier",
                "Native primary GUID metadata missing")
        result[name] = (
            "metadata_reuse_observed_primary_title_None_850_no_write"
            if normalized_primary_title else "exact_metadata_reuse_no_write"
        )
        if derived_choice_labels:
            result[name] += "_with_verified_readonly_virtual_choice_label"
        if derived_lookup_labels:
            result[name] += "_with_verified_readonly_derived_lookup_label"
    return result


def check_choices(response, table):
    require(table in TABLES, "Unknown table")
    actual = collection(response)
    expected = [a for a in table_definitions()[table]["Attributes"]
                if a["AttributeType"] == "Picklist"]
    require(len(actual) == len(expected), "Unexpected choice columns")
    for attr in expected:
        matches = [row for row in actual if row.get("SchemaName") == attr["SchemaName"]]
        require(len(matches) == 1, "Choice metadata missing")
        options = matches[0].get("OptionSet", {})
        require(options.get("IsGlobal") is False
                and options.get("OptionSetType") == "Picklist", "Choice scope/type differs")
        require(len(options.get("Options", [])) == len(attr["OptionSet"]["Options"]),
                "Unexpected choice options")
        _assert_subset(attr["OptionSet"]["Options"], options["Options"], "choices")
        require(matches[0].get("DefaultFormValue") in (None, -1), "No accepted/approved default allowed")
    return "choice_labels_and_values_match_no_approval_default"


def check_relationships(response, *, readback=False):
    rows = collection(response)
    names = [row.get("SchemaName") for row in rows]
    require(len(names) == len(set(names)), "Duplicate relationships")
    for row in rows:
        guid(row.get("MetadataId"))
    require(len({row["MetadataId"] for row in rows}) == len(rows),
            "Duplicate relationship metadata identities")
    expected = relationship_definitions()
    require(set(names) <= {r["SchemaName"] for r in expected}, "Unexpected relationship")
    result = {}
    for relation in expected:
        name = relation["SchemaName"]
        matches = [row for row in rows if row.get("SchemaName") == name]
        if not matches:
            require(not readback, "Missing relationship: " + name)
            result[name] = "create_only_after_fresh_native_preflight"
            continue
        row = matches[0]
        guid(row.get("MetadataId"))
        expected_readback = {k: v for k, v in relation.items()
                             if k not in {"Lookup", "AssociatedMenuConfiguration"}}
        expected_readback["ReferencingAttribute"] = relation["Lookup"]["SchemaName"].lower()
        if "@odata.type" not in row:
            require(row.get("RelationshipType") == "OneToManyRelationship",
                    name + ": absent OData subtype requires the exact native relationship discriminator")
            del expected_readback["@odata.type"]
        if "RelationshipType" in row:
            require(row["RelationshipType"] == "OneToManyRelationship",
                    name + ": relationship discriminator conflicts with the expected subtype")
        _assert_subset(expected_readback, row, name)
        result[name] = "exact_metadata_reuse_no_write"
    return result


def check_relationship_object(response, schema, metadata_id):
    """Reconcile the exact acknowledged object; an empty filtered list is not absence."""
    guid(metadata_id)
    require(type(response) is dict and response.get("MetadataId") == metadata_id,
            "Acknowledged relationship metadata ID differs")
    require(response.get("SchemaName") == schema
            and schema in {r["SchemaName"] for r in relationship_definitions()},
            "Acknowledged relationship schema differs from the reviewed request")
    check_relationships({"value": [response]})
    return "exact_acknowledged_relationship_readback_no_write"


def check_relationship_lookup(response, schema):
    relations = [r for r in relationship_definitions() if r["SchemaName"] == schema]
    require(len(relations) == 1, "Unknown relationship schema")
    relation = relations[0]
    require(type(response) is dict, "Expected exact lookup metadata object")
    guid(response.get("MetadataId"))
    expected = _attribute_expectations(relation["Lookup"])
    expected.update({
        "LogicalName": relation["Lookup"]["SchemaName"].lower(),
        "EntityLogicalName": relation["ReferencingEntity"],
        "AttributeOf": None, "IsLogical": False,
        "IsValidForCreate": True, "IsValidForUpdate": True, "IsValidForRead": True,
    })
    _assert_subset(expected, response, "acknowledged_relationship_lookup")
    require(response.get("Targets") == [relation["ReferencedEntity"]], "Lookup targets differ")
    return "exact_acknowledged_relationship_lookup_readback_no_write"


def _audit_repair_binding(snapshot, relationship=None, selected_metadata_id=None):
    require(type(snapshot) is dict, "Expected reviewed lookup snapshot")
    relations = [r for r in relationship_definitions()
                 if r["ReferencingEntity"] == snapshot.get("EntityLogicalName")
                 and r["Lookup"]["SchemaName"].lower() == snapshot.get("LogicalName")]
    require(len(relations) == 1, "Audit repair is restricted to the three fixed authority lookup tuples")
    relation = relations[0]
    schema = relation["SchemaName"]
    if schema == AUDIT_REPAIR_SCHEMA:
        metadata_id = selected_metadata_id or AUDIT_REPAIR_LOOKUP_ID
        require(metadata_id == AUDIT_REPAIR_LOOKUP_ID, "Original sponsor lookup ID must remain pinned")
        relationship_id = AUDIT_REPAIR_RELATION_ID
    else:
        require(selected_metadata_id is not None and type(relationship) is dict,
                "Another fixed lookup requires its explicitly selected GUID and acknowledged relationship")
        metadata_id = selected_metadata_id
        relationship_id = relationship.get("MetadataId")
    guid(metadata_id)
    if relationship is not None:
        check_relationship_object(relationship, schema, relationship_id)
    return relation, metadata_id, relationship_id


def prepare_lookup_audit_repair(snapshot, current, relationship=None, selected_metadata_id=None):
    """One explicit metadata PUT proposal, never a relaxation of the audit gate."""
    relation, metadata_id, relationship_id = _audit_repair_binding(
        snapshot, relationship, selected_metadata_id)
    schema = relation["SchemaName"]
    for value in (snapshot, current):
        require(type(value) is dict and value.get("MetadataId") == metadata_id,
                "Audit repair lookup differs from the explicitly selected metadata GUID")
        audit = value.get("IsAuditEnabled", {})
        require(audit.get("Value") is False and audit.get("CanBeChanged") is True
                and audit.get("ManagedPropertyLogicalName") == "canmodifyauditsettings",
                "Repair requires the observed false, changeable audit setting")
        require(value.get("IsCustomAttribute") is True and value.get("IsManaged") is False
                and value.get("IsCustomizable", {}).get("Value") is True,
                "Only the observed customizable unmanaged custom lookup may be repaired")
        candidate = copy.deepcopy(value)
        candidate["IsAuditEnabled"]["Value"] = True
        check_relationship_lookup(candidate, schema)
    before = {key: copy.deepcopy(value) for key, value in snapshot.items() if key != "@odata.context"}
    fresh = {key: copy.deepcopy(value) for key, value in current.items() if key != "@odata.context"}
    require(before == fresh, "Lookup changed since the reviewed snapshot; do not overwrite concurrent metadata")
    body = copy.deepcopy(fresh)
    body["IsAuditEnabled"]["Value"] = True
    proposal = request(
        f"EntityDefinitions(LogicalName='{relation['ReferencingEntity']}')/Attributes({metadata_id})",
        body,
    )
    proposal["method"] = "PUT"
    proposal["headers"]["MSCRM.MergeLabels"] = "true"
    return {
        "status": "explicit_single_lookup_audit_definition_repair_for_operator_review",
        "tenant_id": TENANT, "environment_id": ENVIRONMENT,
        "lookup_metadata_id": metadata_id,
        "relationship_schema": schema,
        "relationship_metadata_id": relationship_id,
        "table_metadata_id": AUTHORITY_TABLE_METADATA_IDS[relation["ReferencingEntity"]],
        "only_intended_change": "IsAuditEnabled.Value: false -> true",
        "request": proposal,
        "native_identity_verified": False, "native_authorization_complete": False,
        "audit_runtime_effective_verified": False,
        "publication_authorized": False,
        "activation_gate": "Microsoft documents table-customization publication before audit changes "
                           "take effect. No PublishXml is included or authorized. Organization audit "
                           "configuration, retention and actual audit events remain separate gates.",
        "concurrency_boundary": "Entire reviewed/current JSON must match except @odata.context. "
                                "Fresh reads plus this runner's local lock are NOT an atomic metadata "
                                "compare-and-swap against other makers; serialize external authoring.",
        "official_sources": [
            DOC_ROOT + "webapi/create-update-column-definitions-using-web-api#update-a-column",
            DOC_ROOT + "auditing/configure#enable-or-disable-auditing-for-columns",
        ],
    }


def check_lookup_audit_repair_readback(response, snapshot, relationship=None, selected_metadata_id=None):
    proposal = prepare_lookup_audit_repair(snapshot, snapshot, relationship, selected_metadata_id)
    require(response.get("MetadataId") == proposal["lookup_metadata_id"], "Repair readback lookup ID differs")
    check_relationship_lookup(response, proposal["relationship_schema"])
    expected = proposal["request"]["body"]
    ignored = {"@odata.context", "ModifiedOn", "HasChanged"}
    require({k: v for k, v in response.items() if k not in ignored}
            == {k: v for k, v in expected.items() if k not in ignored},
            "Audit repair readback changed metadata beyond the audit flag/server modification markers")
    return "lookup_audit_definition_true_readback_only_publication_and_runtime_unproved"


def resolve_roles(metadata, business_unit):
    """Resolve environment-specific privilege IDs; no invented privilege names/IDs."""
    guid(business_unit)
    check_tables(metadata, readback=True, relationships=True)
    by_table = {row["LogicalName"]: row for row in collection(metadata)}
    requests = []
    for name, tables in role_requests().items():
        privileges = []
        for table, types in tables.items():
            native = by_table[table].get("Privileges")
            require(type(native) is list, "Native Privileges metadata required")
            for kind, depth in types.items():
                require(kind in ALLOWED_PRIVILEGES and depth in DEPTHS, "Forbidden privilege/depth")
                matches = [p for p in native if p.get("PrivilegeType") == kind]
                require(len(matches) == 1, "Missing or ambiguous native privilege: " + table + "/" + kind)
                match = matches[0]
                guid(match.get("PrivilegeId"))
                require(match.get("CanBe" + depth) is True, "Native depth not supported")
                privileges.append({"PrivilegeId": match["PrivilegeId"], "Depth": depth,
                                   "BusinessUnitId": business_unit})
        require(len({p["PrivilegeId"] for p in privileges}) == len(privileges),
                "Privilege ID collision across tables/types")
        role_id = str(uuid.uuid5(uuid.UUID(TENANT), ENVIRONMENT + ":" + business_unit + ":" + name))
        requests.append({
            "name": name, "role_id": role_id,
            "preflight": "roles?$select=roleid,name,_businessunitid_value&$filter="
                         f"(name eq '{name}') or (roleid eq {role_id})",
            "create": request("roles", {
                "roleid": role_id, "name": name,
                "businessunitid@odata.bind": "/businessunits(" + business_unit + ")",
            }),
            "replace_only_on_new_unassigned_role": request(
                f"roles({role_id})/{NAMESPACE}ReplacePrivilegesRole",
                {"Privileges": privileges}),
            "readback_role": f"roles({role_id})?$select=roleid,name,_businessunitid_value",
            "readback_privileges": f"RetrieveRolePrivilegesRole(RoleId={role_id})",
            "assignment_authorized": False,
        })
    return requests


def check_role(plan, role_response, privilege_response=None, *, readback=False):
    rows = collection(role_response)
    if not rows:
        require(not readback, "Role missing after create")
        return "create_only_then_replace_only_while_new_unassigned"
    require(len(rows) == 1, "Role name/ID collision")
    expected = plan["create"]["body"]
    row = rows[0]
    bu = expected["businessunitid@odata.bind"].split("(")[1].rstrip(")")
    require(row.get("roleid") == plan["role_id"] and row.get("name") == plan["name"]
            and row.get("_businessunitid_value") == bu, "Existing role identity/scope differs")
    require(type(privilege_response) is dict
            and type(privilege_response.get("RolePrivileges")) is list,
            "Existing/readback role requires complete privilege readback")
    actual = privilege_response["RolePrivileges"]
    wanted = plan["replace_only_on_new_unassigned_role"]["body"]["Privileges"]
    require(len(actual) == len(wanted), "Extra/missing role privileges; never silently replace")
    by_id = {p.get("PrivilegeId"): p for p in actual}
    require(len(by_id) == len(actual), "Duplicate role privileges")
    for privilege in wanted:
        native = by_id.get(privilege["PrivilegeId"], {})
        depth = native.get("Depth")
        require(type(depth) in (str, int), "Invalid privilege depth")
        require(depth in (privilege["Depth"], str(DEPTHS[privilege["Depth"]]),
                          DEPTHS[privilege["Depth"]]), "Privilege depth differs")
        require(native.get("BusinessUnitId") == bu, "Privilege business unit differs")
    return "exact_unassigned_definition_reuse_no_write_assignments_not_checked"


def check_role_inspection_acknowledgment(prior, role_id, business_unit, package_hash,
                                        helper_hash, source_hash, reviewed_source_hash):
    """Bind read-only inspection to a reviewed single-role creation, not a repair grant."""
    for digest in (package_hash, helper_hash, source_hash, reviewed_source_hash):
        require(type(digest) is str and re.fullmatch(r"[0-9a-f]{64}", digest),
                "Inspection requires explicit canonical SHA256 bindings")
    require(source_hash == reviewed_source_hash, "Reviewed role receipt hash differs")
    require(type(prior) is dict and prior.get("phase") == "CreateRoles",
            "Inspection requires the reviewed CreateRoles receipt")
    expected_scope = {
        "tenant_id": TENANT, "environment_id": ENVIRONMENT,
        "subscription_id": "e0e0e0e0-0000-4000-8000-000000000002",
        "expected_actor_id": "e0e0e0e0-0000-4000-8000-000000000005",
        "expected_dataverse_user_id": "e0e0e0e0-0000-4000-8000-000000000006",
        "expected_organization_id": "e0e0e0e0-0000-4000-8000-000000000004",
        "actual_business_unit_id": guid(business_unit),
        "package_sha256": package_hash, "token_helper_sha256": helper_hash,
        "cloud_write_attempts": 1, "role_assignments": 0, "business_record_writes": 0,
        "publication_requests": 0, "model_calls": 0,
        "native_authorization_complete": False, "authoritatively_validated_decisions": False,
    }
    _assert_subset(expected_scope, prior, "reviewed_role_receipt")
    guid(role_id)
    names = [name for name in role_requests() if str(uuid.uuid5(
        uuid.UUID(TENANT), ENVIRONMENT + ":" + business_unit + ":" + name)) == role_id]
    require(len(names) == 1, "Selected role is outside the fixed manifest name/GUID/business unit")
    entries = prior.get("created_ids")
    require(type(entries) is list and len(entries) == 1 and type(entries[0]) is dict,
            "Inspection requires exactly one acknowledged role POST, not an ambiguous partial run")
    expected_ack = {
        "intent": names[0], "path": "roles", "role_id": role_id, "schema_name": None,
        "entity_id": "https://example-org.crm.dynamics.com/api/data/v9.2/roles("
                     + role_id + ")",
    }
    require(entries[0] == expected_ack, "Role acknowledgment name/ID/URL differs from the fixed manifest")
    if "explicitly_selected_roles" in prior:
        require(prior["explicitly_selected_roles"] == names,
                "Creation receipt explicit role selection differs from the acknowledgment")
    return {
        "role_id": role_id, "name": names[0], "business_unit_id": business_unit,
        "source_receipt_sha256": source_hash, "package_sha256": package_hash,
        "token_helper_sha256": helper_hash,
        "privileges_query": f"RetrieveRolePrivilegesRole(RoleId={role_id})",
        "repair_authorized": False, "role_assignments_authorized": False,
        "native_authorization_complete": False,
    }


def load_reviewed_role_inspection(path, digest, creation_path, creation_digest, role_id,
                                  business_unit, package_hash, helper_hash, runner_hash, checker_hash,
                                  *, now=None):
    """Verify local inspection artifacts and age; this is not an atomic native lock."""
    path, creation_path = Path(path), Path(creation_path)
    raw = path.read_bytes()
    require(hashlib.sha256(raw).hexdigest() == digest, "Reviewed inspection receipt hash differs")
    receipt = strict_json(raw.decode("utf-8-sig"))
    creation_raw = creation_path.read_bytes()
    creation = strict_json(creation_raw.decode("utf-8-sig"))
    binding = check_role_inspection_acknowledgment(
        creation, role_id, business_unit, package_hash,
        helper_hash, hashlib.sha256(creation_raw).hexdigest(), creation_digest)
    _assert_subset({key: creation[key] for key in (
        "tenant_id", "environment_id", "subscription_id", "expected_actor_id",
        "expected_dataverse_user_id", "expected_organization_id")}, receipt, "inspection_scope")
    _assert_subset({
        "phase": "InspectRoleDefaults", "status": "phase_completed_authoring_only",
        "cloud_write_attempts": 0, "role_assignments": 0, "publication_requests": 0,
        "business_record_writes": 0, "model_calls": 0, "inspected_role_id": role_id,
        "package_sha256": package_hash, "token_helper_sha256": helper_hash,
        "actual_business_unit_id": business_unit, "runner_sha256": runner_hash,
        "checker_sha256": checker_hash, "reconciliation_source_sha256": creation_digest,
        "native_authorization_complete": False, "authoritatively_validated_decisions": False,
    }, receipt, "reviewed_inspection")
    require(Path(receipt.get("reconciliation_source_receipt", "")).resolve() == creation_path.resolve(),
            "Inspection creation-receipt provenance differs")
    now = now or datetime.now(timezone.utc)
    started = datetime.fromisoformat(receipt["started_at"].replace("Z", "+00:00"))
    finished = datetime.fromisoformat(receipt["finished_at"].replace("Z", "+00:00"))
    require(started.tzinfo is not None and finished.tzinfo is not None
            and started <= finished <= now + timedelta(seconds=5)
            and now - started <= timedelta(minutes=15), "Inspection is stale/future; obtain a fresh reviewed inspection")
    summary = receipt.get("role_defaults_inspection")
    _assert_subset({
        "role_id": role_id, "source_receipt_sha256": creation_digest,
        "assignment_queries_resolved": True, "source_receipt_unchanged": True,
        "zero_assignments_observed": True, "personal_rows_retained": False,
        "definition_validated": False, "repair_authorized": False,
    }, summary, "reviewed_inspection_summary")

    def artifact(pattern, expected_hash):
        matches = list(path.parent.glob(pattern))
        require(len(matches) == 1, "Missing/ambiguous inspection artifact: " + pattern)
        content = matches[0].read_bytes()
        require(hashlib.sha256(content).hexdigest() == expected_hash,
                "Inspection artifact hash differs: " + pattern)
        return strict_json(content.decode("utf-8-sig"))

    require(artifact("*-role-defaults-readonly-inspection-summary.json",
                     receipt.get("role_inspection_summary_sha256")) == summary,
            "Inspection summary/receipt differs")
    identity = artifact("*-inspected-role-identity-flags.json", summary.get("identity_capture_sha256"))
    privileges = artifact("*-inspected-actual-role-privileges.json", summary.get("privilege_capture_sha256"))
    require(identity == {
        "roleid": role_id, "name": binding["name"], "business_unit_id": business_unit,
        "isautoassigned": 0, "role_template_id": None, "flags_resolved": True,
    }, "Reviewed role identity/autogrant/template differs")
    proofs = summary.get("association_proofs")
    navigations = {"systemuserroles_association", "teamroles_association",
                   "applicationuserrole", "application_role"}
    require(type(proofs) is list and len(proofs) == 4
            and {p.get("navigation") for p in proofs} == navigations,
            "Inspection requires all four unique association proofs")
    for proof in proofs:
        navigation = proof["navigation"]
        _assert_subset({
            "query_succeeded": True, "presence": False, "returned_count": 0, "total_count": 0,
            "has_next_link": False, "sample_sha256": hashlib.sha256(b"[]").hexdigest(),
            "personal_rows_retained": False, "query": f"roles({role_id})/{navigation}?$top=1",
        }, proof, "reviewed_association")
        observed = datetime.fromisoformat(proof["observed_at"].replace("Z", "+00:00"))
        require(started <= observed <= finished, "Association proof is outside the inspection window")
        actual = artifact("*-role-association-presence-" + navigation + ".json", proof.get("capture_sha256"))
        require(actual == {k: v for k, v in proof.items() if k != "capture_sha256"},
                "Association proof/receipt differs")
    require(type(privileges) is dict and type(privileges.get("RolePrivileges")) is list,
            "Complete reviewed privilege snapshot required")
    ids = [guid(p.get("PrivilegeId")) for p in privileges["RolePrivileges"]]
    require(len(ids) == len(set(ids)), "Duplicate reviewed privileges")
    return {"binding": binding, "identity": identity, "privileges": privileges}


def compare_role_repair_snapshot(reviewed, identity, privileges, summary):
    """Compare every captured identity/privilege property; association times may advance."""
    require(identity == reviewed["identity"], "Role identity/flags drifted since reviewed inspection")
    require(type(privileges) is dict and set(privileges) == {"RolePrivileges"}
            and type(privileges["RolePrivileges"]) is list, "Full current privilege snapshot required")
    canonical = lambda value: sorted(json.dumps(p, sort_keys=True) for p in value["RolePrivileges"])
    require(canonical(privileges) == canonical(reviewed["privileges"]),
            "Full privilege snapshot drifted since reviewed inspection")
    _assert_subset({
        "role_id": reviewed["binding"]["role_id"], "assignment_queries_resolved": True,
        "zero_assignments_observed": True, "source_receipt_unchanged": True,
    }, summary, "fresh_unassigned_snapshot")


def check_role_repair_readback(plan, identity, privileges, summary):
    require(identity == {
        "roleid": plan["role_id"], "name": plan["name"],
        "business_unit_id": plan["create"]["body"]["businessunitid@odata.bind"].split("(")[1].rstrip(")"),
        "isautoassigned": 0, "role_template_id": None, "flags_resolved": True,
    }, "Post-repair identity/autogrant/template differs: HOLD")
    _assert_subset({"role_id": plan["role_id"], "assignment_queries_resolved": True,
                    "zero_assignments_observed": True}, summary, "post_repair_assignments")
    for privilege in privileges.get("RolePrivileges", []):
        require(privilege.get("RecordFilterId") == str(uuid.UUID(int=0))
                and privilege.get("RecordFilterUniqueName") == "", "Unexpected privilege record filter: HOLD")
    rows = {"value": [{"roleid": identity["roleid"], "name": identity["name"],
                       "_businessunitid_value": identity["business_unit_id"]}]}
    check_role(plan, rows, privileges, readback=True)
    return "exact_role_privilege_definition_and_unassigned_readback_only_not_native_authority"


def request(path, body):
    return {"method": "POST", "relative_url": path, "headers": {
        "Accept": "application/json", "Content-Type": "application/json; charset=utf-8",
        "OData-MaxVersion": "4.0", "OData-Version": "4.0",
        "MSCRM.SolutionUniqueName": SOLUTION,
    }, "body": body}


def authoring_package():
    definitions = table_definitions()
    relations = relationship_definitions()
    filter_tables = " or ".join("LogicalName eq '" + table + "'" for table in TABLES)
    filter_relations = " or ".join("SchemaName eq '" + r["SchemaName"] + "'" for r in relations)
    query = "EntityDefinitions?$select=MetadataId,LogicalName,SchemaName,EntitySetName," \
            "OwnershipType,PrimaryIdAttribute,PrimaryNameAttribute,IsActivity,HasActivities," \
            "HasNotes,IsOptimisticConcurrencyEnabled,IsAuditEnabled,Privileges&$expand=Attributes" \
            "&$filter=(" + filter_tables + ")"
    return {
        "status": "local_metadata_authoring_only_enforcement_not_implemented",
        "tenant_id": TENANT, "environment_id": ENVIRONMENT, "solution": SOLUTION,
        "publisher_prefix": "cap", "native_identity_verified": False,
        "native_authorization_complete": False, "authoritatively_validated_decisions": False,
        "source_bot_allowlist": list(SOURCES), "business_rows": [],
        "preflight": {
            "solution": "solutions?$select=solutionid,uniquename,ismanaged,_publisherid_value"
                        "&$filter=uniquename eq '" + SOLUTION + "'",
            "publisher": "publishers?$select=publisherid,customizationprefix"
                         "&$filter=customizationprefix eq 'cap'",
            "tables": query,
            "relationships": "RelationshipDefinitions/" + NAMESPACE
                             + "OneToManyRelationshipMetadata?$filter=(" + filter_relations + ")",
            "choices": {
                table: f"EntityDefinitions(LogicalName='{table}')/Attributes/"
                       + NAMESPACE + "PicklistAttributeMetadata?$expand=OptionSet"
                for table in (SPONSOR, BOARD)
            },
        },
        "ordered_table_requests": [request("EntityDefinitions", definitions[t]) for t in TABLES],
        "ordered_relationship_requests": [request("RelationshipDefinitions", r) for r in relations],
        "role_requests": role_requests(), "native_generated_columns": SYSTEM_COLUMNS,
        "binding_contract": {
            "source": "Existing allowlisted bot GUID + current native ETag, not display name.",
            "scope": "Native scope GUID + immutable positive scope version + native rowversion.",
            "sponsor": "Native sponsor GUID + exact scope lookup/rowversion + source binding + "
                       "accepted choice + native human createdby/createdon + sponsor conditions.",
            "board": "Native board GUID + exact scope and sponsor lookups/rowversions + matching "
                     "source/version/evidence hash + human choice/rationale/approval conditions "
                     "+ native human createdby/createdon. No input actor/timestamp columns.",
            "evidence_json": {
                "schema_version": 1, "additional_properties": False,
                "items_count": [1, 20], "item_properties": {
                    "kind": "literal governance_observation; technical evidence, never authority",
                    "record_id": "canonical nonzero GUID",
                    "row_version": "positive decimal Dataverse versionnumber as text",
                    "sha256": "64 lowercase hex; independently verify against native evidence",
                },
                "validation": "validate_evidence_json; also enforce independently in future server API",
            },
            "evidence_hash": "Server recomputes SHA-256 of UTF-8 JSON with sorted object keys, "
                             "compact separators, ensure_ascii=True, no nonfinite values; "
                             "the ordered reference list is significant. Hash is a binding, "
                             "not origin, correctness or human acceptance proof.",
        },
        "required_native_gates": GAPS, "official_sources": DOCS,
        "conflict_policy": [
            "Only a fresh successful, complete native collection read with zero exact matches "
            "permits a create. HTTP 401/403/429/5xx/network errors are NOT absence.",
            "Create tables first, read back, then relationships, then full table/choice/relationship "
            "readback. Only exact metadata may be reused; drift or unexpected custom columns stop.",
            "If POST fails/times out/duplicates, do not retry blindly. Re-read all exact identities. "
            "No PUT/PATCH/delete/automatic overwrite, no schema migration or cleanup.",
            "Before role creation search name OR deterministic ID across the environment. "
            "Reuse only matching ID/name/BU and EXACT privilege set. Collision stops.",
            "ReplacePrivilegesRole is only for the just-created, still-unassigned role; verify "
            "zero user/team assignments before replace. Never replace an existing role after "
            "a retry or failed readback. Extra default privileges stop until explicitly reviewed.",
            "Do not batch schema DDL as if it were the future human decision transaction.",
        ],
        "operator_commands": {
            "warning": "Examples ONLY, not an execution script. Parent must first satisfy all "
                       "independent native context gates. $VerifiedDataverseBase must be the "
                       "verified sandbox organization URL ending /api/data/v9.2/; "
                       "$VerifiedDataverseHeaders must come from that independently verified "
                       "Dataverse connection. No login/token acquisition is supplied here. "
                       "All response files below are new files inside the generated package.",
            "prepare": "python power-platform\\generators\\prepare_native_authority_backend.py prepare "
                       "--output .local-data\\native-authority-package",
            "load": "$p = Get-Content .\\.local-data\\native-authority-package\\authoring-package.json "
                    "-Raw | ConvertFrom-Json",
            "capture_tables": "$m = Invoke-RestMethod -Method Get -Headers "
                              "$VerifiedDataverseHeaders -Uri ($VerifiedDataverseBase + "
                              "$p.preflight.tables); $m | ConvertTo-Json -Depth 100 | "
                              "Set-Content .\\.local-data\\native-authority-package\\tables-preflight.json",
            "check_tables_before_create": "python power-platform\\generators\\prepare_native_authority_backend.py "
                                          "check-tables .local-data\\native-authority-package\\"
                                          "tables-preflight.json",
            "post_one_reviewed_request": "$r = Get-Content .\\.local-data\\native-authority-package\\"
                                        "01-request.json -Raw | ConvertFrom-Json; "
                                        "$h = @{}; foreach ($k in $VerifiedDataverseHeaders.Keys) "
                                        "{ $h[$k] = $VerifiedDataverseHeaders[$k] }; "
                                        "foreach ($k in $r.headers.psobject.Properties) "
                                        "{ $h[$k.Name] = $k.Value }; "
                                        "Invoke-RestMethod -Method Post -Headers $h "
                                        "-Uri ($VerifiedDataverseBase + $r.relative_url) "
                                        "-Body ([Text.Encoding]::UTF8.GetBytes("
                                        "($r.body | ConvertTo-Json -Depth 100 -Compress)))",
            "post_sequence": "Repeat that ONE-request command only for reviewed create-only "
                             "items. 01..03 are tables; recapture/assert tables before 04..06 "
                             "relationships. Do not loop/replay all items on resume.",
            "check_final_tables": "python power-platform\\generators\\prepare_native_authority_backend.py "
                                  "check-tables .local-data\\native-authority-package\\tables-readback.json "
                                  "--readback --relationships",
            "check_final_relationships": "python power-platform\\generators\\prepare_native_authority_backend.py "
                                         "check-relationships .local-data\\native-authority-package\\"
                                         "relationships-readback.json --readback",
            "check_sponsor_choices": "python power-platform\\generators\\prepare_native_authority_backend.py check-choices "
                                     "cap_sponsorattestation .local-data\\native-authority-package\\"
                                     "sponsor-choices-readback.json",
            "check_board_choices": "python power-platform\\generators\\prepare_native_authority_backend.py check-choices "
                                   "cap_boarddecision .local-data\\native-authority-package\\"
                                   "board-choices-readback.json",
            "resolve_roles": "python power-platform\\generators\\prepare_native_authority_backend.py resolve-roles "
                             ".local-data\\native-authority-package\\tables-readback.json "
                             "--business-unit VERIFIED_SANDBOX_BUSINESS_UNIT_GUID "
                             "--output .local-data\\native-authority-package\\role-plans.json",
            "check_role": "python power-platform\\generators\\prepare_native_authority_backend.py check-role "
                          ".local-data\\native-authority-package\\role-plans.json "
                          "--name \"Capstone Authority Human Board Recorder\" "
                          "--role-response .local-data\\native-authority-package\\board-role-readback.json "
                          "--privileges-response .local-data\\native-authority-package\\"
                          "board-role-privileges-readback.json --readback",
            "readback_capture": "Use the same explicit verified GET/capture pattern for "
                                "$p.preflight.relationships, each $p.preflight.choices value, "
                                "and fresh $p.preflight.tables. Role plan contains GET paths. "
                                "check-role expects {value:[role]}: capture the role preflight "
                                "collection again, not a single-entity response. Never treat "
                                "these local response checks as live identity/provenance proof.",
        },
        "deployment_prerequisites": [
            "Parent independently verifies the ACTUAL Dataverse token/connection tenant "
            + TENANT + ", sandbox environment " + ENVIRONMENT
            + ", organization URL/WhoAmI, caller and intended subscription/resource scope. "
            "Azure CLI success alone is not Dataverse identity proof. No context switch.",
            "Check existing unmanaged solution unique name and its actual publisher ID/prefix cap; "
            "select and verify the sandbox business unit GUID explicitly. No guessed org URL/BU.",
            "Setup authority permits metadata/role creation only; validate effective setup rights "
            "without granting anything. All four roles remain unassigned.",
            "No PublishXml/PublishAllXml, agent publication, flow activation, recurrence, app "
            "sharing, model execution, new service or spending occurs in this package.",
            "Metadata creation may be immediately available through Web API but no model-driven "
            "application publication is authorized. Parent must stop if publication is required.",
        ],
    }


def dump_new(path, value):
    with path.open("x", encoding="utf-8", newline="\n") as stream:
        json.dump(value, stream, indent=2, ensure_ascii=True, allow_nan=False)
        stream.write("\n")


def local_path(value):
    path = Path(value).resolve()
    require(path.is_relative_to(Path.cwd().resolve()), "Use a path inside the current project")
    return path


def load_file(value):
    return strict_json(local_path(value).read_text(encoding="utf-8-sig"))


def prepare(directory):
    directory = local_path(directory)
    directory.mkdir(parents=True, exist_ok=False)
    package = authoring_package()
    dump_new(directory / "authoring-package.json", package)
    for index, item in enumerate(package["ordered_table_requests"]
                                 + package["ordered_relationship_requests"], 1):
        dump_new(directory / f"{index:02d}-request.json", item)
    dump_new(directory / "file-integrity.json", {
        path.name: hashlib.sha256(path.read_bytes()).hexdigest()
        for path in sorted(directory.iterdir()) if path.is_file()
    })
    return {"status": package["status"], "output": str(directory),
            "tables": list(TABLES), "roles": list(role_requests()),
            "native_operations": 0, "authority_records": 0}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    create = commands.add_parser("prepare")
    create.add_argument("--output", required=True)
    tables = commands.add_parser("check-tables")
    tables.add_argument("response")
    tables.add_argument("--readback", action="store_true")
    tables.add_argument("--relationships", action="store_true")
    relations = commands.add_parser("check-relationships")
    relations.add_argument("response")
    relations.add_argument("--readback", action="store_true")
    relation_object = commands.add_parser("check-relationship-object")
    relation_object.add_argument("response")
    relation_object.add_argument("--schema", required=True)
    relation_object.add_argument("--metadata-id", required=True)
    lookup_object = commands.add_parser("check-relationship-lookup")
    lookup_object.add_argument("response")
    lookup_object.add_argument("--schema", required=True)
    audit_repair = commands.add_parser("prepare-lookup-audit-repair")
    audit_repair.add_argument("snapshot")
    audit_repair.add_argument("--current", required=True)
    audit_repair.add_argument("--output", required=True)
    audit_repair.add_argument("--relationship", required=True)
    audit_repair.add_argument("--lookup-metadata-id", required=True)
    audit_readback = commands.add_parser("check-lookup-audit-repair")
    audit_readback.add_argument("response")
    audit_readback.add_argument("--snapshot", required=True)
    audit_readback.add_argument("--relationship", required=True)
    audit_readback.add_argument("--lookup-metadata-id", required=True)
    choices = commands.add_parser("check-choices")
    choices.add_argument("table", choices=TABLES)
    choices.add_argument("response")
    roles = commands.add_parser("resolve-roles")
    roles.add_argument("metadata")
    roles.add_argument("--business-unit", required=True)
    roles.add_argument("--output", required=True)
    check = commands.add_parser("check-role")
    check.add_argument("plans")
    check.add_argument("--name", required=True)
    check.add_argument("--role-response", required=True)
    check.add_argument("--privileges-response")
    check.add_argument("--readback", action="store_true")
    inspect_ack = commands.add_parser("check-role-inspection-ack")
    inspect_ack.add_argument("receipt")
    inspect_ack.add_argument("--role-id", required=True)
    inspect_ack.add_argument("--business-unit", required=True)
    inspect_ack.add_argument("--package-sha256", required=True)
    inspect_ack.add_argument("--helper-sha256", required=True)
    inspect_ack.add_argument("--reviewed-source-sha256", required=True)
    inspect_ack.add_argument("--output", required=True)
    repair = commands.add_parser("check-role-repair")
    repair.add_argument("reviewed_inspection")
    for flag in ("inspection-sha256", "creation-receipt", "creation-sha256", "role-id",
                 "business-unit", "package-sha256", "helper-sha256", "runner-sha256",
                 "checker-sha256", "identity", "privileges", "summary"):
        repair.add_argument("--" + flag, required=True)
    repair.add_argument("--plans")
    repair.add_argument("--post", action="store_true")
    args = parser.parse_args(argv)
    if args.command == "check-role-repair":
        reviewed = load_reviewed_role_inspection(
            args.reviewed_inspection, args.inspection_sha256, args.creation_receipt, args.creation_sha256,
            args.role_id, args.business_unit, args.package_sha256, args.helper_sha256,
            args.runner_sha256, args.checker_sha256)
        identity, privileges, summary = [load_file(getattr(args, field))
                                         for field in ("identity", "privileges", "summary")]
        if args.post:
            require(args.plans is not None, "Post-repair exact manifest plan required")
            plans = [p for p in load_file(args.plans) if p["role_id"] == args.role_id]
            require(len(plans) == 1, "Exact manifest role plan required")
            result = check_role_repair_readback(plans[0], identity, privileges, summary)
        else:
            compare_role_repair_snapshot(reviewed, identity, privileges, summary)
            result = "full_reviewed_snapshot_matches_fresh_unassigned_reads_not_atomic"
    elif args.command == "check-role-inspection-ack":
        source = Path(args.receipt).read_bytes()
        result = check_role_inspection_acknowledgment(
            strict_json(source.decode("utf-8-sig")), args.role_id, args.business_unit,
            args.package_sha256, args.helper_sha256, hashlib.sha256(source).hexdigest(),
            args.reviewed_source_sha256)
        dump_new(Path(args.output), result)
    elif args.command == "prepare":
        result = prepare(args.output)
    elif args.command == "check-tables":
        result = check_tables(load_file(args.response), readback=args.readback,
                              relationships=args.relationships)
    elif args.command == "check-relationships":
        result = check_relationships(load_file(args.response), readback=args.readback)
    elif args.command == "check-relationship-object":
        result = check_relationship_object(load_file(args.response), args.schema, args.metadata_id)
    elif args.command == "check-relationship-lookup":
        result = check_relationship_lookup(load_file(args.response), args.schema)
    elif args.command == "prepare-lookup-audit-repair":
        result = prepare_lookup_audit_repair(load_file(args.snapshot), load_file(args.current),
                                            load_file(args.relationship), args.lookup_metadata_id)
        dump_new(local_path(args.output), result)
        result = {"status": result["status"], "native_operations": 0}
    elif args.command == "check-lookup-audit-repair":
        result = check_lookup_audit_repair_readback(
            load_file(args.response), load_file(args.snapshot),
            load_file(args.relationship), args.lookup_metadata_id)
    elif args.command == "check-choices":
        result = check_choices(load_file(args.response), args.table)
    elif args.command == "resolve-roles":
        result = resolve_roles(load_file(args.metadata), args.business_unit)
        dump_new(local_path(args.output), result)
        result = {"status": "unassigned_role_definitions_prepared", "count": len(result),
                  "native_context_verified": False}
    else:
        plans = load_file(args.plans)
        require(type(plans) is list, "Expected role plan list")
        matches = [plan for plan in plans if plan.get("name") == args.name]
        require(len(matches) == 1, "Expected exactly one named role plan")
        result = check_role(
            matches[0], load_file(args.role_response),
            load_file(args.privileges_response) if args.privileges_response else None,
            readback=args.readback,
        )
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
