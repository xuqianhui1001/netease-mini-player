"""Exercise the public Markdown gate without touching the caller's checkout."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class DocsTest(unittest.TestCase):
    def test_gate_list_uses_dispatch_from_any_directory(self):
        tools = Path(__file__).resolve().parent
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "tools"
            folder.mkdir()
            gate = folder / "ci-gates.sh"
            source = (tools / gate.name).read_text()
            gate.write_text(source.replace('case "$sub" in', 'case "$sub" in\n  sample|s) : ;;'))
            output = subprocess.check_output(["bash", gate.name, "list"], cwd=folder, text=True)
            self.assertIn("sample", output.split())

    def test_public_links_and_optional_index(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
            subprocess.run(["git", "init", "-q"], cwd=root, env=env, check=True)
            (root / "tools").mkdir()
            script = root / "tools/check-docs.sh"
            shutil.copyfile(Path(__file__).with_name(script.name), script)
            (root / ".gitignore").write_text("/AGENTS.md\n/docs/local.md\n")
            (root / "AGENTS.md").write_text("[local only](missing.md)")
            docs = root / "docs"
            docs.mkdir()
            (docs / "local.md").write_text("[local only](missing.md)")
            index = docs / "README.md"
            index.write_text("# Docs\n")
            subprocess.run(["git", "add", "."], cwd=root, env=env, check=True)
            page = docs / "new page.md"
            page.write_text("# New page\n[Back](README.md#docs)")

            def check(*args, expected=0):
                result = subprocess.run(["bash", script, *args], cwd=root, env=env,
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
                return result.stdout

            self.assertNotIn("new%20page.md", check())
            self.assertIn("(new%20page.md) | New page |", check("--fix-index"))
            self.assertEqual(index.read_text(), "# Docs\n")
            index.write_text("[New](new%20page.md)")
            self.assertNotIn("new%20page.md", check("--fix-index"))
            for target in ("missing.md", "../AGENTS.md", "local.md"):
                page.write_text(f"[Broken]({target})")
                self.assertIn(f"docs/new page.md -> {target}", check(expected=1))


if __name__ == "__main__":
    unittest.main()
