"""Generate Studio-pasteable controls from native control samples; never deploy."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import zipfile

import kit_paths  # noqa: F401  (adds ../../discovery to sys.path)
from prepare_discovery import ENVIRONMENT, TENANT

APP_ID = "e0e0e0e0-0000-4000-8000-000000000019"
# Workbench-only approval; Discovery's historical pilot scope is independent.
SOURCES = ("f1f1f1f1-0000-4000-8000-000000000006",)
MARKER = "capstone.agent-review.v1"
SCREENS = {
    "scrMakerIntake": "Submit an agent for review",
    "scrMySubmissions": "Demo submissions",
    "scrBoardPosture": "Governance board posture",
    "scrCaseEvidence": "Case evidence and native review",
}
QUEUE = f'Filter(Tasks, Category = "{MARKER}")'
FIELDS = [
    ("Source", "Source agent ID", 36, SOURCES[0], False),
    ("Purpose", "Business purpose", 4000, "", True),
    ("Outcome", "Expected business outcome", 4000, "", True),
    ("Boundary", "What should - and shouldn't - this agent be used for?", 8000, "", True),
    ("Data", "What data can this agent access?", 2000, "", True),
    ("Autonomy", "What can this agent do without human approval?", 1000, "", True),
    ("People", "Decides about people? yes / no / unknown", 7, "", False),
]
REQUIRED_CONTROLS = ("Label", "Classic/Button", "Classic/TextInput", "Gallery", "GroupContainer")
GALLERY_VARIANT = "BrowseLayout_Vertical_TwoTextOneImageVariant_ver5.0"
CONTAINER_VARIANT = "ManualLayout"
SUBMISSION_COLUMNS = ("UxPurpose", "UxSourceName", "UxSourceId", "UxCaseId")
EXCEPTION_COLUMNS = ("UxPurpose",)


def native_control_types(path, gallery_source=None):
    found = {name: set() for name in REQUIRED_CONTROLS}
    sources = []
    with zipfile.ZipFile(path) as app:
        for info in app.infolist():
            name = info.filename.replace("\\", "/")
            if not name.startswith("Src/") or not name.endswith(".pa.yaml"):
                continue
            if info.file_size > 2_000_000:
                raise ValueError("Native control source exceeds the bounded sample size")
            sources.append(app.read(info).decode("utf-8-sig"))
    if gallery_source is not None:
        if gallery_source.stat().st_size > 2_000_000:
            raise ValueError("Native gallery source exceeds the bounded sample size")
        sources.append(gallery_source.read_text(encoding="utf-8-sig"))
    variants = {"Gallery": set(), "GroupContainer": set()}
    for text in sources:
        for kind, version in re.findall(
            r"^\s+Control:\s+(Label|Classic/Button|Classic/TextInput|Gallery|GroupContainer)@(\d+\.\d+\.\d+)\s*$",
            text, re.MULTILINE,
        ):
            found[kind].add(version)
        for kind in variants:
            variants[kind].update(re.findall(
                rf"Control:\s+{kind}@\d+\.\d+\.\d+\s*\n\s+Variant:\s+(\S+)", text,
            ))
    if any(len(versions) != 1 for versions in found.values()):
        raise ValueError(
            "One native version each of Label, Classic/Button, Classic/TextInput, Gallery and GroupContainer "
            "is required. Insert supported samples in Studio; do not guess versions."
        )
    if variants != {"Gallery": {GALLERY_VARIANT}, "GroupContainer": {CONTAINER_VARIANT}}:
        raise ValueError("Supply the verified vertical Gallery and manual container native variants; do not guess.")
    return {kind: kind + "@" + next(iter(versions)) for kind, versions in found.items()}


def control(name, kind, **properties):
    return {"name": name, "kind": kind, "properties": properties}


def label(name, text, x, y, width=1280, height=45, size=18, **properties):
    return control(
        name, "Label", Text=text, X=str(x), Y=str(y), Width=str(width),
        Height=str(height), Size=str(size), **properties,
    )


def button(name, text, action, x, y, width=190, **properties):
    return control(
        name, "Classic/Button", Text=properties.pop("Text", json.dumps(text)), OnSelect=action,
        X=str(x), Y=str(y), Width=str(width), Height="42", **properties,
    )


def card(name, children, x, y, width, height, **properties):
    result = control(
        name, "GroupContainer", X=str(x), Y=str(y), Width=str(width), Height=str(height),
        Fill='ColorValue("#ffffff")', BorderColor='ColorValue("#dedede")',
        RadiusTopLeft="12", RadiusTopRight="12", RadiusBottomLeft="12", RadiusBottomRight="12",
        DropShadow="DropShadow.Light", **properties,
    )
    result["variant"] = CONTAINER_VARIANT
    result["children"] = children
    return result


def submission_formula():
    required = " || ".join(f"IsBlank(Trim(txtIntake{name}.Text))" for name, *_ in FIELDS)
    allowed = ", ".join(json.dumps(source) for source in SOURCES)
    payload = ", ".join(
        f"{key}: " + (
            f"Lower(Trim(txtIntake{name}.Text))" if name in ("Source", "People")
            else f"Trim(txtIntake{name}.Text)"
        ) for key, name in (
            ("sourceAgentId", "Source"), ("businessPurpose", "Purpose"),
            ("businessOutcome", "Outcome"),
            ("usageBoundary", "Boundary"), ("declaredDataAccess", "Data"),
            ("declaredAutonomy", "Autonomy"), ("declaredPeopleDecisions", "People"),
        )
    )
    return (
        "If(\n"
        " varSubmitting || varSubmissionUnconfirmed || !IsBlank(varSubmittedCase.Task), "
        'Notify("Do not resubmit this case. Wait for confirmation or open its case ID.", NotificationType.Error),\n'
        ' !Connection.Connected, Notify("No connection. No submission attempted.", NotificationType.Error),\n'
        f' {required}, Notify("Complete every field.", NotificationType.Error),\n'
        f' !(Lower(Trim(txtIntakeSource.Text)) in [{allowed}]), '
        'Notify("Select an existing in-scope lab source ID.", NotificationType.Error),\n'
        ' !(Lower(Trim(txtIntakePeople.Text)) in ["yes", "no", "unknown"]), '
        'Notify("People decisions must be yes, no or unknown.", NotificationType.Error),\n'
        " Set(varSubmitting, true);\n"
        " Set(varSubmissionId, Coalesce(varSubmissionId, GUID()));\n"
        " IfError(\n"
        "  Set(varSubmittedCase, Patch(Tasks, Defaults(Tasks), {\n"
        '   Subject: "Demo agent review | " & Text(varSubmissionId),\n'
        f'   Category: "{MARKER}", \'Sub-Category\': "Submitted",\n'
        f"   Description: JSON({{contractVersion: 1, {payload}}}, JSONFormat.Compact)\n"
        "  }));\n"
        '  If(IsBlank(varSubmittedCase.Task) || varSubmittedCase.Subject <> "Demo agent review | " & Text(varSubmissionId),\n'
        '   Error({Kind: ErrorKind.Validation, Message: "Server case ID and submission reference were not confirmed."})\n'
        "  );\n"
        "  Set(varSelectedCase, varSubmittedCase);\n"
        '  Notify("Intake recorded; a review decision is still pending.", NotificationType.Success);\n'
        "  Navigate(scrMySubmissions),\n"
        "  Set(varSubmissionUnconfirmed, true);\n"
        '  Notify("Submission was not confirmed. Do not retry; check submission " & Text(varSubmissionId) '
        '& ". " & FirstError.Message, NotificationType.Error)\n'
        " );\n"
        " Set(varSubmitting, false)\n"
        ")"
    )


def packet_formula(body, record="varSelectedCase",
                   unreadable="Case evidence could not be read. Inspect the native case; no review was retried.",
                   needs_intake=True):
    """Read intake, review and retained-failure contracts without showing raw JSON."""
    content = (
        '  With({intake: If(!IsBlank(Text(evidence.originalIntake)),\n'
        '   ParseJSON(Text(evidence.originalIntake)),\n'
        '   !IsBlank(Text(evidence.intake.contractVersion)), evidence.intake, evidence)},\n'
        '   If(Text(intake.contractVersion) <> "1",\n'
        '    "Intake unavailable: unsupported or missing contract version. Inspect the native case.",\n'
        f"    {body}\n"
        "   )\n"
        "  )\n"
    )
    return (
        f"IfError(With({{evidence: ParseJSON({record}.Description)}},\n"
        ' If(Text(evidence.contractVersion) <> "1",\n'
        '  "Case evidence unavailable: unsupported or missing contract version. Inspect the native case.",\n'
        + (content if needs_intake else body) + "\n"
        " )\n"
        f"), {json.dumps(unreadable)})"
    )


def timestamp_formula(value, missing):
    return (
        f"If(IsBlank(Text({value})), {json.dumps(missing)}, "
        f"IfError(Text(DateTimeValue(Text({value})), DateTimeFormat.ShortDateTime) "
        '& " (local time)", "Recorded timestamp could not be read; inspect native evidence."))'
    )


def case_evidence_formula(section="business"):
    sections = {
        "business": [
            '"BUSINESS REQUEST | Maker-provided"',
            *(
                f'"{title}" & Char(10) & Coalesce(Text(intake.{field}), "Not provided")'
                for title, field in (
                    ("Purpose", "businessPurpose"), ("Expected outcome", "businessOutcome"),
                    ("Success measure", "successMeasure"), ("Usage boundary", "usageBoundary"),
                )
            ),
        ],
        "declarations": [
            '"DECLARED BOUNDARIES | Not independently verified"',
            '"Data access: " & Coalesce(Text(intake.declaredDataAccess), "Not provided")',
            '"Autonomy: " & Coalesce(Text(intake.declaredAutonomy), "Not provided")',
            '"People decisions: " & Coalesce(Text(intake.declaredPeopleDecisions), "Not provided")',
            '"Maker declarations are not verified risk classification or security assurance."',
        ],
        "review": [
            '"RECORDED REVIEW STATUS | Workflow projection"',
            '"Task status: " & Coalesce(varSelectedCase.\'Sub-Category\', "Status unavailable")',
            '"Packet state: " & Coalesce(Text(evidence.workflow.state), "Not recorded")',
            '"Decision completed: " & ' + timestamp_formula(
                "evidence.workflow.completedAt", "Not recorded in this case",
            ),
            '"Workflow note: " & Coalesce(Text(evidence.workflow.reason), "No additional workflow note.")',
            '"Native Approvals is authoritative. Missing approval evidence does not prove that no approval exists."',
        ],
        "source": [
            '"SOURCE EVIDENCE | Stored native snapshot, not a live check"',
            '"Name: " & Coalesce(Text(evidence.sourceSnapshot.name), "Not captured in this case")',
            '"Source modified: " & ' + timestamp_formula(
                "evidence.sourceSnapshot.modifiedon", "Not captured in this case",
            ),
            '"Missing source evidence does not establish a source name, classification or security assurance."',
        ],
        "technical": [
            '"Case ID: " & Text(varSelectedCase.Task)',
            '"Submission reference: " & Substitute(varSelectedCase.Subject, "Demo agent review | ", "")',
            '"Maker source ID: " & Coalesce(Text(intake.sourceAgentId), "Not provided")',
            '"Snapshot source ID: " & Coalesce(Text(evidence.sourceSnapshot.botid), "Not captured")',
            '"Approval ID: " & Coalesce(Text(evidence.workflow.approvalId), "Not recorded in this case")',
            '"Flow run ID: " & Coalesce(Text(evidence.workflow.flowRunId), "Not recorded in this case")',
        ],
    }
    return (
        'If(IsBlank(varSelectedCase.Task), "Open a case from Submissions.",\n'
        + packet_formula(
            (" & Char(10) & Char(10) &\n" if section == "business" else
             " & Char(10) &\n").join(sections[section]),
            needs_intake=section not in ("review", "source"),
        ) + ")"
    )


def submissions_formula():
    columns = [
        ("UxPurpose", packet_formula('Coalesce(Text(intake.businessPurpose), "Purpose not provided")', "queueCase")),
        ("UxSourceName", packet_formula(
            'Coalesce(Text(evidence.sourceSnapshot.name), "Source snapshot not captured")', "queueCase",
            needs_intake=False)),
        ("UxSourceId", packet_formula('Coalesce(Text(intake.sourceAgentId), "")', "queueCase")),
        ("UxCaseId", "Text(queueCase.Task)"),
    ]
    annotated = (
        f"AddColumns({QUEUE} As queueCase, "
        + ", ".join(f"{name}, {formula}" for name, formula in columns) + ")"
    )
    return (
        "Sort(Search(Filter(" + annotated + ", "
        'IsBlank(varUxStatus) || varUxStatus = "All" || \'Sub-Category\' = varUxStatus), '
        "Trim(UxSubmissionsSearch.Text), Subject, UxPurpose, UxSourceName, UxSourceId, UxCaseId), "
        "'Created On', SortOrder.Descending)"
    )


def open_case_formula(record):
    # Opening an existing row also reconciles an unconfirmed submission; never replay it.
    return (
        f"Set(varSelectedCase, {record}); "
        'If(varSelectedCase.Subject = "Demo agent review | " & Text(varSubmissionId), '
        "Set(varSubmissionUnconfirmed, false); Set(varSubmittedCase, varSelectedCase)); "
        "Set(varUxTechnicalExpanded, false); Navigate(scrCaseEvidence)"
    )


def gallery_open_formula():
    return (
        "IfError(Refresh(Tasks); "
        f"With({{confirmed: LookUp({QUEUE}, Task = ThisItem.Task)}}, "
        'If(IsBlank(confirmed.Task), Notify("Case is no longer available in the demo scope.", NotificationType.Error), '
        + open_case_formula("confirmed") + ")), "
        'Notify("Case read failed. No submission was retried. " & FirstError.Message, NotificationType.Error))'
    )


def view_header(screen, title):
    prefix = "Ux" + screen.removeprefix("scr")
    controls = [
        label(prefix + "Heading", json.dumps(title), 40, 15, size=26),
        label(prefix + "Boundary",
              '"Private, single-operator demo. Native Approvals holds the decision; policy authority remains inactive."',
              40, 62, height=42, size=15),
    ]
    for index, (destination, nav_title) in enumerate(zip(
        SCREENS, ("Submit", "Submissions", "Board posture", "Case evidence"),
    )):
        controls.append(button(
            prefix + f"Nav{index}", nav_title, f"Navigate({destination})",
            40 + index * 205, 115,
        ))
    controls.append(button(
        prefix + "Refresh", "Refresh",
        'IfError(Refresh(Tasks), Notify("Queue refresh failed: " & FirstError.Message, NotificationType.Error))',
        1115, 115, width=205,
    ))
    return controls


def gallery_items_formula(items, columns):
    empty = (
        f"AddColumns(FirstN({QUEUE}, 0), "
        + ", ".join(f'{name}, ""' for name in columns) + ")"
    )
    return f"IfError({items}, {empty})"


def queue_gallery(name, items, y, height, exception=False):
    """Gallery schema is supplied only by the verified native sample."""
    action = gallery_open_formula()
    children = [
        label(name + "Purpose", "ThisItem.UxPurpose", 16, 8, 1000, 42, 18,
              Overflow="Overflow.Scroll", OnSelect="Select(Parent)"),
        label(name + "Status",
              '"Recorded status: " & Coalesce(ThisItem.\'Sub-Category\', "Status unavailable")',
              16, 52, 1000, 28, 14, OnSelect="Select(Parent)"),
        label(name + "Detail",
              (packet_formula(
                  'Coalesce(Text(evidence.workflow.reason), "No workflow reason recorded. Inspect the case evidence.")',
                  "ThisItem", needs_intake=False,
              ) if exception else
               'ThisItem.UxSourceName & " | Created " & Text(ThisItem.\'Created On\', DateTimeFormat.ShortDateTime)'),
              16, 84, 1000, 60 if exception else 32, 13,
              Overflow="Overflow.Scroll", OnSelect="Select(Parent)"),
        button(name + "Open", "Inspect case" if exception else "Open case", action, 1040, 20, 200),
    ]
    result = control(
        name, "Gallery", Items=gallery_items_formula(
            items, EXCEPTION_COLUMNS if exception else SUBMISSION_COLUMNS,
        ),
        OnSelect=action, X="40", Y=str(y), Width="1280", Height=str(height),
        TemplateSize="156" if exception else "128",
        TemplatePadding="6", ShowScrollbar="true", Fill='ColorValue("#ffffff")',
    )
    result["variant"] = GALLERY_VARIANT
    result["children"] = children
    return result


def view_property_patches(screens):
    """Only properties changed after the first native paste; never replace controls."""
    updates = []

    def visit(screen, controls):
        for item in controls:
            name, kind, props = item["name"], item["kind"], item["properties"]
            changed = {}
            if kind == "Gallery":
                changed = {
                    "Items": props["Items"],
                    "AccessibleLabel": json.dumps(
                        "Retained review exceptions. Use Inspect case to read the recorded failure."
                        if name == "UxBoardExceptions" else
                        "Demo submissions. Search or filter recorded status, then use Open case to inspect evidence."
                    ),
                    "TabIndex": "0",
                }
            elif kind == "Classic/Button" and name.startswith("UxBoardMetric"):
                # This native Classic/Button schema uses Text, not AccessibleLabel.
                changed = {
                    "FocusedBorderColor": 'ColorValue("#242424")',
                    "HoverColor": 'ColorValue("#242424")',
                    "HoverFill": 'ColorValue("#f5f5f5")',
                    "PressedColor": 'ColorValue("#ffffff")',
                    "PressedFill": 'ColorValue("#b11f4b")',
                }
            elif kind == "Label":
                changed = {"TabIndex": "-1"}
                if screen == "scrCaseEvidence" and props.get("Overflow") == "Overflow.Scroll":
                    changed.update({"TabIndex": "0", "FocusedBorderThickness": "2"})
                if name in ("UxCaseReview", "UxCaseSource"):
                    changed["Text"] = props["Text"]
                if name in ("UxSubmissionsState", "UxBoardExceptionsState"):
                    changed["Live"] = "Live.Polite"
            if changed:
                updates.append({"screen": screen, "control": name, "properties": changed})
            visit(screen, item.get("children", []))

    for screen, controls in screens.items():
        if screen != "scrMakerIntake":
            visit(screen, controls)
    return updates


def build_view_screens():
    screens = {screen: view_header(screen, title)
               for screen, title in SCREENS.items() if screen != "scrMakerIntake"}
    submissions = screens["scrMySubmissions"]
    submissions.append(control(
        "UxSubmissionsSearch", "Classic/TextInput", Default='""',
        AccessibleLabel='"Search purpose, source, case or submission reference"',
        HintText='"Search purpose, source, case or submission reference..."',
        X="40", Y="178", Width="1280", Height="44",
    ))
    statuses = ("All", "Submitted", "Approval pending", "Approve", "Reject", "Needs attention")
    for index, status in enumerate(statuses):
        submissions.append(button(
            f"UxSubmissionsFilter{index}", status,
            f"Set(varUxStatus, {json.dumps(status)})",
            40 + index * 214, 235, 204,
            Fill=f'If(Coalesce(varUxStatus, "All") = {json.dumps(status)}, ColorValue("#b11f4b"), ColorValue("#5c5c5c"))',
        ))
    items = submissions_formula()
    submissions.append(label(
        "UxSubmissionsState",
        f'IfError(If(IsEmpty({items}), "No matching cases. Clear search or choose All statuses.", '
        f'Text(CountRows({items})) & " matching demo cases"), '
        '"Queue read failed. Refresh or ask the operator to inspect the connection. " & FirstError.Message)',
        40, 287, height=40, size=15,
    ))
    submissions.append(queue_gallery("UxSubmissionsGallery", items, 338, 300))
    submissions.append(button(
        "UxSubmissionsClear", "Clear filters",
        'Reset(UxSubmissionsSearch); Set(varUxStatus, "All")', 40, 660, 240,
    ))
    submissions.append(button(
        "UxSubmissionsNew", "New submission",
        "If(varSubmitting || varSubmissionUnconfirmed, "
        'Notify("Wait for the current submission or reconcile it by opening the matching case before starting another.", NotificationType.Error), '
        "Set(varSubmittedCase, Blank()); Set(varSubmissionId, Blank()); "
        + "; ".join(f"Reset(txtIntake{name})" for name, *_ in FIELDS)
        + "; Navigate(scrMakerIntake))",
        310, 660, 280,
        DisplayMode="If(varSubmitting || varSubmissionUnconfirmed, DisplayMode.Disabled, DisplayMode.Edit)",
    ))

    board = screens["scrBoardPosture"]
    for index, (title, status) in enumerate((
        ("Demo cases", "All"), ("Projected Approve", "Approve"),
        ("Approval pending", "Approval pending"), ("Needs attention", "Needs attention"),
    )):
        source = QUEUE if status == "All" else f"Filter({QUEUE}, 'Sub-Category' = {json.dumps(status)})"
        metric = button(
            f"UxBoardMetric{index}", title,
            f"Set(varUxStatus, {json.dumps(status)}); Reset(UxSubmissionsSearch); Navigate(scrMySubmissions)",
            40 + index * 325, 182, 305,
        )
        metric["properties"].update({
            "Text": f'{json.dumps(title)} & Char(10) & IfError(Text(CountRows({source})), "Read error")',
            "Height": "94",
        })
        metric["properties"].update({
            "X": "8", "Y": "8", "Width": "289", "Height": "78",
            "Fill": 'ColorValue("#ffffff")', "Color": 'ColorValue("#242424")',
        })
        board.append(card(f"UxBoardMetricCard{index}", [metric],
                          40 + index * 325, 182, 305, 94))
    board.append(label(
        "UxBoardExceptionsHeading", '"Exceptions requiring attention | Retained evidence, not hidden failures"',
        40, 295, height=38, size=20,
    ))
    # Board exceptions must not inherit the submissions search/status filters.
    exceptions = (
        f"AddColumns(Filter({QUEUE}, 'Sub-Category' = \"Needs attention\") As queueCase, "
        "UxPurpose, " + packet_formula(
            'Coalesce(Text(intake.businessPurpose), "Purpose not provided")', "queueCase",
        ) + ")"
    )
    board.append(label(
        "UxBoardExceptionsState",
        f'IfError(If(IsEmpty({exceptions}), "No retained exceptions in this demo queue.", '
        '"Open a case to inspect its recorded workflow note; do not recreate an approval to hide a failure."), '
        '"Exception queue read failed. " & FirstError.Message)',
        40, 340, height=48, size=15,
    ))
    board.append(queue_gallery("UxBoardExceptions", exceptions, 395, 230, exception=True))
    board.append(label(
        "UxBoardCaveats",
        '"Counts describe this small demo queue, not enterprise coverage. Task status is a workflow projection, '
        'not approval authority. Review approval does not publish an agent. Maker declarations do not establish '
        'risk or security assurance. One account performs the demo roles; independent approval is not established."',
        40, 644, height=86, size=14,
    ))

    evidence = screens["scrCaseEvidence"]
    for name, section, x, y, width, height, size in (
        ("UxCaseBusiness", "business", 40, 180, 700, 300, 17),
        ("UxCaseDeclarations", "declarations", 40, 494, 700, 145, 15),
        ("UxCaseReview", "review", 770, 180, 550, 210, 15),
        ("UxCaseSource", "source", 770, 400, 550, 110, 14),
        ("UxCaseTechnical", "technical", 770, 565, 550, 85, 13),
    ):
        content = label(
            name, case_evidence_formula(section), 14, 8, width - 28, height - 16, size,
            Overflow="Overflow.Scroll",
            VerticalAlign="VerticalAlign.Top",
        )
        evidence.append(card(
            name + "Card", [content], x, y, width, height,
            **({"Visible": "Coalesce(varUxTechnicalExpanded, false)"} if section == "technical" else {}),
        ))
    evidence.append(button(
        "UxCaseTechnicalToggle", "Technical references",
        "Set(varUxTechnicalExpanded, !Coalesce(varUxTechnicalExpanded, false))",
        770, 520, 550,
        Text='If(Coalesce(varUxTechnicalExpanded, false), "Hide technical references", "Show technical references")',
    ))
    evidence.append(button(
        "UxCaseNativeReview", "Open native Approvals",
        f'Launch("https://make.powerautomate.com/environments/{ENVIRONMENT}/approvals/received")',
        40, 680, 330,
    ))
    evidence.append(button(
        "UxCaseRefresh", "Refresh this case",
        'IfError(Refresh(Tasks); If(!IsBlank(varSelectedCase.Task), '
        f"Set(varSelectedCase, LookUp({QUEUE}, Task = varSelectedCase.Task))), "
        'Notify("Case refresh failed: " & FirstError.Message, NotificationType.Error))',
        410, 680, 280,
    ))
    evidence.append(label(
        "UxCaseNoReplay", '"Inspect retained failures in the native run and Approvals. Do not retry approval creation."',
        730, 680, 590, 45, 13,
    ))
    def apply_updates(controls, updates):
        for item in controls:
            item["properties"].update(updates.get(item["name"], {}))
            apply_updates(item.get("children", []), updates)

    for screen in screens:
        apply_updates(screens[screen], {
            entry["control"]: entry["properties"]
            for entry in view_property_patches({screen: screens[screen]})
        })
    return screens


def build_screens():
    screens = {}
    for screen, title in SCREENS.items():
        prefix = screen.removeprefix("scr")
        controls = [
            label(f"lbl{prefix}Heading", json.dumps(title), 40, 15, size=26),
            label(
                f"lbl{prefix}Boundary",
                '"Single-operator demo. Native review does not publish an agent or activate policy authority."',
                40, 62, height=42, size=16,
            ),
        ]
        nav_titles = ("Submit", "Submissions", "Board posture", "Case evidence")
        for index, (destination, nav_title) in enumerate(zip(SCREENS, nav_titles)):
            controls.append(button(
                f"btn{prefix}Nav{index}", nav_title, f"Navigate({destination})",
                40 + index * 205, 115,
            ))
        controls.append(button(
            f"btn{prefix}Refresh", "Refresh",
            'IfError(Refresh(Tasks), Notify("Queue refresh failed: " & FirstError.Message, NotificationType.Error))',
            1115, 115, width=205,
        ))
        screens[screen] = controls

    intake = screens["scrMakerIntake"]
    for index, (name, title, maximum, default, multiline) in enumerate(FIELDS):
        x, y = 40 + (index % 2) * 660, 180 + (index // 2) * 115
        intake.append(label(f"lblIntake{name}", json.dumps(title), x, y, 620, 30, 16))
        intake.append(control(
            f"txtIntake{name}", "Classic/TextInput",
            Default=json.dumps(default), AccessibleLabel=json.dumps(title),
            MaxLength=str(maximum), Mode="TextMode.MultiLine" if multiline else "TextMode.SingleLine",
            X=str(x), Y=str(y + 32), Width="620", Height="70",
        ))
    intake.append(button(
        "btnIntakeSubmit", "Submit for native review", submission_formula(), 40, 680, 330,
        DisplayMode=(
            "If(varSubmitting || varSubmissionUnconfirmed || !IsBlank(varSubmittedCase.Task), "
            "DisplayMode.Disabled, DisplayMode.Edit)"
        ),
    ))
    intake.append(label(
        "lblIntakeSubmissionId",
        'If(IsBlank(varSubmissionId), "", "Submission ID: " & Text(varSubmissionId))',
        400, 680, 920, 60, 16,
    ))

    screens.update(build_view_screens())
    return screens


def render_controls(controls, types, indent=0):
    lines = []
    for item in controls:
        lines += [f"- {item['name']}:", f"    Control: {types[item['kind']]}"]
        if "variant" in item:
            lines.append(f"    Variant: {item['variant']}")
        lines.append("    Properties:")
        for name, formula in item["properties"].items():
            lines.append(f"      {name}: |-")
            lines.extend("        " + line for line in ("=" + formula).splitlines())
        if item.get("children"):
            lines.append("    Children:")
            lines.append(render_controls(item["children"], types, 6).rstrip("\n"))
    return "\n".join(" " * indent + line for line in lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native-app", type=Path, required=True)
    parser.add_argument("--native-gallery-source", type=Path,
                        help="Optional Studio-exported Gallery .pa.yaml sample, not a generated app ZIP")
    parser.add_argument("--views-only", action="store_true",
                        help="Replace children on the three existing view screens; leave intake untouched")
    parser.add_argument("--output-directory", type=Path, required=True)
    args = parser.parse_args()
    types = native_control_types(args.native_app, args.native_gallery_source)
    if args.output_directory.exists():
        raise FileExistsError("Use a fresh output directory; preserve previous generated evidence")
    args.output_directory.mkdir(parents=True)
    screens = build_view_screens() if args.views_only else build_screens()
    for name, controls in screens.items():
        (args.output_directory / f"{name}.controls.pa.yaml").write_text(
            render_controls(controls, types), encoding="utf-8",
        )
    manifest = {
        "tenant_id": TENANT, "environment_id": ENVIRONMENT, "app_id": APP_ID,
        "native_sample_sha256": hashlib.sha256(args.native_app.read_bytes()).hexdigest(),
        "native_control_types": types, "task_marker": MARKER,
        "runtime_proved": False, "publication_authorized": False,
        "boundary": "Studio control paste only; no msapp edits, protected authority writes or native approval decisions.",
        "application_plan": {
            "mode": "existing-screen-child-replacement",
            "preserve": ["existing app", "four existing screens", "Tasks data source",
                         "scrMakerIntake controls and behavior"],
            "screens": list(screens),
            "steps": [
                "Save an untouched app copy before Studio editing.",
                "For each view screen, remove its old view children in Studio, not the screen or data source.",
                "Paste that screen's controls.pa.yaml through supported Studio code paste.",
                "Do not paste maker intake when applying a views-only update.",
                "Resolve Studio formula/schema errors before saving; do not publish from this generator.",
                "Preview search/status/empty/error states, both existing case packets, refresh and native Approvals navigation; do not submit or recreate approval.",
            ],
        },
    }
    if args.native_gallery_source:
        manifest["native_gallery_source_sha256"] = hashlib.sha256(
            args.native_gallery_source.read_bytes(),
        ).hexdigest()
    (args.output_directory / "manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8",
    )
    patches = view_property_patches(screens)
    (args.output_directory / "property-patches.json").write_text(
        json.dumps({
            "format": "power-apps-native-property-patches.v1",
            "boundary": "Update only these properties on existing view controls; preserve maker, records and flow.",
            "patches": [
                {**entry, "properties": {
                    name: "=" + formula for name, formula in entry["properties"].items()
                }} for entry in patches
            ],
        }, indent=2) + "\n", encoding="utf-8",
    )
    print(f"Prepared {len(screens)} control sets for supported Studio validation; no cloud writes.")


if __name__ == "__main__":
    main()
