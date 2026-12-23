"""python3 test/check_catalog_test.py: scripts/check_catalog.py against small fixture marketplaces."""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "check_catalog.py"


class CheckCatalog(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.put(".claude-plugin/marketplace.json",
                 json.dumps({"plugins": [{"name": "a", "source": "./plugins/a", "description": "Does a."}]}))
        self.manifest()
        self.put("plugins/a/CHANGELOG.md", "# Changelog\n\n## [1.2.0] - 2026-01-01\n\n## [1.1.0] - 2025-01-01\n")
        self.put("plugins/a/skills/one/SKILL.md", '---\nname: one\ndescription: "The one: use it."\n---\nBody\n')

    def put(self, path, text):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")

    def manifest(self, **changes):
        self.put("plugins/a/.claude-plugin/plugin.json",
                 json.dumps({"name": "a", "description": "Does a.", "version": "1.2.0", **changes}))

    def expect(self, code, text):
        run = subprocess.run([sys.executable, str(SCRIPT), str(self.root)], capture_output=True, text=True)
        self.assertEqual(run.returncode, code, run.stdout + run.stderr)
        self.assertIn(text, run.stdout + run.stderr)

    def test_clean(self):
        self.expect(0, "OK: 1 plugins, 1 skill")

    def test_unquoted_colon_in_description(self):
        self.put("plugins/a/skills/one/SKILL.md", "---\nname: one\ndescription: The one: use it.\n---\n")
        self.expect(1, "not valid YAML")

    def test_command_frontmatter(self):
        self.put("plugins/a/commands/go.md", "---\ndescription: Go.\nargument-hint: [--x] <idea>\n---\n")
        self.expect(1, "commands/go.md: frontmatter is not valid YAML")

    def test_skill_name_must_match_folder(self):
        self.put("plugins/a/skills/one/SKILL.md", "---\nname: two\ndescription: Two.\n---\n")
        self.expect(1, "must match its folder")

    def test_missing_description(self):
        self.put("plugins/a/agents/x.md", "---\nname: x\n---\n")
        self.expect(1, "no description")

    def test_description_drift(self):
        self.manifest(description="Does b.")
        self.expect(1, "catalog description differs")

    def test_version_without_changelog_entry(self):
        self.manifest(version="1.3.0")
        self.expect(1, "newest CHANGELOG entry is 1.2.0")

    def test_unlisted_plugin(self):
        (self.root / "plugins/b").mkdir()
        self.expect(1, "plugins/b is not in the catalog")

    def test_unreadable_catalog_is_not_clean(self):
        self.put(".claude-plugin/marketplace.json", "{")
        self.expect(2, "could not run")


if __name__ == "__main__":
    unittest.main()
