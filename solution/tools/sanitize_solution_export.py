"""Turn a raw unmanaged solution export into the kit's sanitized source form.

Maintainers only. This runs offline on a solution .zip (or its unzipped
folder) that was exported from a lab environment. It:

1. copies the export and unpacks each canvas app (.msapp) into a
   ``<name>.msapp.src`` folder so it can be reviewed and personalised as text;
2. replaces every real value listed in one or more private map files with the
   kit's public example placeholders (GUIDs with and without hyphens, any case);
3. points selected flow values at solution environment variables
   (see ``solution/environment-variables.json``) and adds those variable
   definitions to the solution;
4. fails if any real value from the maps, or an unexpected e-mail address,
   tenant domain or Dataverse URL, is still present.

Map files are JSON objects with ``guids`` and ``strings`` lists of
``[real, placeholder]`` pairs. They contain real tenant data: keep them outside
the repository. When a real value appears in more than one map, the later map
wins.

No network access and no cloud calls.
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import sys
import tempfile
import zipfile
from pathlib import Path
from xml.sax.saxutils import escape, quoteattr

GUID = re.compile(r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")
TENANT_HOST = re.compile(r"\b([a-z0-9-]+)\.(?:onmicrosoft\.com|sharepoint\.com)\b", re.I)
DATAVERSE_HOST = re.compile(r"https://([a-z0-9-]+)\.crm[0-9]*\.dynamics\.com", re.I)
ALLOWED_TENANT_PREFIXES = {"exampletenant", "contoso"}
ALLOWED_DATAVERSE_PREFIXES = {"example-org"}
ALLOWED_EMAIL_DOMAINS = {"exampletenant.onmicrosoft.com", "contoso.com", "example.com"}
SKIP_FLOW_KEYS = {"schema", "metadata", "connectionReferences", "$connections", "$authentication"}
BINARY_SUFFIXES = {".png", ".jpg", ".jpeg", ".gif", ".ico", ".dll", ".zip", ".msapp", ".pdf"}


class SanitizeError(Exception):
    pass


def load_pairs(map_paths: list[Path]) -> dict[str, str]:
    pairs: dict[str, str] = {}
    for path in map_paths:
        data = json.loads(path.read_text(encoding="utf-8-sig"))
        for section in ("guids", "strings"):
            for real, placeholder in data.get(section, []):
                if not real or real == placeholder:
                    continue
                pairs[real.lower()] = placeholder
                if GUID.match(real):
                    pairs[real.replace("-", "").lower()] = placeholder.replace("-", "")
    return pairs


def build_replacer(pairs: dict[str, str]):
    if not pairs:
        return lambda text: text
    keys = sorted(pairs, key=len, reverse=True)
    pattern = re.compile("|".join(re.escape(k) for k in keys), re.I)

    def replace(text: str) -> str:
        def one(match: re.Match) -> str:
            found = match.group(0)
            new = pairs[found.lower()]
            if re.search(r"[A-F]", found) and not re.search(r"[a-f]", found):
                return new.upper()
            return new

        return pattern.sub(one, text)

    return replace


def read_text(path: Path) -> tuple[str, bool] | None:
    if path.suffix.lower() in BINARY_SUFFIXES:
        return None
    raw = path.read_bytes()
    bom = raw.startswith(b"\xef\xbb\xbf")
    try:
        return raw.decode("utf-8-sig"), bom
    except UnicodeDecodeError:
        return None


def write_text(path: Path, text: str, bom: bool) -> None:
    path.write_bytes((b"\xef\xbb\xbf" if bom else b"") + text.encode("utf-8"))


def unpack_canvas_apps(root: Path) -> list[str]:
    unpacked = []
    for msapp in sorted(root.rglob("*.msapp")):
        target = msapp.with_name(msapp.name + ".src")
        with zipfile.ZipFile(msapp) as archive:
            for entry in archive.infolist():
                if entry.is_dir():
                    continue
                relative = Path(*re.split(r"[\\/]", entry.filename))
                if relative.is_absolute() or ".." in relative.parts:
                    raise SanitizeError(f"Unsafe path in {msapp.name}: {entry.filename}")
                destination = target / relative
                destination.parent.mkdir(parents=True, exist_ok=True)
                destination.write_bytes(archive.read(entry))
        msapp.unlink()
        unpacked.append(str(target.relative_to(root)))
    return unpacked


def replace_everywhere(root: Path, replace) -> int:
    changed = 0
    for path in sorted(p for p in root.rglob("*") if p.is_file()):
        loaded = read_text(path)
        if loaded is not None:
            text, bom = loaded
            new = replace(text)
            if new != text:
                write_text(path, new, bom)
                changed += 1
    # Rename deepest paths first so parent renames do not invalidate children.
    for path in sorted(root.rglob("*"), key=lambda p: len(p.parts), reverse=True):
        new_name = replace(path.name)
        if new_name != path.name:
            path.rename(path.with_name(new_name))
    return changed


def parameter_name(schema_name: str) -> str:
    return f"{schema_name} ({schema_name})"


def inject_flow_parameters(definition_root: dict, variables: list[dict]) -> set[str]:
    """Point exact example values in a flow at environment variable parameters."""
    used: set[str] = set()
    by_value = {v["value"].lower(): v for v in variables}
    if not by_value:
        return used
    literal = re.compile("'(" + "|".join(re.escape(k) for k in by_value) + ")'", re.I)
    plain = re.compile("|".join(re.escape(k) for k in sorted(by_value, key=len, reverse=True)), re.I)

    def ref(variable: dict) -> str:
        used.add(variable["schemaName"])
        return f"parameters('{parameter_name(variable['schemaName'])}')"

    def convert(value: str) -> str:
        lowered = value.lower()
        if lowered in by_value:
            return "@" + ref(by_value[lowered])
        if value.startswith("@") and not value.startswith("@{"):
            return literal.sub(lambda m: ref(by_value[m.group(1).lower()]), value)
        if plain.search(value) and "@{" not in value and not value.startswith("@"):
            return plain.sub(lambda m: "@{" + ref(by_value[m.group(0).lower()]) + "}", value)
        return value

    def walk(node):
        if isinstance(node, dict):
            for key, child in list(node.items()):
                if key in SKIP_FLOW_KEYS:
                    continue
                if isinstance(child, str):
                    node[key] = convert(child)
                else:
                    walk(child)
        elif isinstance(node, list):
            for index, child in enumerate(node):
                if isinstance(child, str):
                    node[index] = convert(child)
                else:
                    walk(child)

    definition = definition_root["properties"]["definition"]
    for section in ("triggers", "actions"):
        walk(definition.get(section, {}))
    parameters = definition.setdefault("parameters", {})
    for variable in variables:
        if variable["schemaName"] in used:
            parameters[parameter_name(variable["schemaName"])] = {
                "defaultValue": variable["value"],
                "type": "String",
                "metadata": {"schemaName": variable["schemaName"], "description": variable["description"]},
            }
    return used


def environment_variable_xml(variable: dict) -> str:
    name = quoteattr(variable["displayName"])
    description = quoteattr(variable["description"])
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        f'<environmentvariabledefinition schemaname={quoteattr(variable["schemaName"])}>\n'
        f'  <defaultvalue>{escape(variable["value"])}</defaultvalue>\n'
        f'  <description default={description}>\n'
        f'    <label description={description} languagecode="1033" />\n'
        "  </description>\n"
        f"  <displayname default={name}>\n"
        f'    <label description={name} languagecode="1033" />\n'
        "  </displayname>\n"
        "  <introducedversion>1.0.0.0</introducedversion>\n"
        "  <iscustomizable>1</iscustomizable>\n"
        "  <isrequired>0</isrequired>\n"
        "  <secretstore>0</secretstore>\n"
        "  <type>100000000</type>\n"
        "</environmentvariabledefinition>\n"
    )


def add_environment_variables(root: Path, variables: list[dict]) -> list[str]:
    used: set[str] = set()
    for flow in sorted((root / "Workflows").glob("*.json")):
        loaded = read_text(flow)
        if loaded is None:
            continue
        text, bom = loaded
        data = json.loads(text)
        flow_used = inject_flow_parameters(data, variables)
        if flow_used:
            write_text(flow, json.dumps(data, indent=2, ensure_ascii=False) + "\n", bom)
            used |= flow_used
    if not used:
        return []
    solution_xml = root / "solution.xml"
    loaded = read_text(solution_xml)
    if loaded is None:
        raise SanitizeError("solution.xml is missing or not UTF-8.")
    text, bom = loaded
    rows = []
    for variable in variables:
        if variable["schemaName"] not in used:
            continue
        folder = root / "environmentvariabledefinitions" / variable["schemaName"]
        folder.mkdir(parents=True, exist_ok=True)
        write_text(folder / "environmentvariabledefinition.xml", environment_variable_xml(variable), False)
        row = f'<RootComponent type="380" schemaName="{variable["schemaName"]}" behavior="0" />'
        if row not in text:
            rows.append(row)
    if rows:
        if "</RootComponents>" not in text:
            raise SanitizeError("solution.xml has no RootComponents element.")
        indent = "\n      "
        text = text.replace("</RootComponents>", "  " + indent.join(rows) + "\n    </RootComponents>", 1)
        write_text(solution_xml, text, bom)
    return sorted(used)


def find_leaks(root: Path, pairs: dict[str, str]) -> list[str]:
    real = sorted(pairs, key=len, reverse=True)
    real_pattern = re.compile("|".join(re.escape(k) for k in real), re.I) if real else None
    leaks = []
    for path in sorted(p for p in root.rglob("*") if p.is_file()):
        relative = str(path.relative_to(root))
        if real_pattern and real_pattern.search(relative):
            leaks.append(f"{relative}: real value in path")
        loaded = read_text(path)
        if loaded is None:
            if real_pattern and real_pattern.search(path.read_bytes().decode("latin-1")):
                leaks.append(f"{relative}: real value in binary file")
            continue
        text = loaded[0]
        if real_pattern and real_pattern.search(text):
            leaks.append(f"{relative}: real value from map")
        for email in EMAIL.findall(text):
            if email.split("@", 1)[1].lower() not in ALLOWED_EMAIL_DOMAINS:
                leaks.append(f"{relative}: e-mail address with unexpected domain")
        for prefix in TENANT_HOST.findall(text):
            if prefix.lower() not in ALLOWED_TENANT_PREFIXES:
                leaks.append(f"{relative}: unexpected tenant domain")
        for prefix in DATAVERSE_HOST.findall(text):
            if prefix.lower() not in ALLOWED_DATAVERSE_PREFIXES:
                leaks.append(f"{relative}: unexpected Dataverse URL")
    return sorted(set(leaks))


def load_variables(spec_path: Path, template_path: Path) -> list[dict]:
    spec = json.loads(spec_path.read_text(encoding="utf-8-sig"))
    template = json.loads(template_path.read_text(encoding="utf-8-sig"))["values"]
    variables = []
    for item in spec["variables"]:
        key = item["configKey"]
        if key not in template:
            raise SanitizeError(f"{item['schemaName']}: configKey {key} is not in the template.")
        variables.append({**item, "value": template[key]["example"]})
    return variables


def sanitize(export: Path, output: Path, map_paths: list[Path], spec_path: Path, template_path: Path,
             force: bool = False) -> dict:
    if output.exists():
        if not force:
            raise SanitizeError(f"Output already exists: {output} (use --force to replace it).")
        shutil.rmtree(output)
    pairs = load_pairs(map_paths)
    output.mkdir(parents=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as work:
        staging = Path(work) / "export"
        if export.is_file():
            with zipfile.ZipFile(export) as archive:
                archive.extractall(staging)
        else:
            shutil.copytree(export, staging)
        canvas = unpack_canvas_apps(staging)
        changed = replace_everywhere(staging, build_replacer(pairs))
        variables = add_environment_variables(staging, load_variables(spec_path, template_path))
        leaks = find_leaks(staging, pairs)
        if leaks:
            shutil.rmtree(output)
            raise SanitizeError("Real values remain after sanitizing:\n  " + "\n  ".join(leaks))
        for child in staging.iterdir():
            shutil.move(str(child), output / child.name)
    return {"canvasApps": canvas, "filesChanged": changed, "environmentVariables": variables}


def main(argv: list[str] | None = None) -> int:
    root = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--export", required=True, type=Path, help="Raw solution .zip or unzipped folder.")
    parser.add_argument("--output", required=True, type=Path, help="Destination, e.g. solution/src/<UniqueName>.")
    parser.add_argument("--map", required=True, type=Path, action="append", help="Private real->placeholder map.")
    parser.add_argument("--variables", type=Path, default=root / "solution" / "environment-variables.json")
    parser.add_argument("--template", type=Path, default=root / "config" / "environment.template.json")
    parser.add_argument("--force", action="store_true", help="Replace an existing output folder.")
    args = parser.parse_args(argv)
    try:
        result = sanitize(args.export, args.output, args.map, args.variables, args.template, args.force)
    except SanitizeError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
