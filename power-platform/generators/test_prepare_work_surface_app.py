import contextlib
import io
import json
import re
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
import zipfile

import kit_paths  # noqa: F401  (adds ../../discovery to sys.path)
from prepare_discovery import SOURCES as DISCOVERY_SOURCES
from prepare_work_surface_app import (
    EXCEPTION_COLUMNS, GALLERY_VARIANT, MARKER, QUEUE, SOURCES, SUBMISSION_COLUMNS,
    build_screens, build_view_screens,
    case_evidence_formula, gallery_open_formula, main, native_control_types,
    render_controls, submission_formula, submissions_formula,
)


NATIVE_SOURCE = (
    "Screens:\n  scrSample:\n    Children:\n"
    "      - lblSample:\n          Control: Label@2.5.1\n"
    "      - btnSample:\n          Control: Classic/Button@2.2.0\n"
    "      - txtSample:\n          Control: Classic/TextInput@2.3.2\n"
    "      - conSample:\n          Control: GroupContainer@1.5.0\n"
    "          Variant: ManualLayout\n"
)
GALLERY_SOURCE = (
    "- Gallery1:\n    Control: Gallery@2.15.0\n"
    f"    Variant: {GALLERY_VARIANT}\n"
    "    Properties:\n      X: =60\n      Y: =60\n"
)


def flatten(controls):
    for item in controls:
        yield item
        yield from flatten(item.get("children", []))


class NativeControlSampleTests(unittest.TestCase):
    def scratch(self):
        directory = tempfile.TemporaryDirectory(prefix=".workbench-test-", dir=Path(__file__).parent)
        self.addCleanup(directory.cleanup)
        return Path(directory.name)

    def sample(self, entries):
        path = self.scratch() / "native-sample.msapp"
        with zipfile.ZipFile(path, "w") as archive:
            for name, content in entries.items():
                archive.writestr(name, content)
        return path

    def test_packet_views_read_intake_review_and_retained_failure_contracts(self):
        # These are the existing flow's three packet shapes, not a new data schema.
        intake = {
            "contractVersion": 1, "sourceAgentId": SOURCES[0], "businessPurpose": "Product guidance",
            "businessOutcome": "Reuse", "successMeasure": "One traceable review",
            "usageBoundary": "Fictional products only", "declaredDataAccess": "Synthetic",
            "declaredAutonomy": "Informational", "declaredPeopleDecisions": "no",
        }
        packets = [
            intake,
            {"contractVersion": 1, "intake": intake,
             "workflow": {"state": "Approve", "approvalId": "native-approval", "flowRunId": "run"}},
            {"contractVersion": 1, "originalIntake": json.dumps(intake),
             "workflow": {"state": "Needs attention", "reason": "Do not retry approval creation."}},
        ]
        formula = case_evidence_formula("business")
        for packet in packets:
            with self.subTest(shape=list(packet)):
                self.assertEqual(packet["contractVersion"], 1)
                if "originalIntake" in packet:
                    self.assertIn("ParseJSON(Text(evidence.originalIntake))", formula)
                    original = json.loads(packet["originalIntake"])
                elif "intake" in packet:
                    self.assertIn("evidence.intake, evidence", formula)
                    original = packet["intake"]
                else:
                    self.assertIn("evidence.intake, evidence", formula)
                    original = packet
                for field in ("businessPurpose", "businessOutcome", "successMeasure", "usageBoundary"):
                    self.assertIn(field, original)
                    self.assertIn(f"Text(intake.{field})", formula)
        for section in ("business", "declarations", "technical"):
            text = case_evidence_formula(section)
            self.assertIn('Text(evidence.contractVersion) <> "1"', text)
            self.assertIn('Text(intake.contractVersion) <> "1"', text)
            self.assertIn("Case evidence could not be read.", text)
            self.assertEqual(text.count("varSelectedCase.Description"), 1)
            self.assertNotIn("JSON(", text.replace("ParseJSON(", ""))

    def test_failure_note_and_missing_evidence_survive_unreadable_original_intake(self):
        review = case_evidence_formula("review")
        source = case_evidence_formula("source")
        for formula in (review, source):
            self.assertNotIn("originalIntake", formula)
            self.assertNotIn("intake.contractVersion", formula)
            self.assertIn("IfError(", formula)
        self.assertIn("Text(evidence.workflow.reason)", review)
        self.assertIn("Text(evidence.workflow.completedAt)", review)
        self.assertIn("Missing approval evidence does not prove that no approval exists", review)
        self.assertIn("Native Approvals is authoritative", review)
        self.assertIn("Text(evidence.sourceSnapshot.name)", source)
        self.assertIn("Text(evidence.sourceSnapshot.modifiedon)", source)
        self.assertIn("Not captured in this case", source)
        self.assertIn("not a live check", source)
        declarations = case_evidence_formula("declarations")
        self.assertIn("not verified risk classification or security assurance", declarations)
        self.assertNotIn("declaredPeopleDecisions", review + source)
        self.assertNotIn("Approve", source)

    def test_real_gallery_search_status_empty_and_read_error_contracts(self):
        controls = {item["name"]: item for item in flatten(build_view_screens()["scrMySubmissions"])}
        gallery = controls["UxSubmissionsGallery"]
        self.assertEqual(gallery["kind"], "Gallery")
        formula = gallery["properties"]["Items"]
        for field in ("Subject", "UxPurpose", "UxSourceName", "UxSourceId", "UxCaseId"):
            self.assertIn(field, formula)
        self.assertIn("Trim(UxSubmissionsSearch.Text)", formula)
        self.assertIn("'Sub-Category' = varUxStatus", formula)
        self.assertIn("'Created On', SortOrder.Descending", formula)
        self.assertIn(QUEUE, formula)
        self.assertIn(f"FirstN({QUEUE}, 0)", formula)
        state = controls["UxSubmissionsState"]["properties"]["Text"]
        self.assertIn("No matching cases", state)
        self.assertIn("Queue read failed", state)
        self.assertIn("IfError(", state)
        for index, status in enumerate(("All", "Submitted", "Approval pending", "Approve", "Reject", "Needs attention")):
            self.assertEqual(
                controls[f"UxSubmissionsFilter{index}"]["properties"]["OnSelect"],
                f"Set(varUxStatus, {json.dumps(status)})",
            )
        self.assertNotIn("txtCaseLookup", controls)
        self.assertNotIn("GUID(", gallery_open_formula())

    def test_gallery_selection_confirms_scope_and_reconciles_without_resubmitting(self):
        action = gallery_open_formula()
        self.assertIn(f"LookUp({QUEUE}, Task = ThisItem.Task)", action)
        self.assertIn("Refresh(Tasks)", action)
        self.assertIn("IsBlank(confirmed.Task)", action)
        self.assertIn("Set(varSelectedCase, confirmed)", action)
        self.assertIn('varSelectedCase.Subject = "Demo agent review | " & Text(varSubmissionId)', action)
        self.assertIn("Set(varSubmissionUnconfirmed, false)", action)
        self.assertIn("Set(varSubmittedCase, varSelectedCase)", action)
        self.assertIn("Set(varUxTechnicalExpanded, false)", action)
        self.assertIn("Navigate(scrCaseEvidence)", action)
        self.assertNotIn("Set(varSubmissionId, Blank())", action)

    def test_gallery_error_fallback_retains_every_enriched_row_column(self):
        screens = build_view_screens()
        for screen, name, columns in (
            ("scrMySubmissions", "UxSubmissionsGallery", SUBMISSION_COLUMNS),
            ("scrBoardPosture", "UxBoardExceptions", EXCEPTION_COLUMNS),
        ):
            gallery = next(item for item in screens[screen] if item["name"] == name)
            items = gallery["properties"]["Items"]
            expected_empty = (
                f"AddColumns(FirstN({QUEUE}, 0), "
                + ", ".join(f'{column}, ""' for column in columns) + ")"
            )
            with self.subTest(gallery=name):
                self.assertTrue(items.endswith(", " + expected_empty + ")"))
                fallback = items[items.rfind("AddColumns(FirstN("):]
                self.assertNotIn("ParseJSON(", fallback)
                referenced = {
                    field for item in flatten(gallery["children"])
                    for formula in item["properties"].values()
                    for field in re.findall(r"ThisItem\.(Ux\w+)", formula)
                }
                self.assertTrue(referenced)
                self.assertTrue(referenced.issubset(set(columns)))
                for field in referenced:
                    self.assertIn(f'{field}, ""', fallback)

    def test_native_timestamps_are_local_readable_and_isolate_invalid_date_errors(self):
        for section, field, missing in (
            ("review", "evidence.workflow.completedAt", "Not recorded in this case"),
            ("source", "evidence.sourceSnapshot.modifiedon", "Not captured in this case"),
        ):
            formula = case_evidence_formula(section)
            with self.subTest(section=section):
                self.assertIn(f'If(IsBlank(Text({field})), "{missing}", IfError(', formula)
                self.assertIn(f"DateTimeValue(Text({field})), DateTimeFormat.ShortDateTime", formula)
                self.assertIn('" (local time)"', formula)
                self.assertIn("Recorded timestamp could not be read; inspect native evidence.", formula)

    def test_new_interactive_controls_have_labels_keyboard_focus_and_metric_state_contrast(self):
        def contrast(first, second):
            def luminance(formula):
                rgb = re.search(r"#([0-9a-f]{6})", formula).group(1)
                channels = [int(rgb[index:index + 2], 16) / 255 for index in (0, 2, 4)]
                linear = [value / 12.92 if value <= .04045 else ((value + .055) / 1.055) ** 2.4
                          for value in channels]
                return sum(value * weight for value, weight in zip(linear, (.2126, .7152, .0722)))
            values = sorted((luminance(first), luminance(second)))
            return (values[1] + .05) / (values[0] + .05)

        for screen, controls in build_view_screens().items():
            for item in flatten(controls):
                props = item["properties"]
                if item["kind"] in ("Gallery", "Classic/TextInput"):
                    with self.subTest(control=item["name"]):
                        self.assertTrue(props["AccessibleLabel"].strip('"'))
                        if item["kind"] == "Gallery":
                            self.assertEqual(props["TabIndex"], "0")
                if item["kind"] == "Classic/Button":
                    self.assertNotIn("AccessibleLabel", props)
                    self.assertTrue(props["Text"].strip('"'))
                if item["kind"] == "Classic/Button" and item["name"].startswith("UxBoardMetric"):
                    for state in ("", "Hover", "Pressed"):
                        self.assertGreaterEqual(contrast(props[state + "Color"], props[state + "Fill"]), 4.5)
                if item["kind"] == "Label":
                    scrollable_case = screen == "scrCaseEvidence" and props.get("Overflow") == "Overflow.Scroll"
                    self.assertEqual(props["TabIndex"], "0" if scrollable_case else "-1")
                    if scrollable_case:
                        self.assertGreaterEqual(int(props["FocusedBorderThickness"]), 2)

    def test_native_pa2108_button_limitation_keeps_supported_gallery_accessible_labels(self):
        types = {
            "Label": "Label@2.5.1", "Classic/Button": "Classic/Button@2.2.0",
            "Classic/TextInput": "Classic/TextInput@2.3.2", "Gallery": "Gallery@2.15.0",
            "GroupContainer": "GroupContainer@1.5.0",
        }
        for controls in build_view_screens().values():
            for item in flatten(controls):
                if item["kind"] == "Classic/Button":
                    rendered = render_controls([item], types)
                    self.assertIn("Control: Classic/Button@2.2.0", rendered)
                    self.assertNotIn("AccessibleLabel:", rendered)
                    self.assertIn("      Text: |-", rendered)
                elif item["kind"] == "Gallery":
                    self.assertTrue(item["properties"]["AccessibleLabel"])

    def test_views_have_no_persistent_writes_or_approval_creation(self):
        for screen, controls in build_view_screens().items():
            for item in flatten(controls):
                with self.subTest(screen=screen, control=item["name"]):
                    self.assertTrue(item["name"].startswith("Ux"))
                    for formula in item["properties"].values():
                        for forbidden in ("Patch(", "SubmitForm(", "Remove(", "RemoveIf(", "UpdateIf(", ".Run("):
                            self.assertNotIn(forbidden, formula)
        self.assertNotIn("GUID(", submissions_formula())

    def test_board_metrics_link_to_statuses_and_exceptions_ignore_search_filters(self):
        controls = {item["name"]: item for item in flatten(build_view_screens()["scrBoardPosture"])}
        for index, status in enumerate(("All", "Approve", "Approval pending", "Needs attention")):
            metric = controls[f"UxBoardMetric{index}"]["properties"]
            self.assertIn(f'Set(varUxStatus, "{status}")', metric["OnSelect"])
            self.assertIn("CountRows(", metric["Text"])
            self.assertIn("Read error", metric["Text"])
            self.assertIn("Reset(UxSubmissionsSearch)", metric["OnSelect"])
        queue = controls["UxBoardExceptions"]["properties"]["Items"]
        self.assertIn('\'Sub-Category\' = "Needs attention"', queue)
        self.assertNotIn("varUxStatus", queue)
        self.assertNotIn("UxSubmissionsSearch", queue)
        self.assertIn("evidence.workflow.reason", controls["UxBoardExceptionsDetail"]["properties"]["Text"])
        self.assertIn("Exception queue read failed", controls["UxBoardExceptionsState"]["properties"]["Text"])

    def test_case_layout_has_separate_scrollable_columns_and_collapsed_technical_details(self):
        controls = {item["name"]: item["properties"]
                    for item in flatten(build_view_screens()["scrCaseEvidence"])}
        self.assertLess(int(controls["UxCaseBusinessCard"]["X"]), int(controls["UxCaseReviewCard"]["X"]))
        for name in ("Business", "Declarations", "Review", "Source", "Technical"):
            self.assertEqual(controls["UxCase" + name]["Overflow"], "Overflow.Scroll")
        self.assertEqual(controls["UxCaseTechnicalCard"]["Visible"], "Coalesce(varUxTechnicalExpanded, false)")
        self.assertIn("!Coalesce(varUxTechnicalExpanded, false)",
                      controls["UxCaseTechnicalToggle"]["OnSelect"])
        self.assertIn("/approvals/received", controls["UxCaseNativeReview"]["OnSelect"])
        self.assertIn(QUEUE, controls["UxCaseRefresh"]["OnSelect"])

    def test_workbench_scope_and_intake_submission_guards_are_preserved(self):
        self.assertEqual(DISCOVERY_SOURCES, (
            "e0e0e0e0-0000-4000-8000-000000000012",
            "e0e0e0e0-0000-4000-8000-000000000013",
        ))
        self.assertEqual(SOURCES, ("f1f1f1f1-0000-4000-8000-000000000006",))
        controls = {item["name"]: item["properties"] for item in build_screens()["scrMakerIntake"]}
        self.assertEqual(controls["txtIntakeSource"]["Default"], f'"{SOURCES[0]}"')
        formula = submission_formula()
        self.assertEqual(controls["btnIntakeSubmit"]["OnSelect"], formula)
        self.assertIn(f'Category: "{MARKER}"', formula)
        self.assertIn(f'in ["{SOURCES[0]}"]', formula)
        self.assertNotIn("Task: varSubmissionId", formula)
        self.assertIn('Subject: "Demo agent review | " & Text(varSubmissionId)', formula)
        self.assertIn('varSubmittedCase.Subject <> "Demo agent review | " & Text(varSubmissionId)', formula)
        self.assertIn("varSubmitting || varSubmissionUnconfirmed || !IsBlank(varSubmittedCase.Task)", formula)
        for historical in DISCOVERY_SOURCES:
            self.assertNotIn(historical, formula)

    def test_new_intake_removes_measure_and_renames_only_the_requested_questions(self):
        controls = {item["name"]: item["properties"] for item in build_screens()["scrMakerIntake"]}
        self.assertNotIn("lblIntakeMeasure", controls)
        self.assertNotIn("txtIntakeMeasure", controls)
        formula = controls["btnIntakeSubmit"]["OnSelect"]
        self.assertNotIn("txtIntakeMeasure", formula)
        self.assertNotIn("successMeasure", formula)
        for name, question, maximum in (
            ("Boundary", "What should - and shouldn't - this agent be used for?", 8000),
            ("Data", "What data can this agent access?", 2000),
            ("Autonomy", "What can this agent do without human approval?", 1000),
        ):
            with self.subTest(field=name):
                self.assertEqual(controls[f"lblIntake{name}"]["Text"], json.dumps(question))
                self.assertEqual(controls[f"txtIntake{name}"]["AccessibleLabel"], json.dumps(question))
                self.assertEqual(controls[f"txtIntake{name}"]["MaxLength"], str(maximum))
                self.assertIn(f"IsBlank(Trim(txtIntake{name}.Text))", formula)
        for field, name in (
            ("usageBoundary", "Boundary"), ("declaredDataAccess", "Data"),
            ("declaredAutonomy", "Autonomy"),
        ):
            self.assertIn(f"{field}: Trim(txtIntake{name}.Text)", formula)
        self.assertIn("contractVersion: 1", formula)
        self.assertIn('Coalesce(Text(intake.successMeasure), "Not provided")',
                      case_evidence_formula("business"))

    def test_new_submission_resets_only_existing_inputs_and_preserves_reconciliation_guards(self):
        screens = build_screens()
        controls = {item["name"]: item for item in flatten(screens["scrMySubmissions"])}
        props = controls["UxSubmissionsNew"]["properties"]
        names = ("Source", "Purpose", "Outcome", "Boundary", "Data", "Autonomy", "People")
        expected = (
            "If(varSubmitting || varSubmissionUnconfirmed, "
            'Notify("Wait for the current submission or reconcile it by opening the matching case before starting another.", NotificationType.Error), '
            "Set(varSubmittedCase, Blank()); Set(varSubmissionId, Blank()); "
            + "; ".join(f"Reset(txtIntake{name})" for name in names)
            + "; Navigate(scrMakerIntake))"
        )
        self.assertEqual(props["OnSelect"], expected)
        self.assertEqual(props["DisplayMode"],
                         "If(varSubmitting || varSubmissionUnconfirmed, DisplayMode.Disabled, DisplayMode.Edit)")
        inputs = {item["name"] for item in flatten(screens["scrMakerIntake"])
                  if item["kind"] == "Classic/TextInput"}
        self.assertEqual(set(re.findall(r"Reset\((txtIntake\w+)\)", props["OnSelect"])), inputs)
        for screen in screens.values():
            for item in flatten(screen):
                for formula in item["properties"].values():
                    self.assertNotIn("txtIntakeMeasure", formula)

    def test_native_source_versions_and_supplemental_gallery_are_not_guessed(self):
        for separator in ("/", "\\"):
            with self.subTest(separator=separator):
                path = self.sample({separator.join(("Src", "screen.pa.yaml")): NATIVE_SOURCE + GALLERY_SOURCE})
                self.assertEqual(native_control_types(path), {
                    "Label": "Label@2.5.1", "Classic/Button": "Classic/Button@2.2.0",
                    "Classic/TextInput": "Classic/TextInput@2.3.2", "Gallery": "Gallery@2.15.0",
                    "GroupContainer": "GroupContainer@1.5.0",
                })
        path = self.sample({"Src/screen.pa.yaml": NATIVE_SOURCE})
        with self.assertRaisesRegex(ValueError, "do not guess"):
            native_control_types(path)
        supplemental = path.parent / "gallery.pa.yaml"
        supplemental.write_text(GALLERY_SOURCE, encoding="utf-8")
        self.assertEqual(native_control_types(path, supplemental)["Gallery"], "Gallery@2.15.0")
        supplemental.write_text(GALLERY_SOURCE.replace(GALLERY_VARIANT, "UnverifiedVariant"), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "do not guess"):
            native_control_types(path, supplemental)

    def test_rejects_missing_incompatible_or_conflicting_samples(self):
        for input_type in ("", "TextInput@0.0.54", "Classic/TextInput@unverified"):
            path = self.sample({"Src/screen.pa.yaml": NATIVE_SOURCE.replace(
                "Classic/TextInput@2.3.2", input_type,
            ) + GALLERY_SOURCE})
            with self.subTest(input_type=input_type), self.assertRaisesRegex(ValueError, "do not guess"):
                native_control_types(path)
        path = self.sample({
            "Src/first.pa.yaml": NATIVE_SOURCE + GALLERY_SOURCE,
            "Src/second.pa.yaml": "      Control: Classic/Button@2.3.0\n",
        })
        with self.assertRaisesRegex(ValueError, "One native version"):
            native_control_types(path)

    def test_views_only_cli_renders_native_nested_children_and_replacement_manifest(self):
        path = self.sample({"Src/screen.pa.yaml": NATIVE_SOURCE + GALLERY_SOURCE})
        original = path.read_bytes()
        output = path.parent / "generated"
        with patch("sys.argv", [
            "prepare_work_surface_app.py", "--native-app", str(path),
            "--views-only", "--output-directory", str(output),
        ]), contextlib.redirect_stdout(io.StringIO()):
            main()
        self.assertEqual(path.read_bytes(), original)
        self.assertEqual(len(list(output.glob("*.controls.pa.yaml"))), 3)
        self.assertFalse((output / "scrMakerIntake.controls.pa.yaml").exists())
        text = (output / "scrMySubmissions.controls.pa.yaml").read_text(encoding="utf-8")
        self.assertIn("Control: Gallery@2.15.0", text)
        self.assertIn(f"Variant: {GALLERY_VARIANT}", text)
        self.assertIn("    Children:\n      - UxSubmissionsGalleryPurpose:\n          Control: Label@", text)
        self.assertNotIn("Screens:", text)
        manifest = json.loads((output / "manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["task_marker"], MARKER)
        self.assertFalse(manifest["runtime_proved"])
        self.assertFalse(manifest["publication_authorized"])
        self.assertIn("scrMakerIntake controls and behavior", manifest["application_plan"]["preserve"])
        self.assertEqual(manifest["application_plan"]["mode"], "existing-screen-child-replacement")
        patches = json.loads((output / "property-patches.json").read_text(encoding="utf-8"))["patches"]
        actual = {
            (screen, item["name"]): item["properties"]
            for screen, controls in build_view_screens().items() for item in flatten(controls)
        }
        changed_text = set()
        changed_items = set()
        for entry in patches:
            self.assertNotEqual(entry["screen"], "scrMakerIntake")
            if entry["control"] not in ("UxSubmissionsGallery", "UxBoardExceptions"):
                self.assertNotIn("AccessibleLabel", entry["properties"])
            for prop, formula in entry["properties"].items():
                self.assertEqual(formula, "=" + actual[(entry["screen"], entry["control"])][prop])
                if prop == "Text":
                    changed_text.add(entry["control"])
                if prop == "Items":
                    changed_items.add(entry["control"])
        self.assertEqual(changed_text, {"UxCaseReview", "UxCaseSource"})
        self.assertEqual(changed_items, {"UxSubmissionsGallery", "UxBoardExceptions"})

    def test_native_cards_and_gallery_children_stay_inside_the_1366_by_768_surface(self):
        names = []
        for controls in build_view_screens().values():
            for item in flatten(controls):
                names.append(item["name"])
                props = item["properties"]
                for child in item.get("children", []):
                    child_props = child["properties"]
                    max_height = int(props.get("TemplateSize", props["Height"]))
                    self.assertLessEqual(int(child_props["X"]) + int(child_props["Width"]), int(props["Width"]))
                    self.assertLessEqual(int(child_props["Y"]) + int(child_props["Height"]), max_height)
            for item in controls:
                props = item["properties"]
                self.assertLessEqual(int(props["X"]) + int(props["Width"]), 1366)
                self.assertLessEqual(int(props["Y"]) + int(props["Height"]), 768)
        self.assertEqual(len(names), len(set(names)))


if __name__ == "__main__":
    unittest.main()
