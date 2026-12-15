"""Exact December 8 schema-only staging plan. No network or business records."""

import argparse
import hashlib
import json
from pathlib import Path
import uuid

import kit_paths  # noqa: F401  (adds ../../discovery to sys.path)
from prepare_discovery import column, label
from prepare_native_authority_backend import NAMESPACE


REVISION = "cap_standingpolicyrevision"
RECEIPT = "cap_policyevaluationreceipt"
HEAD = "cap_authorityhead"


def field(name, size, kind="String", *, minimum=0, primary=False):
    if kind == "Integer":
        result = {
            "@odata.type": NAMESPACE + "IntegerAttributeMetadata",
            "SchemaName": name, "AttributeType": kind,
            "AttributeTypeName": {"Value": "IntegerType"},
            "DisplayName": label(name[4:]), "RequiredLevel": {"Value": "None"},
            "MinValue": minimum, "MaxValue": 2147483647, "Format": "None",
        }
    else:
        result = column(name, name[4:], length=size, kind=kind, primary=primary)
    result["IsAuditEnabled"] = {"Value": True}
    return result


def grouped(names, size, kind="String"):
    return [field("cap_" + name, size, kind) for name in names.split()]


def definitions():
    common = "requestid tenantid environmentid sourcebotid headid"
    revision = (
        [field("cap_name", 160, primary=True)]
        + grouped(common + " previousrevisionid owneruserid ownerobjectid recorderuserid approvalid", 36)
        + [field("cap_sequence", 0, "Integer", minimum=1)]
        + grouped("policyrevision", 80) + grouped("disposition", 16)
        + grouped("recordedatutc effectiveatutc expiresatutc approvedatutc "
                  "approvalcompletedatutc packetissuedatutc reviewdeadlineutc", 28)
        + grouped("rulejson", 4000, "Memo")
        + grouped("rulehash packetdigest sourcemanifesthash componentmanifesthash profilehash", 64)
    )
    receipt = (
        [field("cap_name", 160, primary=True)]
        + grouped(common + " policyrevisionid evaluatoruserid evaluatorobjectid evaluatorappid", 36)
        + grouped("policyrevision", 80) + grouped("policyrowversion headrowversion", 20)
        + grouped("evaluatedatutc expiresatutc", 28)
        + grouped("evidencejson", 32000, "Memo") + grouped("evidencehash", 64)
    )
    result = {}
    for logical, schema, title, attributes in (
        (REVISION, "cap_StandingPolicyRevision", "Standing Policy Revision", revision),
        (RECEIPT, "cap_PolicyEvaluationReceipt", "Policy Evaluation Receipt", receipt),
    ):
        result[logical] = {
            "@odata.type": NAMESPACE + "EntityMetadata",
            "SchemaName": schema, "EntitySetName": logical + "s",
            "DisplayName": label(title), "DisplayCollectionName": label(title + "s"),
            "Description": label("Schema staging only. No runtime authority or append-only enforcement is activated."),
            "OwnershipType": "UserOwned", "HasActivities": False, "HasNotes": False,
            "IsActivity": False, "IsOptimisticConcurrencyEnabled": True,
            "IsAuditEnabled": {"Value": True}, "Attributes": attributes,
        }
    return result


def keys():
    specs = {
        REVISION: [
            ("cap_PolicyRevisionRequestKey", ["cap_requestid"]),
            ("cap_PolicyRevisionSourceSequenceKey", ["cap_sourcebotid", "cap_sequence"]),
            ("cap_PolicyRevisionSourceRevisionKey", ["cap_sourcebotid", "cap_policyrevision"]),
            ("cap_PolicyRevisionApprovalKey", ["cap_approvalid"]),
        ],
        RECEIPT: [("cap_PolicyReceiptRequestKey", ["cap_requestid"])],
    }
    return {
        table: [{"@odata.type": NAMESPACE + "EntityKeyMetadata", "SchemaName": name,
                 "DisplayName": label(name[4:]), "KeyAttributes": attributes}
                for name, attributes in values]
        for table, values in specs.items()
    }


def head_fields():
    return [field("cap_currentpolicyid", 36), field("cap_currentpolicysequence", 0, "Integer")]


def digest(value):
    raw = json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def project_field(actual, expected):
    name = expected["SchemaName"].lower()
    require(actual.get("LogicalName") == name, f"Column name differs: {name}")
    required = ["SchemaName", "AttributeType", "IsAuditEnabled"]
    required += ["MinValue", "MaxValue", "Format"] if expected["AttributeType"] == "Integer" else ["MaxLength"]
    if expected["AttributeType"] == "String":
        required.append("FormatName")
    elif expected["AttributeType"] == "Memo":
        required.append("Format")
    for prop in required:
        value = actual.get(prop)
        wanted = expected[prop]
        if isinstance(wanted, dict):
            value = value.get("Value") if isinstance(value, dict) else None
            wanted = wanted["Value"]
        require(type(value) is type(wanted) and value == wanted, f"{name}.{prop} differs")
    require(actual.get("IsPrimaryName", False) is expected.get("IsPrimaryName", False),
            f"{name}.IsPrimaryName differs")
    require(not actual.get("IsManaged", False) and not actual.get("IsSecured", False),
            f"{name} must be unmanaged and not field-secured")
    uuid.UUID(actual["MetadataId"])
    return {key: actual.get(key) for key in ["MetadataId", "LogicalName"] + required}


def plan(snapshot):
    rows = snapshot["tables"]
    require(isinstance(rows, list), "Complete table array required")
    require(len({row["LogicalName"] for row in rows}) == len(rows), "Duplicate table metadata")
    tables = {row["LogicalName"]: row for row in rows}
    require(set(tables) <= {REVISION, RECEIPT, HEAD} and HEAD in tables, "Exact table scope/head required")
    expected_tables, expected_keys = definitions(), keys()
    requests, state, pending = [], {}, []
    head = tables[HEAD]
    require(head.get("IsOptimisticConcurrencyEnabled") is True
            and head.get("IsAuditEnabled", {}).get("Value") is True
            and head.get("IsManaged") is False, "Existing head audit/concurrency/unmanaged gate failed")
    for table in (REVISION, RECEIPT, HEAD):
        actual = tables.get(table)
        state[table] = None
        if actual:
            uuid.UUID(actual["MetadataId"])
            require(actual["MetadataId"] in snapshot["solution_table_ids"], f"{table} is outside the solution")
            require(not any("nextlink" in key.lower() for key in actual), "Incomplete expanded metadata")
            state[table] = {"id": actual["MetadataId"], "fields": [], "keys": []}
        if table != HEAD:
            if actual is None:
                requests.append({"table": table, "kind": "table", "path": "EntityDefinitions",
                                 "body": expected_tables[table]})
            else:
                require(snapshot["row_presence"].get(table) is False, f"{table} contains business rows")
                for prop in ("SchemaName", "EntitySetName", "OwnershipType", "HasActivities", "HasNotes",
                             "IsActivity", "IsOptimisticConcurrencyEnabled"):
                    require(actual.get(prop) == expected_tables[table][prop], f"{table}.{prop} differs")
                require(actual.get("IsManaged") is False and actual.get("IsCustomEntity") is True
                        and actual.get("IsAuditEnabled", {}).get("Value") is True,
                        f"{table} custom/unmanaged/audit gate failed")
                require(actual.get("PrimaryIdAttribute") == table + "id"
                        and actual.get("PrimaryNameAttribute") == "cap_name", f"{table} primary binding differs")
        wanted_fields = head_fields() if table == HEAD else expected_tables[table]["Attributes"]
        if actual:
            attributes = actual["Attributes"]
            require(isinstance(attributes, list)
                    and len({a["LogicalName"] for a in attributes}) == len(attributes), "Incomplete/duplicate columns")
            by_name = {a["LogicalName"]: a for a in attributes}
            if table != HEAD:
                allowed = {a["SchemaName"].lower() for a in wanted_fields} | {table + "id"}
                require(not any(a.get("IsCustomAttribute") is True and a["LogicalName"] not in allowed
                                for a in attributes), f"Unexpected custom column on {table}")
            for expected in wanted_fields:
                name = expected["SchemaName"].lower()
                if name in by_name:
                    state[table]["fields"].append(project_field(by_name[name], expected))
                else:
                    require(table == HEAD, f"Existing staged table has missing column {name}; no implicit repair")
                    requests.append({"table": HEAD, "kind": "attribute",
                                     "path": f"EntityDefinitions(LogicalName='{HEAD}')/Attributes",
                                     "body": expected})
        if table == HEAD:
            continue
        actual_keys = actual["Keys"] if actual else []
        require(isinstance(actual_keys, list), "Complete key array required")
        require(len({k["SchemaName"] for k in actual_keys}) == len(actual_keys), "Duplicate key metadata")
        by_key = {k["SchemaName"]: k for k in actual_keys}
        require(set(by_key) <= {k["SchemaName"] for k in expected_keys[table]}, "Unexpected alternate key")
        for expected in expected_keys[table]:
            key = by_key.get(expected["SchemaName"])
            if key is None:
                requests.append({"table": table, "kind": "key",
                                 "path": f"EntityDefinitions(LogicalName='{table}')/Keys", "body": expected})
            else:
                actual_columns = key.get("KeyAttributes")
                require(isinstance(actual_columns, list)
                        and len(actual_columns) == len(expected["KeyAttributes"])
                        and set(actual_columns) == set(expected["KeyAttributes"])
                        and key.get("IsManaged") is False, "Alternate key definition differs")
                uuid.UUID(key["MetadataId"])
                status = key.get("EntityKeyIndexStatus")
                require(status in ("Pending", "InProgress", "Active"), "Failed/unresolved native key index")
                if status != "Active":
                    pending.append(expected["SchemaName"])
                state[table]["keys"].append({k: key.get(k) for k in
                                            ("MetadataId", "SchemaName", "KeyAttributes", "EntityKeyIndexStatus")})
    requests.sort(key=lambda request: {"table": 0, "attribute": 1, "key": 2}[request["kind"]])
    manifest = {"tables": expected_tables, "head_fields": head_fields(), "keys": expected_keys}
    return {"manifest_sha256": digest(manifest), "state_sha256": digest(state), "requests": requests,
            "pending_keys": pending, "schema_complete": not requests and not pending,
            "runtime_authority_activated": False}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--snapshot", type=Path, required=True)
    args = parser.parse_args()
    print(json.dumps(plan(json.loads(args.snapshot.read_text(encoding="utf-8-sig"))), separators=(",", ":")))
