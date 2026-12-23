#!/usr/bin/env python3
"""Check the marketplace catalog, the plugin manifests and all skill, agent and command frontmatter.

    python3 scripts/check_catalog.py [repo root]

Fails when frontmatter is not valid YAML, a skill's name differs from its folder, a description is
missing, a catalog description differs from its plugin.json, a version differs from the newest
CHANGELOG entry, or a plugin folder is not in the catalog.

Needs PyYAML. Exit 0 = clean, 1 = problems found (one per line), 2 = the check could not run.
"""
import json
import re
import sys
from pathlib import Path

try:
    import yaml
except ImportError:
    print("check_catalog: PyYAML is required (pip install pyyaml)", file=sys.stderr)
    sys.exit(2)

VERSION_HEADING = re.compile(r"^## \[?v?(\d+\.\d+\.\d+)", re.M)
FRONTMATTER = re.compile(r"\A---\n(.*?)\n---[ \t]*(?:\n|\Z)", re.S)


def frontmatter_problem(path):
    match = FRONTMATTER.match(path.read_text(encoding="utf-8"))
    if not match:
        return "frontmatter must open and close with a --- line"
    try:
        data = yaml.safe_load(match.group(1))
    except yaml.YAMLError as err:
        return "frontmatter is not valid YAML: " + str(err).splitlines()[0]
    if not isinstance(data, dict):
        return "frontmatter is not a YAML mapping"
    description = data.get("description")
    if not isinstance(description, str) or not description.strip():
        return "no description"
    if path.name == "SKILL.md" and data.get("name") != path.parent.name:
        return f"name {data.get('name')!r} must match its folder {path.parent.name!r}"
    return None


def plugin_problems(root, entry):
    name, folder = entry["name"], root / entry["source"]
    manifest_path = folder / ".claude-plugin" / "plugin.json"
    if not manifest_path.is_file():
        return [f"{name}: {manifest_path.relative_to(root)} is missing"]
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    problems = []
    if manifest.get("name") != name:
        problems.append(f"{name}: plugin.json is named {manifest.get('name')!r}")
    if manifest.get("description") != entry.get("description"):
        problems.append(f"{name}: catalog description differs from plugin.json (copy it verbatim)")
    changelog = folder / "CHANGELOG.md"
    newest = VERSION_HEADING.search(changelog.read_text(encoding="utf-8")) if changelog.is_file() else None
    if not newest:
        problems.append(f"{name}: CHANGELOG.md is missing or has no version heading")
    elif newest.group(1) != manifest.get("version"):
        problems.append(f"{name}: plugin.json says {manifest.get('version')}, newest CHANGELOG entry is {newest.group(1)}")
    return problems


def check(root):
    catalog = json.loads((root / ".claude-plugin" / "marketplace.json").read_text(encoding="utf-8"))
    local = [entry for entry in catalog["plugins"] if isinstance(entry["source"], str)]
    problems = [p for entry in local for p in plugin_problems(root, entry)]
    listed = {(root / entry["source"]).resolve() for entry in local}
    problems += [f"{d.relative_to(root)} is not in the catalog"
                 for d in sorted((root / "plugins").iterdir()) if d.is_dir() and d.resolve() not in listed]
    files = [f for pattern in ("skills/*/SKILL.md", "agents/*.md", "commands/*.md")
             for f in sorted((root / "plugins").glob("*/" + pattern))]
    if not files:
        problems.append("no skills, agents or commands found under plugins/")
    for path in files:
        problem = frontmatter_problem(path)
        if problem:
            problems.append(f"{path.relative_to(root)}: {problem}")
    return problems, len(local), len(files)


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent)
    try:
        problems, plugins, files = check(root)
    except (OSError, ValueError, KeyError, TypeError) as err:
        print(f"check_catalog: could not run: {err!r}", file=sys.stderr)
        return 2
    for problem in problems:
        print("FAIL:", problem)
    if problems:
        return 1
    print(f"OK: {plugins} plugins, {files} skill, agent and command files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
