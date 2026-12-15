"""Fixture checks, not native enforcement or persona evidence."""

import copy
import unittest
import uuid

import prepare_policy_schema_staging as schema


def snapshot(*, complete):
    head = {
        "MetadataId": str(uuid.uuid4()), "LogicalName": schema.HEAD,
        "IsManaged": False, "IsOptimisticConcurrencyEnabled": True,
        "IsAuditEnabled": {"Value": True}, "Attributes": [],
    }
    rows = [head]
    if complete:
        head["Attributes"] = schema.head_fields()
        for logical, table in schema.definitions().items():
            row = copy.deepcopy(table)
            row.update(
                MetadataId=str(uuid.uuid4()), LogicalName=logical,
                IsManaged=False, IsCustomEntity=True,
                PrimaryIdAttribute=logical + "id", PrimaryNameAttribute="cap_name",
                Keys=schema.keys()[logical],
            )
            for key in row["Keys"]:
                key.update(MetadataId=str(uuid.uuid4()), IsManaged=False, EntityKeyIndexStatus="Active")
            rows.append(row)
    for row in rows:
        for attribute in row["Attributes"]:
            attribute.update(MetadataId=str(uuid.uuid4()), LogicalName=attribute["SchemaName"].lower(),
                             IsCustomAttribute=True, IsManaged=False, IsSecured=False)
            attribute.setdefault("IsPrimaryName", False)
    return {"tables": rows, "row_presence": {schema.REVISION: False, schema.RECEIPT: False},
            "solution_table_ids": [row["MetadataId"] for row in rows]}


class PolicySchemaStagingTests(unittest.TestCase):
    def test_absence_produces_only_nine_exact_create_operations(self):
        result = schema.plan(snapshot(complete=False))
        self.assertEqual([r["kind"] for r in result["requests"]],
                         ["table"] * 2 + ["attribute"] * 2 + ["key"] * 5)
        self.assertFalse(result["schema_complete"])
        self.assertFalse(result["runtime_authority_activated"])
        self.assertTrue(all(r["path"] == "EntityDefinitions" or r["path"].startswith("EntityDefinitions(")
                            for r in result["requests"]))

    def test_complete_metadata_has_no_writes_but_requires_active_indexes_and_empty_tables(self):
        native = snapshot(complete=True)
        native["tables"][1]["Keys"][1]["KeyAttributes"].reverse()
        self.assertTrue(schema.plan(native)["schema_complete"])
        key = native["tables"][1]["Keys"][0]
        key["EntityKeyIndexStatus"] = "InProgress"
        result = schema.plan(native)
        self.assertFalse(result["schema_complete"])
        self.assertEqual(result["requests"], [])
        self.assertEqual(result["pending_keys"], [key["SchemaName"]])
        key["EntityKeyIndexStatus"] = "Failed"
        with self.assertRaisesRegex(ValueError, "index"):
            schema.plan(native)
        key["EntityKeyIndexStatus"] = "Active"
        native["row_presence"][schema.REVISION] = True
        with self.assertRaisesRegex(ValueError, "business rows"):
            schema.plan(native)

    def test_drift_never_becomes_an_implicit_repair(self):
        def cases():
            value = snapshot(complete=True)
            value["tables"][1]["Attributes"][1]["MaxLength"] = 850
            yield value
            value = snapshot(complete=True)
            value["tables"][0]["Attributes"][0]["IsAuditEnabled"]["Value"] = False
            yield value
            value = snapshot(complete=True)
            value["tables"][1]["Keys"][0]["KeyAttributes"] = ["cap_sourcebotid"]
            yield value
            value = snapshot(complete=True)
            value["tables"][1]["Attributes"].append({
                "LogicalName": "cap_unreviewed", "IsCustomAttribute": True,
            })
            yield value
            value = snapshot(complete=True)
            value["tables"][1]["Attributes"].pop()
            yield value
            value = snapshot(complete=True)
            value["solution_table_ids"].pop()
            yield value
            value = snapshot(complete=True)
            value["tables"][1]["Attributes@odata.nextLink"] = "https://example.invalid"
            yield value
        for value in cases():
            with self.subTest(value=value), self.assertRaises(ValueError):
                schema.plan(value)

    def test_head_addition_and_native_identity_are_bound_into_review(self):
        value = snapshot(complete=True)
        before = schema.plan(value)
        value["tables"][0]["MetadataId"] = str(uuid.uuid4())
        value["solution_table_ids"][0] = value["tables"][0]["MetadataId"]
        after = schema.plan(value)
        self.assertEqual(before["manifest_sha256"], after["manifest_sha256"])
        self.assertNotEqual(before["state_sha256"], after["state_sha256"])
        value["tables"][0]["Attributes"].pop()
        remaining = schema.plan(value)["requests"]
        self.assertEqual(len(remaining), 1)
        self.assertEqual(remaining[0]["body"]["SchemaName"], "cap_currentpolicysequence")


if __name__ == "__main__":
    unittest.main()
