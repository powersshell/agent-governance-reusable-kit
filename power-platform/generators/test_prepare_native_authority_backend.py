"""Synthetic metadata tests only; none establishes a live tenant or authority."""

import copy
from datetime import datetime, timezone, timedelta
import hashlib
import json
from pathlib import Path
import shutil
import unittest
import uuid

import prepare_native_authority_backend as backend


BU = "11111111-2222-4333-8444-555555555555"


def identifier(text):
    return str(uuid.uuid5(uuid.UUID(BU), text))


def table_response(*, relationships=True):
    rows = []
    for name, definition in backend.table_definitions().items():
        row = copy.deepcopy(definition)
        row.update(MetadataId=identifier(name), LogicalName=name,
                   PrimaryIdAttribute=name + "id", PrimaryNameAttribute="cap_name")
        for attr in row["Attributes"]:
            attr["LogicalName"] = attr["SchemaName"].lower()
        row["Attributes"] += [
            {"LogicalName": key, "AttributeType": kind}
            for key, kind in {**backend.SYSTEM_COLUMNS, name + "id": "Uniqueidentifier"}.items()
        ]
        if relationships:
            for relation in backend.relationship_definitions():
                if relation["ReferencingEntity"] == name:
                    attr = copy.deepcopy(relation["Lookup"])
                    attr["LogicalName"] = attr["SchemaName"].lower()
                    row["Attributes"].append(attr)
        row["Privileges"] = [
            {"PrivilegeType": kind, "PrivilegeId": identifier(name + kind),
             **{"CanBe" + depth: True for depth in backend.DEPTHS}}
            for kind in backend.ALLOWED_PRIVILEGES
        ]
        rows.append(row)
    return {"value": rows}


def relation_response():
    rows = copy.deepcopy(backend.relationship_definitions())
    for row in rows:
        row["MetadataId"] = identifier(row["SchemaName"])
        row["ReferencingAttribute"] = row.pop("Lookup")["SchemaName"].lower()
    return {"value": rows}


def choice_response(table):
    return {"value": [copy.deepcopy(attr) for attr in backend.table_definitions()[table]["Attributes"]
                      if attr["AttributeType"] == "Picklist"]}


def add_observed_choice_label(metadata, table=backend.SPONSOR):
    """Minimal relevant projection of native sponsor metadata observed 2026-11-10."""
    row = next(row for row in metadata["value"] if row["LogicalName"] == table)
    parent = next(attr for attr in row["Attributes"] if attr["AttributeType"] == "Picklist")
    parent.update(MetadataId=identifier(table + "-choice"), AttributeOf=None, IsLogical=False,
                  IsCustomAttribute=True, IsValidForCreate=True, IsValidForRead=True,
                  IsValidForUpdate=True)
    logical = parent["LogicalName"]
    derived = {
        "MetadataId": identifier(table + "-choice-label"),
        "LogicalName": logical + "name", "SchemaName": logical + "Name",
        "EntityLogicalName": table, "AttributeOf": logical,
        "AttributeType": "Virtual", "AttributeTypeName": {"Value": "VirtualType"},
        "IsCustomAttribute": True, "IsLogical": True, "IsPrimaryId": False,
        "IsPrimaryName": False, "IsValidForCreate": False, "IsValidForRead": True,
        "IsValidForUpdate": False, "IsValidODataAttribute": False, "SourceType": None,
        "IsAuditEnabled": {"Value": False},
    }
    row["Attributes"].append(derived)
    return parent, derived


def add_observed_lookup_label(metadata, index=0):
    """Observed sponsor projection; board variants are conditional fixtures, not native proof."""
    relation = backend.relationship_definitions()[index]
    table = relation["ReferencingEntity"]
    row = next(row for row in metadata["value"] if row["LogicalName"] == table)
    logical = relation["Lookup"]["SchemaName"].lower()
    parent = next(attr for attr in row["Attributes"] if attr["LogicalName"] == logical)
    parent.update(
        MetadataId=(backend.AUDIT_REPAIR_LOOKUP_ID if index == 0
                    else identifier(table + "-" + logical)),
        EntityLogicalName=table, Targets=[relation["ReferencedEntity"]],
        AttributeOf=None, IsLogical=False, IsCustomAttribute=True,
        IsValidForCreate=True, IsValidForUpdate=True, IsValidForRead=True,
    )
    derived = {
        "@odata.type": "#Microsoft.Dynamics.CRM.StringAttributeMetadata",
        "MetadataId": ("f1f1f1f1-0000-4000-8000-000000000014" if index == 0
                       else identifier(table + "-" + logical + "-label")),
        "LogicalName": logical + "name", "SchemaName": relation["Lookup"]["SchemaName"] + "Name",
        "EntityLogicalName": table, "AttributeOf": logical,
        "AttributeType": "String", "AttributeTypeName": {"Value": "StringType"},
        "IsLogical": True, "IsCustomAttribute": True, "IsPrimaryId": False,
        "IsPrimaryName": False, "IsValidForCreate": False, "IsValidForUpdate": False,
        "IsValidForRead": True, "IsValidODataAttribute": False,
        "SourceType": 0, "Format": "Text", "FormatName": {"Value": "Text"},
        "RequiredLevel": {"Value": "None"}, "IsAuditEnabled": {"Value": True},
        "MaxLength": 850,
    }
    row["Attributes"].append(derived)
    return parent, derived


def audit_repair_snapshot(index=0):
    relation = backend.relationship_definitions()[index]
    snapshot = copy.deepcopy(relation["Lookup"])
    snapshot.update(
        MetadataId=(backend.AUDIT_REPAIR_LOOKUP_ID if index == 0
                    else identifier("synthetic-future-lookup-" + str(index))),
        LogicalName=relation["Lookup"]["SchemaName"].lower(),
        EntityLogicalName=relation["ReferencingEntity"],
        Targets=[relation["ReferencedEntity"]], AttributeOf=None, IsLogical=False,
        IsValidForCreate=True, IsValidForUpdate=True, IsValidForRead=True,
        IsCustomAttribute=True, IsManaged=False, IsCustomizable={"Value": True},
        CreatedOn="2026-11-10T19:03:53Z", ModifiedOn="2026-11-10T19:03:53Z",
        HasChanged=None,
    )
    snapshot["IsAuditEnabled"] = {
        "Value": False, "CanBeChanged": True,
        "ManagedPropertyLogicalName": "canmodifyauditsettings",
    }
    return snapshot


def observed_role_defaults(business_unit):
    """Nine Global defaults captured in native role readback 032 on 2026-11-10."""
    privileges = (
        ("94c3ac2c-eb23-41cb-a903-4e2e49e910b4", "prvReadSdkMessage"),
        ("db10a828-ec49-4035-8b7e-c58efaf169ec", "prvReadSdkMessageProcessingStep"),
        ("122e085f-8c52-47e8-8415-875dee1c961e", "prvReadSdkMessageProcessingStepImage"),
        ("9365005c-4703-473b-8d3c-d073cfd8670c", "prvReadPluginType"),
        ("f5b50296-a212-488a-be92-cbcca8971717", "prvReadPluginAssembly"),
        ("d71fc8d0-99bc-430e-abd7-d95c64f11e9c", "prvReadSharePointDocument"),
        ("fecbd29c-df64-4ede-a611-47226b402c22", "prvReadSharePointData"),
        ("cfdd12cf-090b-4599-8302-771962d2350a", "prvWriteSharePointData"),
        ("5eb85025-363b-46ea-a77e-ce24159cd231", "prvCreateSharePointData"),
    )
    return {"RolePrivileges": [
        {"Depth": "Global", "PrivilegeId": privilege_id, "PrivilegeName": name,
         "BusinessUnitId": business_unit, "RecordFilterId": "00000000-0000-0000-0000-000000000000",
         "RecordFilterUniqueName": ""}
        for privilege_id, name in privileges
    ]}


def observed_partial_role_repair(business_unit="e0e0e0e0-0000-4000-8000-000000000007"):
    """Exact six-entry native post-204 projection from run 20261110T205222... capture 026."""
    retained = observed_role_defaults(business_unit)["RolePrivileges"][5:]
    intended = [
        ("f1f1f1f1-0000-4000-8000-000000000020", "prvCreatecap_BusinessScopeVersion"),
        ("f1f1f1f1-0000-4000-8000-000000000021", "prvReadcap_BusinessScopeVersion"),
    ]
    return {"RolePrivileges": retained + [
        {"PrivilegeId": privilege_id, "BusinessUnitId": business_unit, "PrivilegeName": name,
         "Depth": "Basic", "RecordFilterId": "00000000-0000-0000-0000-000000000000",
         "RecordFilterUniqueName": ""}
        for privilege_id, name in intended
    ]}


def role_inspection_receipt():
    """Local projection of the acknowledged single-POST native role run; no native proof."""
    return {
        "phase": "CreateRoles", "tenant_id": backend.TENANT, "environment_id": backend.ENVIRONMENT,
        "subscription_id": "e0e0e0e0-0000-4000-8000-000000000002",
        "expected_actor_id": "e0e0e0e0-0000-4000-8000-000000000005",
        "expected_dataverse_user_id": "e0e0e0e0-0000-4000-8000-000000000006",
        "expected_organization_id": "e0e0e0e0-0000-4000-8000-000000000004",
        "actual_business_unit_id": "e0e0e0e0-0000-4000-8000-000000000007",
        "package_sha256": "a" * 64, "token_helper_sha256": "b" * 64,
        "cloud_write_attempts": 1, "role_assignments": 0, "business_record_writes": 0,
        "publication_requests": 0, "model_calls": 0,
        "native_authorization_complete": False, "authoritatively_validated_decisions": False,
        "created_ids": [{
            "intent": "Capstone Authority Scope Submitter", "path": "roles",
            "role_id": "e412ec1c-1252-5cad-ae57-20a63071f76f", "schema_name": None,
            "entity_id": "https://example-org.crm.dynamics.com/api/data/v9.2/"
                         "roles(e412ec1c-1252-5cad-ae57-20a63071f76f)",
        }],
    }


def write_role_repair_fixture(root, runner_hash="e" * 64, checker_hash="f" * 64, now=None):
    root = Path(root)
    root.mkdir(parents=True, exist_ok=True)
    creation_path = root / "creation.json"
    creation = role_inspection_receipt()
    backend.dump_new(creation_path, creation)
    digest = lambda path: hashlib.sha256(path.read_bytes()).hexdigest()
    source_hash = digest(creation_path)
    folder = root / "inspection"
    folder.mkdir()
    role_id = creation["created_ids"][0]["role_id"]
    business_unit = creation["actual_business_unit_id"]
    now = now or datetime.now(timezone.utc)
    identity = {
        "roleid": role_id, "name": creation["created_ids"][0]["intent"], "business_unit_id": business_unit,
        "isautoassigned": 0, "role_template_id": None, "flags_resolved": True,
    }
    identity_path = folder / "001-inspected-role-identity-flags.json"
    privileges_path = folder / "002-inspected-actual-role-privileges.json"
    backend.dump_new(identity_path, identity)
    backend.dump_new(privileges_path, observed_role_defaults(business_unit))
    proofs = []
    for index, navigation in enumerate(("systemuserroles_association", "teamroles_association",
                                        "applicationuserrole", "application_role"), 3):
        proof = {
            "query_succeeded": True, "presence": False, "returned_count": 0, "total_count": 0,
            "has_next_link": False, "sample_sha256": hashlib.sha256(b"[]").hexdigest(),
            "personal_rows_retained": False, "navigation": navigation,
            "query": f"roles({role_id})/{navigation}?$top=1", "observed_at": now.isoformat(),
        }
        proof_path = folder / f"{index:03d}-role-association-presence-{navigation}.json"
        backend.dump_new(proof_path, proof)
        proofs.append({**proof, "capture_sha256": digest(proof_path)})
    summary = {
        "role_id": role_id, "source_receipt_sha256": source_hash,
        "identity_capture_sha256": digest(identity_path), "privilege_capture_sha256": digest(privileges_path),
        "association_proofs": proofs, "assignment_queries_resolved": True,
        "source_receipt_unchanged": True, "zero_assignments_observed": True,
        "personal_rows_retained": False, "definition_validated": False, "repair_authorized": False,
    }
    summary_path = folder / "007-role-defaults-readonly-inspection-summary.json"
    backend.dump_new(summary_path, summary)
    receipt = {**creation, "phase": "InspectRoleDefaults", "status": "phase_completed_authoring_only",
               "cloud_write_attempts": 0, "created_ids": [], "inspected_role_id": role_id,
               "started_at": (now - timedelta(seconds=30)).isoformat(), "finished_at": now.isoformat(),
               "reconciliation_source_receipt": str(creation_path.resolve()),
               "reconciliation_source_sha256": source_hash,
               "runner_sha256": runner_hash, "checker_sha256": checker_hash,
               "role_defaults_inspection": summary, "role_inspection_summary_sha256": digest(summary_path)}
    receipt_path = folder / "receipt.json"
    backend.dump_new(receipt_path, receipt)
    return {
        "receipt": str(receipt_path), "receipt_sha256": digest(receipt_path),
        "creation": str(creation_path), "creation_sha256": source_hash,
        "role_id": role_id, "business_unit": business_unit,
        "identity": identity, "privileges": observed_role_defaults(business_unit), "summary": summary,
    }


class AuthoringTests(unittest.TestCase):
    def test_fixed_scope_and_no_business_seeding_or_execution(self):
        package = backend.authoring_package()
        self.assertEqual(package["tenant_id"], "e0e0e0e0-0000-4000-8000-000000000001")
        self.assertEqual(package["environment_id"], "e0e0e0e0-0000-4000-8000-000000000003")
        self.assertEqual(package["solution"], "CapstoneDiscoveryReviewProof")
        self.assertEqual(package["business_rows"], [])
        self.assertFalse(package["native_identity_verified"])
        self.assertFalse(package["native_authorization_complete"])
        self.assertFalse(package["authoritatively_validated_decisions"])
        for request in package["ordered_table_requests"] + package["ordered_relationship_requests"]:
            self.assertEqual(request["method"], "POST")
            self.assertIn(request["relative_url"], {"EntityDefinitions", "RelationshipDefinitions"})
            self.assertEqual(request["headers"]["MSCRM.SolutionUniqueName"], backend.SOLUTION)

    def test_native_user_ownership_no_fake_actor_or_timestamp(self):
        for table in backend.table_definitions().values():
            self.assertEqual(table["OwnershipType"], "UserOwned")
            self.assertTrue(table["IsOptimisticConcurrencyEnabled"])
            self.assertTrue(table["IsAuditEnabled"]["Value"])
            names = [attr["SchemaName"] for attr in table["Attributes"]]
            self.assertNotIn("cap_AcceptedBy", names)
            self.assertNotIn("cap_DecidedAt", names)
            self.assertEqual(sum(a.get("IsPrimaryName", False) for a in table["Attributes"]), 1)
            self.assertTrue(all(a["RequiredLevel"]["Value"] == "ApplicationRequired"
                                for a in table["Attributes"]))
        self.assertTrue(any("not server-side" in gap for gap in backend.GAPS))
        self.assertTrue(any("No transaction" in gap for gap in backend.GAPS))

    def test_three_native_relationships_restrict_delete_and_no_cascade(self):
        relations = backend.relationship_definitions()
        self.assertEqual(len(relations), 3)
        for relation in relations:
            self.assertEqual(relation["CascadeConfiguration"]["Delete"], "Restrict")
            self.assertTrue(all(v == "NoCascade" for k, v in
                                relation["CascadeConfiguration"].items() if k != "Delete"))
            self.assertEqual(relation["Lookup"]["AttributeType"], "Lookup")

    def test_empty_preflight_only_allows_create_not_readback(self):
        result = backend.check_tables({"value": []})
        self.assertEqual(set(result), set(backend.TABLES))
        with self.assertRaises(ValueError):
            backend.check_tables({"value": []}, readback=True)
        with self.assertRaises(ValueError):
            backend.check_tables({"error": {"code": "403"}})
        with self.assertRaises(ValueError):
            backend.check_tables({"value": [], "@odata.nextLink": "anything"})

    def test_exact_metadata_reused_and_native_columns_required(self):
        metadata = table_response()
        self.assertEqual(set(backend.check_tables(metadata, readback=True, relationships=True)),
                         set(backend.TABLES))
        metadata["value"][0]["Attributes"] = [
            a for a in metadata["value"][0]["Attributes"] if a["LogicalName"] != "createdby"]
        with self.assertRaisesRegex(ValueError, "createdby"):
            backend.check_tables(metadata)

    def test_metadata_drift_never_upserts(self):
        mutations = [
            lambda m: m["value"][0].update(OwnershipType="OrganizationOwned"),
            lambda m: m["value"][0].update(IsOptimisticConcurrencyEnabled=False),
            lambda m: m["value"][0]["Attributes"][0].update(MaxLength=999),
            lambda m: m["value"][0]["Attributes"].append(
                {"LogicalName": "cap_unexpected", "AttributeType": "String"}),
            lambda m: m["value"].append(copy.deepcopy(m["value"][0])),
            lambda m: m["value"][0]["Attributes"][0].update(RequiredLevel={"Value": "None"}),
        ]
        for mutate in mutations:
            with self.subTest(mutation=mutate):
                metadata = table_response()
                mutate(metadata)
                with self.assertRaises(ValueError):
                    backend.check_tables(metadata)

    def test_exact_observed_native_primary_title_normalization_is_not_authority(self):
        metadata = table_response()
        title = metadata["value"][0]["Attributes"][0]
        title["RequiredLevel"] = {"Value": "None", "CanBeChanged": True}
        title["MaxLength"] = 850
        title["@odata.type"] = "#" + title["@odata.type"]
        result = backend.check_tables(metadata, readback=True, relationships=True)
        self.assertIn("observed_primary_title_None_850", result[backend.SCOPE])
        for length in (160, 849, 851):
            changed = copy.deepcopy(metadata)
            changed["value"][0]["Attributes"][0]["MaxLength"] = length
            with self.subTest(length=length), self.assertRaises(ValueError):
                backend.check_tables(changed)
        changed = copy.deepcopy(metadata)
        changed["value"][0]["Attributes"][1]["RequiredLevel"] = {"Value": "None"}
        changed["value"][0]["Attributes"][1]["MaxLength"] = 850
        with self.assertRaises(ValueError):
            backend.check_tables(changed)
        changed = copy.deepcopy(metadata)
        changed["value"][0]["Attributes"][0]["IsPrimaryName"] = False
        with self.assertRaises(ValueError):
            backend.check_tables(changed)

    def test_lookup_and_relation_drift_rejected(self):
        backend.check_relationships(relation_response(), readback=True)
        self.assertEqual(len(backend.check_relationships({"value": []})), 3)
        with self.assertRaises(ValueError):
            backend.check_relationships({"value": []}, readback=True)
        for field, value in (("ReferencingAttribute", "cap_wrong"),
                             ("ReferencingEntity", backend.SCOPE)):
            response = relation_response()
            response["value"][0][field] = value
            with self.assertRaises(ValueError):
                backend.check_relationships(response)
        response = relation_response()
        response["value"][0]["CascadeConfiguration"]["Delete"] = "Cascade"
        with self.assertRaises(ValueError):
            backend.check_relationships(response)

    def test_exact_acknowledged_object_not_empty_filtered_list_proves_relationship(self):
        response = relation_response()["value"][0]
        schema, metadata_id = response["SchemaName"], response["MetadataId"]
        backend.check_relationship_object(response, schema, metadata_id)
        for mutation in (
            {"MetadataId": identifier("different")},
            {"SchemaName": backend.relationship_definitions()[1]["SchemaName"]},
            {"ReferencingAttribute": "cap_other"},
            {"ReferencedEntity": backend.BOARD},
            {"ReferencingEntityNavigationPropertyName": "cap_other"},
            {"CascadeConfiguration": {"Delete": "Cascade"}},
        ):
            changed = copy.deepcopy(response)
            changed.update(mutation)
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                backend.check_relationship_object(changed, schema, metadata_id)
        with self.assertRaises(ValueError):
            backend.check_relationship_object({"value": []}, schema, metadata_id)
        self.assertIn("create_only", backend.check_relationships({"value": []})[schema])
        duplicate_ids = relation_response()
        duplicate_ids["value"][1]["MetadataId"] = duplicate_ids["value"][0]["MetadataId"]
        with self.assertRaises(ValueError):
            backend.check_relationships(duplicate_ids)

    def test_native_relationship_collection_can_omit_odata_type_only_with_exact_discriminator(self):
        response = relation_response()
        for row in response["value"]:
            del row["@odata.type"]
            row["RelationshipType"] = "OneToManyRelationship"
        backend.check_relationships(response, readback=True)
        for mutation in (
            {"RelationshipType": "ManyToManyRelationship"},
            {"RelationshipType": None},
            {"@odata.type": "#Microsoft.Dynamics.CRM.ManyToManyRelationshipMetadata"},
            {"ReferencedEntity": backend.BOARD},
            {"ReferencingAttribute": "cap_fake"},
            {"CascadeConfiguration": {"Delete": "Cascade"}},
        ):
            changed = copy.deepcopy(response)
            changed["value"][0].update(mutation)
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                backend.check_relationships(changed)
        changed = copy.deepcopy(response)
        del changed["value"][0]["RelationshipType"]
        with self.assertRaises(ValueError):
            backend.check_relationships(changed)
        changed = relation_response()
        changed["value"][0]["RelationshipType"] = "ManyToManyRelationship"
        with self.assertRaises(ValueError):
            backend.check_relationships(changed)

    def test_exact_relationship_lookup_binding_and_business_requirements_remain_strict(self):
        relation = backend.relationship_definitions()[0]
        schema = relation["SchemaName"]
        response = copy.deepcopy(relation["Lookup"])
        response.update(
            MetadataId=identifier("ack-lookup"), LogicalName="cap_scopeversionid",
            EntityLogicalName=backend.SPONSOR, Targets=[backend.SCOPE],
            AttributeOf=None, IsLogical=False, IsValidForCreate=True,
            IsValidForUpdate=True, IsValidForRead=True,
        )
        backend.check_relationship_lookup(response, schema)
        for mutation in (
            {"Targets": [backend.BOARD]},
            {"Targets": [backend.SCOPE, backend.BOARD]},
            {"EntityLogicalName": backend.BOARD},
            {"AttributeOf": "cap_name"},
            {"IsLogical": True},
            {"IsValidForCreate": False},
            {"SchemaName": "cap_FakeScopeVersionId"},
            {"RequiredLevel": {"Value": "None"}},
            {"IsAuditEnabled": {"Value": False}},
        ):
            changed = copy.deepcopy(response)
            changed.update(mutation)
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                backend.check_relationship_lookup(changed, schema)

    def test_audit_repair_is_explicit_one_field_put_not_a_relaxed_audit_check(self):
        snapshot = audit_repair_snapshot()
        with self.assertRaisesRegex(ValueError, "IsAuditEnabled.Value"):
            backend.check_relationship_lookup(snapshot, backend.AUDIT_REPAIR_SCHEMA)
        proposal = backend.prepare_lookup_audit_repair(snapshot, copy.deepcopy(snapshot))
        request = proposal["request"]
        self.assertEqual(request["method"], "PUT")
        self.assertEqual(request["relative_url"], backend.AUDIT_REPAIR_PATH)
        self.assertEqual(request["headers"]["MSCRM.MergeLabels"], "true")
        expected = copy.deepcopy(snapshot)
        expected["IsAuditEnabled"]["Value"] = True
        self.assertEqual(request["body"], expected)
        self.assertFalse(snapshot["IsAuditEnabled"]["Value"])
        self.assertFalse(proposal["publication_authorized"])
        self.assertFalse(proposal["audit_runtime_effective_verified"])
        self.assertIn("publication", proposal["activation_gate"])
        self.assertIn("unproved", backend.check_lookup_audit_repair_readback(expected, snapshot))
        expected["IsAuditEnabled"]["Value"] = False
        with self.assertRaises(ValueError):
            backend.check_lookup_audit_repair_readback(expected, snapshot)

    def test_audit_repair_rejects_other_ids_unmodifiable_or_already_audited_lookups_and_drift(self):
        for mutation in (
            {"MetadataId": identifier("different-lookup")},
            {"EntityLogicalName": backend.BOARD},
            {"Targets": [backend.BOARD]},
            {"IsLogical": True},
            {"IsManaged": True},
            {"IsCustomAttribute": False},
            {"IsCustomizable": {"Value": False}},
            {"RequiredLevel": {"Value": "None"}},
            {"IsAuditEnabled": {"Value": True, "CanBeChanged": True,
                                "ManagedPropertyLogicalName": "canmodifyauditsettings"}},
            {"IsAuditEnabled": {"Value": False, "CanBeChanged": False,
                                "ManagedPropertyLogicalName": "canmodifyauditsettings"}},
        ):
            snapshot = audit_repair_snapshot()
            snapshot.update(mutation)
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                backend.prepare_lookup_audit_repair(snapshot, snapshot)
        snapshot = audit_repair_snapshot()
        current = copy.deepcopy(snapshot)
        current["DisplayName"] = backend.label("Changed by a concurrent maker")
        with self.assertRaisesRegex(ValueError, "changed since"):
            backend.prepare_lookup_audit_repair(snapshot, current)
        readback = backend.prepare_lookup_audit_repair(snapshot, snapshot)["request"]["body"]
        readback["DisplayName"] = backend.label("Unrequested label overwrite")
        with self.assertRaisesRegex(ValueError, "beyond the audit flag"):
            backend.check_lookup_audit_repair_readback(readback, snapshot)

    def test_other_two_fixed_audit_tuples_require_explicit_guid_and_acknowledged_relationship(self):
        # These are conditional synthetic fixtures, not proof either native lookup exists or has a gap.
        for index in (1, 2):
            snapshot = audit_repair_snapshot(index)
            relationship = relation_response()["value"][index]
            selected = snapshot["MetadataId"]
            with self.subTest(index=index):
                proposal = backend.prepare_lookup_audit_repair(
                    snapshot, snapshot, relationship, selected)
                self.assertIn(f"Attributes({selected})", proposal["request"]["relative_url"])
                self.assertEqual(proposal["relationship_metadata_id"], relationship["MetadataId"])
                self.assertEqual(proposal["relationship_schema"], relationship["SchemaName"])
                self.assertEqual(proposal["table_metadata_id"], backend.AUTHORITY_TABLE_METADATA_IDS[backend.BOARD])
                self.assertFalse(proposal["publication_authorized"])
                backend.check_lookup_audit_repair_readback(
                    proposal["request"]["body"], snapshot, relationship, selected)
                for args in ((None, selected), (relationship, None),
                             (relationship, identifier("wrong-guid"))):
                    with self.assertRaises(ValueError):
                        backend.prepare_lookup_audit_repair(snapshot, snapshot, *args)
                wrong = relation_response()["value"][0]
                with self.assertRaises(ValueError):
                    backend.prepare_lookup_audit_repair(snapshot, snapshot, wrong, selected)
        snapshot = audit_repair_snapshot()
        snapshot["MetadataId"] = identifier("replacement-original-lookup")
        with self.assertRaises(ValueError):
            backend.prepare_lookup_audit_repair(
                snapshot, snapshot, relation_response()["value"][0], snapshot["MetadataId"])
        snapshot = audit_repair_snapshot(1)
        snapshot["LogicalName"] = "cap_approvalconditions"
        with self.assertRaises(ValueError):
            backend.prepare_lookup_audit_repair(
                snapshot, snapshot, relation_response()["value"][1], snapshot["MetadataId"])

    def test_observed_virtual_choice_label_is_verified_not_blanket_ignored(self):
        metadata = table_response()
        add_observed_choice_label(metadata)
        result = backend.check_tables(metadata, readback=True, relationships=True)
        self.assertIn("verified_readonly_virtual_choice_label", result[backend.SPONSOR])
        add_observed_choice_label(metadata, backend.BOARD)
        backend.check_tables(metadata, readback=True, relationships=True)

    def test_virtual_choice_label_writable_or_unbound_lookalikes_rejected(self):
        mutations = [
            {"AttributeType": "String"},
            {"AttributeTypeName": {"Value": "StringType"}},
            {"@odata.type": "#Microsoft.Dynamics.CRM.StringAttributeMetadata"},
            {"AttributeOf": None},
            {"AttributeOf": "cap_name"},
            {"EntityLogicalName": backend.SCOPE},
            {"LogicalName": "cap_unexpectedname"},
            {"SchemaName": "cap_unexpectedName"},
            {"IsLogical": False},
            {"IsCustomAttribute": False},
            {"IsPrimaryId": True},
            {"IsPrimaryName": True},
            {"IsValidForCreate": True},
            {"IsValidForUpdate": True},
            {"IsValidForRead": False},
            {"IsValidODataAttribute": True},
            {"SourceType": 1},
            {"IsAuditEnabled": {"Value": True}},
            {"MetadataId": "not-a-guid"},
        ]
        for mutation in mutations:
            with self.subTest(mutation=mutation):
                metadata = table_response()
                _, derived = add_observed_choice_label(metadata)
                derived.update(mutation)
                with self.assertRaises(ValueError):
                    backend.check_tables(metadata)
        for missing in ("AttributeOf", "IsValidForCreate", "IsValidForUpdate", "IsLogical"):
            metadata = table_response()
            _, derived = add_observed_choice_label(metadata)
            del derived[missing]
            with self.subTest(missing=missing), self.assertRaises(ValueError):
                backend.check_tables(metadata)
        for mutation in ({"AttributeType": "String"}, {"IsLogical": True},
                         {"AttributeOf": "cap_name"}, {"IsValidForCreate": False}):
            metadata = table_response()
            parent, _ = add_observed_choice_label(metadata)
            parent.update(mutation)
            with self.subTest(parent_mutation=mutation), self.assertRaises(ValueError):
                backend.check_tables(metadata)
        metadata = table_response()
        parent, derived = add_observed_choice_label(metadata)
        derived["MetadataId"] = parent["MetadataId"]
        with self.assertRaises(ValueError):
            backend.check_tables(metadata)
        metadata = table_response()
        parent, _ = add_observed_choice_label(metadata)
        parent["RequiredLevel"] = {"Value": "None"}
        with self.assertRaises(ValueError):
            backend.check_tables(metadata)

    def test_observed_lookup_label_and_conditional_board_labels_require_exact_declared_parent(self):
        metadata = table_response()
        for index in range(3):
            add_observed_lookup_label(metadata, index)
            for require_relationships in (False, True):
                result = backend.check_tables(
                    metadata, readback=True, relationships=require_relationships)
                table = backend.relationship_definitions()[index]["ReferencingEntity"]
                self.assertIn("verified_readonly_derived_lookup_label", result[table])
        add_observed_choice_label(metadata)
        add_observed_choice_label(metadata, backend.BOARD)
        backend.check_tables(metadata, readback=True, relationships=True)

    def test_derived_lookup_label_writable_unbound_wrong_parent_and_lookalikes_rejected(self):
        mutations = [
            {"@odata.type": "#Microsoft.Dynamics.CRM.LookupAttributeMetadata"},
            {"AttributeType": "Virtual"}, {"AttributeTypeName": {"Value": "VirtualType"}},
            {"AttributeOf": None}, {"AttributeOf": "cap_name"},
            {"AttributeOf": "cap_sponsorattestationid"}, {"EntityLogicalName": backend.SCOPE},
            {"LogicalName": "cap_unexpectedname"}, {"SchemaName": "cap_unexpectedName"},
            {"IsLogical": False}, {"IsCustomAttribute": False},
            {"IsPrimaryId": True}, {"IsPrimaryName": True},
            {"IsValidForCreate": True}, {"IsValidForUpdate": True}, {"IsValidForRead": False},
            {"IsValidODataAttribute": True}, {"SourceType": None},
            {"Format": "Email"}, {"FormatName": {"Value": "Email"}},
            {"RequiredLevel": {"Value": "ApplicationRequired"}},
            {"IsAuditEnabled": {"Value": False}}, {"MetadataId": "not-a-guid"},
        ]
        for index in range(3):
            for mutation in mutations:
                metadata = table_response()
                _, derived = add_observed_lookup_label(metadata, index)
                derived.update(mutation)
                # The sponsor-attestation parent is valid only for the board's sponsor lookup.
                if mutation == {"AttributeOf": "cap_sponsorattestationid"} and index == 2:
                    derived["AttributeOf"] = "cap_scopeversionid"
                with self.subTest(index=index, mutation=mutation), self.assertRaises(ValueError):
                    backend.check_tables(metadata)
            for missing in ("@odata.type", "AttributeOf", "IsLogical",
                            "IsValidForCreate", "IsValidForUpdate", "MetadataId"):
                metadata = table_response()
                _, derived = add_observed_lookup_label(metadata, index)
                del derived[missing]
                with self.subTest(index=index, missing=missing), self.assertRaises(ValueError):
                    backend.check_tables(metadata)
            metadata = table_response()
            parent, derived = add_observed_lookup_label(metadata, index)
            derived["MetadataId"] = parent["MetadataId"]
            with self.subTest(index=index, collision=True), self.assertRaises(ValueError):
                backend.check_tables(metadata)
            metadata = table_response()
            _, derived = add_observed_lookup_label(metadata, index)
            row = next(row for row in metadata["value"]
                       if row["LogicalName"] == derived["EntityLogicalName"])
            row["Attributes"] = [attr for attr in row["Attributes"]
                                 if attr["LogicalName"] != derived["AttributeOf"]]
            with self.subTest(index=index, missing_parent=True), self.assertRaises(ValueError):
                backend.check_tables(metadata)

    def test_derived_lookup_label_does_not_weaken_parent_business_target_or_audit_guards(self):
        for index in range(3):
            for mutation in (
                {"AttributeType": "String"}, {"AttributeTypeName": {"Value": "StringType"}},
                {"Targets": [backend.BOARD]}, {"Targets": []},
                {"AttributeOf": "cap_name"}, {"IsLogical": True},
                {"IsCustomAttribute": False}, {"IsValidForCreate": False},
                {"IsValidForUpdate": False}, {"IsValidForRead": False},
                {"RequiredLevel": {"Value": "None"}}, {"IsAuditEnabled": {"Value": False}},
                {"SchemaName": "cap_ImpostorId"}, {"MetadataId": "not-a-guid"},
            ):
                metadata = table_response()
                parent, _ = add_observed_lookup_label(metadata, index)
                parent.update(mutation)
                with self.subTest(index=index, mutation=mutation), self.assertRaises(ValueError):
                    backend.check_tables(metadata)
            metadata = table_response()
            _, derived = add_observed_lookup_label(metadata, index)
            derived["AttributeOf"] = "cap_name"
            derived["LogicalName"] = "cap_namename"
            derived["SchemaName"] = "cap_NameName"
            with self.subTest(index=index, undeclared_parent=True), self.assertRaises(ValueError):
                backend.check_tables(metadata)

    def test_choice_values_and_labels_no_acceptance_default(self):
        for table in (backend.SPONSOR, backend.BOARD):
            response = choice_response(table)
            backend.check_choices(response, table)
            response["value"][0]["DefaultFormValue"] = 100000000
            with self.assertRaises(ValueError):
                backend.check_choices(response, table)
            response = choice_response(table)
            response["value"][0]["OptionSet"]["Options"][0]["Label"]["LocalizedLabels"][0][
                "Label"] = "Pending"
            with self.assertRaises(ValueError):
                backend.check_choices(response, table)

    def test_role_requests_only_table_scoped_privileges_no_automation_acceptance(self):
        roles = backend.role_requests()
        for tables in roles.values():
            self.assertLessEqual(set(tables), set(backend.TABLES))
            for grants in tables.values():
                self.assertLessEqual(set(grants), backend.ALLOWED_PRIVILEGES)
                self.assertLessEqual(set(grants.values()), set(backend.DEPTHS))
        reader = roles["Capstone Authority Preparation Reader"]
        self.assertTrue(all(grants == {"Read": "Local"} for grants in reader.values()))
        self.assertNotIn(backend.BOARD, roles["Capstone Authority Scope Submitter"])
        self.assertNotIn(backend.SPONSOR, roles["Capstone Authority Scope Submitter"])

    def test_role_resolution_uses_actual_privilege_ids_supported_depths(self):
        metadata = table_response()
        plans = backend.resolve_roles(metadata, BU)
        self.assertEqual(len(plans), 4)
        self.assertEqual(plans, backend.resolve_roles(metadata, BU))
        native_ids = {p["PrivilegeId"] for row in metadata["value"] for p in row["Privileges"]}
        for plan in plans:
            self.assertFalse(plan["assignment_authorized"])
            request = plan["replace_only_on_new_unassigned_role"]
            self.assertTrue(request["relative_url"].endswith("ReplacePrivilegesRole"))
            for privilege in request["body"]["Privileges"]:
                self.assertIn(privilege["PrivilegeId"], native_ids)
                self.assertEqual(privilege["BusinessUnitId"], BU)
        metadata["value"][0]["Privileges"][0]["CanBeBasic"] = False
        # Ensure the disabled native privilege is one requested by the scope author.
        metadata["value"][0]["Privileges"] = [
            {**p, "CanBeBasic": False} if p["PrivilegeType"] == "Create" else p
            for p in metadata["value"][0]["Privileges"]
        ]
        with self.assertRaises(ValueError):
            backend.resolve_roles(metadata, BU)

    def test_role_resolution_rejects_missing_ambiguous_and_shared_ids(self):
        for mode in ("missing", "duplicate", "shared"):
            metadata = table_response()
            if mode == "missing":
                metadata["value"][0]["Privileges"] = []
            elif mode == "duplicate":
                metadata["value"][0]["Privileges"] *= 2
            else:
                for row in metadata["value"]:
                    for privilege in row["Privileges"]:
                        privilege["PrivilegeId"] = identifier("same")
            with self.subTest(mode=mode), self.assertRaises(ValueError):
                backend.resolve_roles(metadata, BU)

    def test_observed_global_role_defaults_are_not_an_acceptable_definition(self):
        business_unit = "e0e0e0e0-0000-4000-8000-000000000007"
        plan = backend.resolve_roles(table_response(), business_unit)[0]
        self.assertEqual(plan["role_id"], "e412ec1c-1252-5cad-ae57-20a63071f76f")
        # Capture 031 was pre-create absence, not the post-create identity or assignment proof.
        self.assertIn("create_only", backend.check_role(plan, {"value": []}))
        rows = {"value": [{
            "roleid": plan["role_id"], "name": plan["name"],
            "_businessunitid_value": business_unit,
        }]}
        defaults = observed_role_defaults(business_unit)
        self.assertEqual(len(defaults["RolePrivileges"]), 9)
        self.assertTrue(all(p["Depth"] == "Global" for p in defaults["RolePrivileges"]))
        self.assertEqual(
            {p["PrivilegeName"] for p in defaults["RolePrivileges"] if
             p["PrivilegeName"].startswith(("prvCreate", "prvWrite"))},
            {"prvCreateSharePointData", "prvWriteSharePointData"})
        with self.assertRaisesRegex(ValueError, "Extra/missing role privileges"):
            backend.check_role(plan, rows, defaults, readback=True)
        # Removing the writes does not authorize tolerating the remaining Global defaults.
        reads = {"RolePrivileges": [p for p in defaults["RolePrivileges"]
                                    if p["PrivilegeName"].startswith("prvRead")]}
        with self.assertRaises(ValueError):
            backend.check_role(plan, rows, reads, readback=True)
        with self.assertRaises(ValueError):
            backend.check_role(plan, rows, {"RolePrivileges": defaults["RolePrivileges"][-2:]})

    def test_role_inspection_requires_exact_reviewed_receipt_acknowledgment_and_manifest(self):
        prior = role_inspection_receipt()
        args = (
            prior["created_ids"][0]["role_id"], prior["actual_business_unit_id"],
            "a" * 64, "b" * 64, "c" * 64, "c" * 64,
        )
        result = backend.check_role_inspection_acknowledgment(prior, *args)
        self.assertEqual(result["name"], "Capstone Authority Scope Submitter")
        self.assertFalse(result["repair_authorized"])
        self.assertFalse(result["role_assignments_authorized"])
        for mutation in (
            {"phase": "Readback"}, {"tenant_id": str(uuid.uuid4())},
            {"actual_business_unit_id": BU}, {"package_sha256": "d" * 64},
            {"token_helper_sha256": "d" * 64}, {"created_ids": []},
            {"cloud_write_attempts": 2}, {"role_assignments": 1},
            {"native_authorization_complete": True},
        ):
            changed = copy.deepcopy(prior)
            changed.update(mutation)
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                backend.check_role_inspection_acknowledgment(changed, *args)
        for mutation in (
            {"intent": "Administrator"}, {"path": "EntityDefinitions"},
            {"role_id": BU}, {"entity_id": "https://wrong.example/roles(" + args[0] + ")"},
            {"schema_name": "cap_Fake"},
        ):
            changed = copy.deepcopy(prior)
            changed["created_ids"][0].update(mutation)
            with self.subTest(ack_mutation=mutation), self.assertRaises(ValueError):
                backend.check_role_inspection_acknowledgment(changed, *args)
        for position, value in ((0, BU), (1, BU), (4, "d" * 64), (5, ""), (5, "C" * 64)):
            changed_args = list(args)
            changed_args[position] = value
            with self.subTest(argument=position), self.assertRaises(ValueError):
                backend.check_role_inspection_acknowledgment(prior, *changed_args)
        changed = copy.deepcopy(prior)
        changed["created_ids"] *= 2
        with self.assertRaises(ValueError):
            backend.check_role_inspection_acknowledgment(changed, *args)

    def test_role_repair_reviewed_artifacts_age_hash_and_exact_post_definition(self):
        root = Path(__file__).resolve().parents[2] / ".local-data" / ("role-repair-test-" + uuid.uuid4().hex)
        try:
            fixture = write_role_repair_fixture(root)
            args = (fixture["receipt"], fixture["receipt_sha256"], fixture["creation"],
                    fixture["creation_sha256"], fixture["role_id"], fixture["business_unit"],
                    "a" * 64, "b" * 64, "e" * 64, "f" * 64)
            reviewed = backend.load_reviewed_role_inspection(*args)
            backend.compare_role_repair_snapshot(
                reviewed, fixture["identity"], fixture["privileges"], fixture["summary"])
            with self.assertRaises(ValueError):
                backend.load_reviewed_role_inspection(
                    *args, now=datetime.now(timezone.utc) + timedelta(minutes=16))
            for index in (1, 3, 6, 7, 8, 9):
                wrong = list(args)
                wrong[index] = "d" * 64
                with self.subTest(argument=index), self.assertRaises(ValueError):
                    backend.load_reviewed_role_inspection(*wrong)
            changed = copy.deepcopy(fixture["privileges"])
            changed["RolePrivileges"][0]["Depth"] = "Basic"
            with self.assertRaisesRegex(ValueError, "snapshot drifted"):
                backend.compare_role_repair_snapshot(reviewed, fixture["identity"], changed, fixture["summary"])
            plan = backend.resolve_roles(table_response(), fixture["business_unit"])[0]
            expected = copy.deepcopy(plan["replace_only_on_new_unassigned_role"]["body"])
            for privilege in expected["Privileges"]:
                privilege.update(RecordFilterId=str(uuid.UUID(int=0)), RecordFilterUniqueName="")
            good = {"RolePrivileges": expected["Privileges"]}
            backend.check_role_repair_readback(plan, fixture["identity"], good, fixture["summary"])
            for bad in (fixture["privileges"], {"RolePrivileges": good["RolePrivileges"] + [
                    fixture["privileges"]["RolePrivileges"][0]]}):
                with self.assertRaises(ValueError):
                    backend.check_role_repair_readback(plan, fixture["identity"], bad, fixture["summary"])
            changed = copy.deepcopy(good)
            changed["RolePrivileges"][0]["Depth"] = "Global"
            with self.assertRaises(ValueError):
                backend.check_role_repair_readback(plan, fixture["identity"], changed, fixture["summary"])
            changed = copy.deepcopy(fixture["summary"])
            changed["zero_assignments_observed"] = False
            with self.assertRaises(ValueError):
                backend.check_role_repair_readback(plan, fixture["identity"], good, changed)
            artifact = next((root / "inspection").glob("*-role-association-presence-systemuserroles_association.json"))
            artifact.write_text("{}", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "artifact hash differs"):
                backend.load_reviewed_role_inspection(*args)
        finally:
            if root.exists():
                shutil.rmtree(root)

    def test_observed_post_204_six_privileges_still_rejects_four_retained_global_extras(self):
        actual = observed_partial_role_repair()
        business_unit = actual["RolePrivileges"][0]["BusinessUnitId"]
        metadata = table_response()
        scope = next(row for row in metadata["value"] if row["LogicalName"] == backend.SCOPE)
        intended_ids = {row["PrivilegeName"]: row["PrivilegeId"]
                        for row in actual["RolePrivileges"] if row["Depth"] == "Basic"}
        for privilege in scope["Privileges"]:
            name = "prv" + privilege["PrivilegeType"] + "cap_BusinessScopeVersion"
            if name in intended_ids:
                privilege["PrivilegeId"] = intended_ids[name]
        plan = backend.resolve_roles(metadata, business_unit)[0]
        wanted = plan["replace_only_on_new_unassigned_role"]["body"]["Privileges"]
        self.assertEqual({row["PrivilegeId"] for row in wanted}, set(intended_ids.values()))
        self.assertEqual(len(actual["RolePrivileges"]), 6)
        extras = [row for row in actual["RolePrivileges"] if row["Depth"] == "Global"]
        self.assertEqual({row["PrivilegeName"] for row in extras}, {
            "prvReadSharePointDocument", "prvReadSharePointData",
            "prvWriteSharePointData", "prvCreateSharePointData",
        })
        before_ids = {row["PrivilegeId"] for row in observed_role_defaults(business_unit)["RolePrivileges"]}
        after_ids = {row["PrivilegeId"] for row in actual["RolePrivileges"]}
        self.assertEqual(len(before_ids - after_ids), 5)
        identity = {
            "roleid": plan["role_id"], "name": plan["name"], "business_unit_id": business_unit,
            "isautoassigned": 0, "role_template_id": None, "flags_resolved": True,
        }
        summary = {"role_id": plan["role_id"], "assignment_queries_resolved": True,
                   "zero_assignments_observed": True}
        with self.assertRaisesRegex(ValueError, "Extra/missing role privileges"):
            backend.check_role_repair_readback(plan, identity, actual, summary)

    def test_role_collision_readback_exact_no_silent_replace(self):
        plan = backend.resolve_roles(table_response(), BU)[0]
        self.assertIn("create_only", backend.check_role(plan, {"value": []}))
        rows = {"value": [{"roleid": plan["role_id"], "name": plan["name"],
                           "_businessunitid_value": BU}]}
        expected = plan["replace_only_on_new_unassigned_role"]["body"]["Privileges"]
        privileges = {"RolePrivileges": copy.deepcopy(expected)}
        backend.check_role(plan, rows, privileges, readback=True)
        for privilege in privileges["RolePrivileges"]:
            privilege["Depth"] = backend.DEPTHS[privilege["Depth"]]
        backend.check_role(plan, rows, privileges)
        with self.assertRaises(ValueError):
            backend.check_role(plan, rows)
        privileges["RolePrivileges"][0]["Depth"] = "Global"
        with self.assertRaises(ValueError):
            backend.check_role(plan, rows, privileges)
        privileges = {"RolePrivileges": expected + [{"PrivilegeId": identifier("extra")}]}
        with self.assertRaises(ValueError):
            backend.check_role(plan, rows, privileges)
        rows["value"][0]["_businessunitid_value"] = identifier("otherbu")
        with self.assertRaises(ValueError):
            backend.check_role(plan, rows, {"RolePrivileges": expected})

    def test_evidence_json_explicit_version_and_bounded_strict_shape(self):
        value = {"schema_version": 1, "items": [{
            "kind": "governance_observation", "record_id": identifier("observation"),
            "row_version": "123", "sha256": "a" * 64,
        }]}
        self.assertEqual(backend.validate_evidence_json(json.dumps(value)), value)
        mutations = [
            lambda v: v.update(schema_version=True),
            lambda v: v.update(schema_version=2),
            lambda v: v.update(extra="caller authority"),
            lambda v: v.update(items=[]),
            lambda v: v["items"][0].update(kind="approval"),
            lambda v: v["items"][0].update(row_version="0"),
            lambda v: v["items"][0].update(row_version=123),
            lambda v: v["items"][0].update(sha256="A" * 64),
            lambda v: v["items"].append(copy.deepcopy(v["items"][0])),
        ]
        for mutate in mutations:
            changed = copy.deepcopy(value)
            mutate(changed)
            with self.subTest(mutation=mutate), self.assertRaises(ValueError):
                backend.validate_evidence_json(json.dumps(changed))
        for text in ('{"schema_version":1,"schema_version":1,"items":[]}', '{"value":NaN}'):
            with self.assertRaises(ValueError):
                backend.validate_evidence_json(text)

    def test_local_package_persistent_create_only_no_overwrite(self):
        directory = Path(__file__).resolve().parents[2] / ".local-data" / ("native-authority-test-" + uuid.uuid4().hex)
        try:
            result = backend.prepare(directory)
            self.assertEqual(result["native_operations"], 0)
            package = backend.strict_json((directory / "authoring-package.json").read_text())
            self.assertEqual(len(package["ordered_table_requests"]), 3)
            self.assertEqual(len(package["ordered_relationship_requests"]), 3)
            integrity = backend.strict_json((directory / "file-integrity.json").read_text())
            self.assertEqual(len(integrity), 7)
            with self.assertRaises(FileExistsError):
                backend.prepare(directory)
        finally:
            if directory.exists():
                shutil.rmtree(directory)


if __name__ == "__main__":
    unittest.main()
