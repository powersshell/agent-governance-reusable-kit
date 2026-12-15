import json
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sanitize_solution_export as s  # noqa: E402

REPO = Path(__file__).resolve().parents[2]
REAL_TENANT = "0a1b2c3d-1111-4222-8333-444455556666"
REAL_URL = "https://realorg.crm4.dynamics.com"
EXAMPLE_TENANT = "e0e0e0e0-0000-4000-8000-000000000001"
EXAMPLE_URL = "https://example-org.crm.dynamics.com"


def flow(tenant: str, url: str) -> dict:
    return {"properties": {"definition": {
        "parameters": {"$connections": {"type": "Object"}},
        "triggers": {"manual": {"metadata": {"operationMetadataId": tenant}}},
        "actions": {
            "Read": {"inputs": {"parameters": {"organization": url}}},
            "Check": {"expression": f"@equals(body('Read')?['tenant'],'{tenant}')"},
            "Text": {"inputs": f"Tenant {tenant} only"},
            "Parse": {"inputs": {"schema": {"properties": {"tenantId": {"enum": [tenant]}}}}},
        },
    }}}


class SanitizeTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.map = self.root / "map.json"
        self.map.write_text(json.dumps({
            "guids": [[REAL_TENANT, EXAMPLE_TENANT]],
            "strings": [[REAL_URL, EXAMPLE_URL], ["admin@realtenant.onmicrosoft.com", "reviewer@exampletenant.onmicrosoft.com"]],
        }))
        self.spec = self.root / "vars.json"
        self.spec.write_text(json.dumps({"variables": [
            {"schemaName": "cap_KitTenantId", "displayName": "Tenant", "configKey": "TENANT_ID", "description": "d"},
            {"schemaName": "cap_KitDataverseUrl", "displayName": "Url", "configKey": "DATAVERSE_URL", "description": "d"},
        ]}))
        self.template = REPO / "config" / "environment.template.json"

    def tearDown(self):
        self.tmp.cleanup()

    def make_export(self, extra: dict[str, str] | None = None) -> Path:
        export = self.root / "export.zip"
        app = self.root / "app.msapp"
        with zipfile.ZipFile(app, "w") as archive:
            archive.writestr("Src\\App.pa.yaml", f"Launch(\"{REAL_URL}\")")
        with zipfile.ZipFile(export, "w") as archive:
            archive.writestr("solution.xml", "<ImportExportXml><SolutionManifest><RootComponents>\n"
                                             "      <RootComponent type=\"29\" />\n    </RootComponents>"
                                             "</SolutionManifest></ImportExportXml>")
            archive.writestr("customizations.xml", f"<x id=\"{{{REAL_TENANT.upper()}}}\" n=\"{REAL_TENANT.replace('-', '')}\" />")
            archive.writestr(f"Workflows/Flow-{REAL_TENANT.upper()}.json", json.dumps(flow(REAL_TENANT, REAL_URL)))
            archive.write(app, "CanvasApps/app_DocumentUri.msapp")
            for name, text in (extra or {}).items():
                archive.writestr(name, text)
        return export

    def run_sanitize(self, export: Path) -> tuple[Path, dict]:
        output = self.root / "out"
        return output, s.sanitize(export, output, [self.map], self.spec, self.template)

    def test_replaces_values_paths_and_unpacks_canvas_app(self):
        output, result = self.run_sanitize(self.make_export())
        xml = (output / "customizations.xml").read_text()
        self.assertIn("{" + EXAMPLE_TENANT.upper() + "}", xml)
        self.assertIn(EXAMPLE_TENANT.replace("-", ""), xml)
        self.assertTrue((output / "Workflows" / f"Flow-{EXAMPLE_TENANT.upper()}.json").is_file())
        app = output / "CanvasApps" / "app_DocumentUri.msapp.src" / "Src" / "App.pa.yaml"
        self.assertEqual(app.read_text(), f"Launch(\"{EXAMPLE_URL}\")")
        self.assertFalse(list(output.rglob("*.msapp")))
        self.assertEqual(result["canvasApps"], ["CanvasApps\\app_DocumentUri.msapp.src"] if sys.platform == "win32"
                         else ["CanvasApps/app_DocumentUri.msapp.src"])

    def test_points_flow_values_at_environment_variables(self):
        output, result = self.run_sanitize(self.make_export())
        self.assertEqual(result["environmentVariables"], ["cap_KitDataverseUrl", "cap_KitTenantId"])
        data = json.loads(next((output / "Workflows").glob("*.json")).read_text())
        definition = data["properties"]["definition"]
        actions = definition["actions"]
        tenant_ref = "parameters('cap_KitTenantId (cap_KitTenantId)')"
        self.assertEqual(actions["Read"]["inputs"]["parameters"]["organization"],
                         "@parameters('cap_KitDataverseUrl (cap_KitDataverseUrl)')")
        self.assertEqual(actions["Check"]["expression"], f"@equals(body('Read')?['tenant'],{tenant_ref})")
        self.assertEqual(actions["Text"]["inputs"], "Tenant @{" + tenant_ref + "} only")
        self.assertEqual(actions["Parse"]["inputs"]["schema"]["properties"]["tenantId"]["enum"], [EXAMPLE_TENANT])
        self.assertEqual(definition["triggers"]["manual"]["metadata"]["operationMetadataId"], EXAMPLE_TENANT)
        declared = definition["parameters"]["cap_KitTenantId (cap_KitTenantId)"]
        self.assertEqual(declared["defaultValue"], EXAMPLE_TENANT)
        self.assertEqual(declared["metadata"]["schemaName"], "cap_KitTenantId")
        self.assertIn("$connections", definition["parameters"])
        manifest = (output / "solution.xml").read_text()
        self.assertEqual(manifest.count('type="380"'), 2)
        variable = (output / "environmentvariabledefinitions" / "cap_KitTenantId" / "environmentvariabledefinition.xml")
        self.assertIn(f"<defaultvalue>{EXAMPLE_TENANT}</defaultvalue>", variable.read_text())

    def test_unmapped_real_values_stop_the_run(self):
        export = self.make_export({"notes.txt": "owner someone@contoso-real.com at realtenant.sharepoint.com"})
        with self.assertRaises(s.SanitizeError) as caught:
            self.run_sanitize(export)
        self.assertIn("e-mail address", str(caught.exception))
        self.assertIn("tenant domain", str(caught.exception))
        self.assertNotIn("someone", str(caught.exception))
        self.assertFalse((self.root / "out").exists())

    def test_mapped_email_is_replaced(self):
        output, _ = self.run_sanitize(self.make_export({"a.json": "\"admin@realtenant.onmicrosoft.com\""}))
        self.assertEqual((output / "a.json").read_text(), "\"reviewer@exampletenant.onmicrosoft.com\"")

    def test_committed_package_has_no_unexpected_tenant_values(self):
        package = REPO / "solution" / "src"
        if not package.is_dir():
            self.skipTest("solution/src not present")
        self.assertEqual(s.find_leaks(package, {}), [])


if __name__ == "__main__":
    unittest.main()
