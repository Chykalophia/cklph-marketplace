#!/usr/bin/env python3
"""Outcome tests for the local brands directory.

Client brand files live outside the skill, so a plugin update (which replaces
the skill folder) cannot delete them. brand-tokens.py searches, in order:

    $CKLPH_DIAGRAM_BRANDS                       when set (must be a directory)
    ${XDG_CONFIG_HOME:-~/.config}/cklph-diagram/brands   when it exists
    the bundled references/brands               always

Each case builds a throwaway HOME, runs the real CLIs, and checks the exit code
and output. The refusals matter most: a brand defined twice, or an override
that points nowhere, must stop the run rather than pick a file by search order.

install.sh is tested here too, for what it does with those files: a bundle never
carries them, and an uninstall never deletes the only copy.

Every case sets HOME, XDG_CONFIG_HOME and CKLPH_DIAGRAM_BRANDS itself, so the
result is the same in CI and on a machine that has real client brands.

    python3 scripts/test-brands-dir.py
"""

from __future__ import annotations

import importlib.util
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SKILL = REPO / "skills/diagram"
TOKENS = SKILL / "scripts/brand-tokens.py"
LINT = SKILL / "scripts/lint-a11y.py"
BUNDLED = SKILL / "references/brands"
TEMPLATE_HTML = SKILL / "assets/template.html"

failures: list[str] = []


def run(script: Path, *args: str, env: dict[str, str], cwd: Path | None = None) -> subprocess.CompletedProcess:
    full = {k: v for k, v in os.environ.items()
            if k not in {"HOME", "XDG_CONFIG_HOME", "CKLPH_DIAGRAM_BRANDS", "CKLPH_FONTS_DIR"}}
    full["PYTHONDONTWRITEBYTECODE"] = "1"
    full.update(env)
    return subprocess.run([sys.executable, str(script), *args], capture_output=True,
                          text=True, env=full, cwd=cwd)


def case(name: str, ok: bool, detail: str = "") -> None:
    if ok:
        print(f"ok   {name}")
    else:
        failures.append(f"{name}\n    {detail.strip()[:400]}")


def client_brand(slug: str, *, status: str = "live", font: str | None = None) -> str:
    """A renderable brand file: the neutral skin under a client's name."""
    text = (BUNDLED / "_default.md").read_text(encoding="utf-8")
    text = text.replace("brand: _default", f"brand: {slug}", 1)
    text = text.replace("label: Neutral editorial", f"label: Client {slug}", 1)
    text = text.replace("status: live", f"status: {status}", 1)
    text = text.replace("aliases: [neutral, unbranded, house-neutral]", f"aliases: [{slug}-co]", 1)
    if font:
        text += ("\n### Local fonts\n\n| Family | Weight | Style | File |\n|---|---|---|---|\n"
                 f"| Client Serif | 400 | normal | `{font}` |\n")
    return text


def home(tmp: Path, name: str) -> Path:
    h = tmp / name
    h.mkdir()
    return h


def test_pair_list() -> None:
    """accessibility.md lists exactly the pairs brand-tokens.py checks."""
    sys.path.insert(0, str(SKILL / "scripts"))
    import colorlib
    spec = importlib.util.spec_from_file_location("brand_tokens", TOKENS)
    tokens = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tokens)
    checked = colorlib.contrast_pairs(tokens.load("_default")["light"])
    doc = (SKILL / "references/accessibility.md").read_text(encoding="utf-8")
    listed = [(role, ground) for roles, ground in re.findall(r"^- (`[^\n]*`) on `([\w-]+)`$", doc, re.M)
              for role in re.findall(r"`([\w-]+)`", roles)]
    case("accessibility.md lists the contrast pairs the code checks", sorted(listed) == sorted(checked),
         str(set(listed) ^ set(checked)))


def run_all(tmp: Path) -> None:
    # 1. The default local dir under ~/.config, with no env var set.
    h = home(tmp, "h1")
    local = h / ".config/cklph-diagram/brands"
    local.mkdir(parents=True)
    (local / "acme.md").write_text(client_brand("acme"), encoding="utf-8")
    env = {"HOME": str(h)}
    r = run(TOKENS, "acme", "--check", env=env)
    case("a client brand in ~/.config/cklph-diagram/brands renders", r.returncode == 0, r.stdout + r.stderr)
    r = run(TOKENS, "Acme Co", "--check", env=env)
    case("its alias resolves too", r.returncode == 0, r.stdout + r.stderr)
    r = run(TOKENS, "cklph", "--check", env=env)
    case("bundled brands still render beside a local dir", r.returncode == 0, r.stdout + r.stderr)
    r = run(TOKENS, "--list", env=env)
    case("--list shows the local brand, marked local, and the bundled ones",
         r.returncode == 0 and "acme" in r.stdout and "(local)" in r.stdout and "cklph" in r.stdout,
         r.stdout + r.stderr)
    r = run(TOKENS, "acme", env=env)
    case("the CSS block is emitted for a local brand", r.returncode == 0 and "--paper" in r.stdout,
         r.stdout + r.stderr)

    # 2. A project marker naming a local brand.
    proj = tmp / "client-site"
    (proj / ".git").mkdir(parents=True)
    (proj / ".cklph-diagram").write_text("brand: acme\n", encoding="utf-8")
    r = run(TOKENS, "--resolve", "--from", str(proj), env=env)
    case("a .cklph-diagram marker can name a local brand",
         r.returncode == 0 and r.stdout.split("\t")[0] == "acme", r.stdout + r.stderr)

    # 3. lint-a11y goes through the same lookup.
    r = run(LINT, str(TEMPLATE_HTML), "--template", "--brand", "acme", env=env)
    case("lint-a11y lints against a local brand", r.returncode == 0 and "brand=acme" in r.stdout,
         r.stdout + r.stderr)

    # Text also sits on paper-2, so a brand has to clear both grounds.
    faint = client_brand("faint").replace("`#6b6660`", "`#716c66`")
    (local / "faint.md").write_text(faint, encoding="utf-8")
    r = run(TOKENS, "faint", "--check", env=env)
    case("a soft that passes on paper and fails on paper-2 is refused",
         r.returncode == 1 and "soft on paper-2" in r.stdout + r.stderr and "soft on paper (" not in r.stdout + r.stderr,
         r.stdout + r.stderr)
    (local / "faint.md").unlink()

    # 4. XDG_CONFIG_HOME moves the default dir.
    h = home(tmp, "h2")
    xdg = tmp / "xdg"
    (xdg / "cklph-diagram/brands").mkdir(parents=True)
    (xdg / "cklph-diagram/brands/bolt.md").write_text(client_brand("bolt"), encoding="utf-8")
    r = run(TOKENS, "bolt", "--check", env={"HOME": str(h), "XDG_CONFIG_HOME": str(xdg)})
    case("XDG_CONFIG_HOME is honoured", r.returncode == 0, r.stdout + r.stderr)

    # 5. CKLPH_DIAGRAM_BRANDS wins over ~/.config.
    h = home(tmp, "h3")
    (h / ".config/cklph-diagram/brands").mkdir(parents=True)
    (h / ".config/cklph-diagram/brands/wrong.md").write_text(client_brand("wrong"), encoding="utf-8")
    custom = tmp / "custom-brands"
    custom.mkdir()
    (custom / "crane.md").write_text(client_brand("crane"), encoding="utf-8")
    env = {"HOME": str(h), "CKLPH_DIAGRAM_BRANDS": str(custom)}
    r = run(TOKENS, "crane", "--check", env=env)
    case("CKLPH_DIAGRAM_BRANDS is searched", r.returncode == 0, r.stdout + r.stderr)
    r = run(TOKENS, "wrong", "--check", env=env)
    case("CKLPH_DIAGRAM_BRANDS replaces ~/.config, not adds to it", r.returncode != 0, r.stdout + r.stderr)

    # 6. Refusals.
    r = run(TOKENS, "cklph", "--check", env={"HOME": str(h), "CKLPH_DIAGRAM_BRANDS": str(tmp / "missing")})
    case("CKLPH_DIAGRAM_BRANDS pointing at nothing is refused, not ignored",
         r.returncode != 0 and "not a directory" in r.stderr, r.stdout + r.stderr)

    r = run(TOKENS, "Acme Co", "--check", env={"HOME": str(tmp / "h1"), "CKLPH_DIAGRAM_BRANDS": "  "})
    case("a blank CKLPH_DIAGRAM_BRANDS counts as unset", r.returncode == 0, r.stdout + r.stderr)

    spaced = tmp / "spaced brands "
    spaced.mkdir()
    (spaced / "edge.md").write_text(client_brand("edge"), encoding="utf-8")
    r = run(TOKENS, "edge", "--check", env={"HOME": str(h), "CKLPH_DIAGRAM_BRANDS": str(spaced)})
    case("a CKLPH_DIAGRAM_BRANDS path with a trailing space is kept as given",
         r.returncode == 0, r.stdout + r.stderr)

    dup = tmp / "dup-brands"
    dup.mkdir()
    shutil.copy(BUNDLED / "cklph.md", dup / "cklph.md")
    env = {"HOME": str(h), "CKLPH_DIAGRAM_BRANDS": str(dup)}
    r = run(TOKENS, "cklph", "--check", env=env)
    case("a brand defined both locally and bundled is refused",
         r.returncode != 0 and "defined twice" in r.stderr, r.stdout + r.stderr)
    r = run(TOKENS, "--list", env=env)
    case("--list refuses a duplicate instead of crashing",
         r.returncode == 2 and "defined twice" in r.stderr and "Traceback" not in r.stderr,
         r.stdout + r.stderr)
    r = run(LINT, str(TEMPLATE_HTML), "--template", "--brand", "cklph", env=env)
    case("lint-a11y refuses the duplicate cleanly",
         r.returncode != 0 and "defined twice" in r.stderr and "Traceback" not in r.stderr,
         r.stdout + r.stderr)

    clash = tmp / "clash-brands"
    clash.mkdir()
    (clash / "quiet.md").write_text(
        client_brand("quiet").replace("aliases: [quiet-co]", "aliases: [neutral]"), encoding="utf-8")
    r = run(TOKENS, "neutral", "--check", env={"HOME": str(h), "CKLPH_DIAGRAM_BRANDS": str(clash)})
    case("an alias claimed by a local and a bundled brand is refused",
         r.returncode == 2 and "more than one brand" in r.stderr, r.stdout + r.stderr)

    stub = tmp / "stub-brands"
    stub.mkdir()
    (stub / "draft.md").write_text(client_brand("draft", status="stub"), encoding="utf-8")
    r = run(TOKENS, "draft", "--check", env={"HOME": str(h), "CKLPH_DIAGRAM_BRANDS": str(stub)})
    case("a local stub brand is still refused", r.returncode == 1 and "REFUSED" in r.stderr,
         r.stdout + r.stderr)

    r = run(TOKENS, "nobody", "--check", env={"HOME": str(h), "CKLPH_DIAGRAM_BRANDS": str(stub)})
    case("an unknown brand points at the local dir to add it",
         r.returncode == 2 and str(stub / "nobody.md") in r.stderr, r.stdout + r.stderr)

    # 7. Licensed fonts sit beside the local brands, not inside the skill.
    fonted = tmp / "fonted-brands"
    (fonted / "fonts/delta").mkdir(parents=True)
    (fonted / "delta.md").write_text(client_brand("delta", font="Delta-Regular.woff2"), encoding="utf-8")
    env = {"HOME": str(h), "CKLPH_DIAGRAM_BRANDS": str(fonted)}
    r = run(TOKENS, "delta", "--check", env=env)
    case("a missing local font is reported", r.returncode == 0 and "not installed" in r.stdout,
         r.stdout + r.stderr)
    (fonted / "fonts/delta/Delta-Regular.woff2").write_bytes(b"wOF2" + bytes(range(256)))
    r = run(TOKENS, "delta", "--check", env=env)
    case("a font in <local dir>/fonts/<slug>/ is found", r.returncode == 0 and "not installed" not in r.stdout,
         r.stdout + r.stderr)


def plugin_copy(tmp: Path, name: str, *, git: bool) -> Path:
    """A throwaway copy of the plugin holding a planted client brand and font."""
    root = tmp / name
    root.mkdir()
    shutil.copy(REPO / "install.sh", root)
    shutil.copytree(SKILL, root / "skills/diagram",
                    ignore=shutil.ignore_patterns("__pycache__", "fonts", "example-*"))
    brands = root / "skills/diagram/references/brands"
    for f in brands.glob("*.md"):
        if f.name not in SHIPPED:
            f.unlink()
    if git:
        subprocess.run(["git", "init", "-q", str(root)], check=True, capture_output=True)
        subprocess.run(["git", "-C", str(root), "add", "-A"], check=True, capture_output=True)
    (brands / "secretco.md").write_text(client_brand("secretco"), encoding="utf-8")
    (brands / "fonts/secretco").mkdir(parents=True)
    (brands / "fonts/secretco/Secret-Regular.woff2").write_bytes(b"wOF2licensed")
    (root / "skills/diagram/assets/secretco-plan.html").write_text("client work", encoding="utf-8")
    return root


SHIPPED = {"_default.md", "_template.md", "_example-stub.md", "cklph.md"}


def install(root: Path, *args: str, env: dict[str, str], cwd: Path | None = None) -> subprocess.CompletedProcess:
    full = {k: v for k, v in os.environ.items()
            if k not in {"HOME", "XDG_CONFIG_HOME", "CKLPH_DIAGRAM_BRANDS", "CKLPH_FONTS_DIR"}}
    full.update(env)
    return subprocess.run(["bash", str(root / "install.sh"), *args], capture_output=True, text=True,
                          env=full, cwd=cwd or root)


def test_bundle(tmp: Path) -> None:
    if shutil.which("zip") is None:
        print("skip the bundle contents cases (install.sh --bundle needs zip)")
        return
    env = {"HOME": str(home(tmp, "hb"))}
    for name, git in (("checkout", True), ("plain copy", False)):
        root = plugin_copy(tmp, name.replace(" ", "-"), git=git)
        r = install(root, "--bundle", env=env)
        path = root / "cklph-diagram.skill"
        names = zipfile.ZipFile(path).namelist() if path.is_file() else []
        inside = {n.split("/references/brands/")[1] for n in names if "/references/brands/" in n} - {""}
        case(f"a bundle from a {name} carries only the shipped brands", r.returncode == 0 and inside == SHIPPED,
             f"{sorted(inside)} {r.stdout}{r.stderr}")
        case(f"a bundle from a {name} names the brand files it left out",
             "secretco.md" in r.stdout and "Secret-Regular.woff2" in r.stdout, r.stdout + r.stderr)
        if git:
            case("a bundle from a checkout has no untracked file",
                 bool(names) and not [n for n in names if "secretco" in n])


def test_uninstall(tmp: Path) -> None:
    h = home(tmp, "hu")
    env = {"HOME": str(h)}
    root = plugin_copy(tmp, "source", git=False)
    shutil.rmtree(root / "skills/diagram/references/brands/fonts")
    (root / "skills/diagram/references/brands/secretco.md").unlink()
    into = tmp / "loose skills"
    dest = into / "cklph-diagram"
    r = install(root, "--dir", str(into), env=env)
    case("a loose install works into a path with a space", r.returncode == 0 and dest.is_dir(), r.stdout + r.stderr)
    brands = dest / "references/brands"
    (brands / "fonts/acme co").mkdir(parents=True)
    (brands / "acme.md").write_text(client_brand("acme"), encoding="utf-8")
    (brands / "fonts/acme co/Acme Regular.woff2").write_bytes(b"wOF2")
    r = install(root, "--dir", str(into), env=env)
    case("a reinstall keeps the client brand and its font",
         r.returncode == 0 and (brands / "acme.md").is_file()
         and (brands / "fonts/acme co/Acme Regular.woff2").is_file(), r.stdout + r.stderr)

    r = install(root, "--uninstall", "--dir", str(into), env=env)
    case("--uninstall refuses while a client brand exists only there, and lists it",
         r.returncode == 1 and (brands / "acme.md").is_file() and "acme.md" in r.stderr
         and "Acme Regular.woff2" in r.stderr, r.stdout + r.stderr)

    local = h / ".config/cklph-diagram/brands"
    (local / "fonts").mkdir(parents=True)
    shutil.copytree(brands / "fonts/acme co", local / "fonts/acme co")
    (local / "acme.md").write_text("an older draft", encoding="utf-8")
    r = install(root, "--uninstall", "--dir", str(into), env=env)
    case("a different local file of the same name does not count as saved",
         r.returncode == 1 and dest.is_dir() and (local / "acme.md").read_text() == "an older draft",
         r.stdout + r.stderr)
    shutil.copy(brands / "acme.md", local / "acme.md")
    with (brands / "cklph.md").open("a", encoding="utf-8") as f:
        f.write("\nedited here\n")
    r = install(root, "--uninstall", "--dir", str(into), env=env)
    case("--uninstall refuses while a shipped brand file was edited in place",
         r.returncode == 1 and "cklph.md" in r.stderr and "acme.md" not in r.stderr, r.stdout + r.stderr)
    shutil.copy(BUNDLED / "cklph.md", brands / "cklph.md")
    r = install(root, "--uninstall", "--dir", str(into), env=env)
    case("--uninstall removes the copy once every brand file is saved",
         r.returncode == 0 and not dest.exists() and (local / "acme.md").is_file(), r.stdout + r.stderr)
    shutil.rmtree(local)

    install(root, "--dir", str(into), env=env)
    (brands / "acme.md").write_text(client_brand("acme"), encoding="utf-8")
    r = install(root, "--uninstall", "--delete-brands", "--dir", str(into), env=env)
    case("--delete-brands removes them and says so", r.returncode == 0 and not dest.exists() and "acme.md" in r.stdout,
         r.stdout + r.stderr)

    # A relative --dir belongs to the caller, and a broken registry must not trap an install.
    work = tmp / "work"
    work.mkdir()
    r = install(root, "--dir", "rel", env=env, cwd=work)
    case("a relative --dir resolves against the caller's directory",
         r.returncode == 0 and (work / "rel/cklph-diagram/SKILL.md").is_file() and not (root / "rel").exists(),
         r.stdout + r.stderr)
    broken = {**env, "CKLPH_DIAGRAM_BRANDS": str(tmp / "gone")}
    r = install(root, "--dir", "other", env=broken, cwd=work)
    case("an install shows why the registry will not load", r.returncode == 1 and "not a directory" in r.stderr,
         r.stdout + r.stderr)
    r = install(root, "--uninstall", "--dir", "rel", env=broken, cwd=work)
    case("--uninstall does not need a loadable registry", r.returncode == 0 and not (work / "rel/cklph-diagram").exists(),
         r.stdout + r.stderr)

    dim = tmp / "dim-brands"
    dim.mkdir()
    text = re.sub(r"(\| `muted` \| `#\w+` \| )`#\w+`", r"\1`#333333`", client_brand("dim"), count=1)
    (dim / "dim.md").write_text(text, encoding="utf-8")
    r = install(root, "--dir", "dim", env={**env, "CKLPH_DIAGRAM_BRANDS": str(dim)}, cwd=work)
    case("an install refuses a brand that fails in dark mode only", r.returncode == 1 and "dark" in r.stderr,
         r.stdout + r.stderr)

    r = install(root, "--help", env=env, cwd=work)
    last = [ln for ln in (REPO / "install.sh").read_text(encoding="utf-8").split("\nset -e", 1)[0].splitlines()][-1]
    case("--help prints the whole header", r.stdout.strip().endswith(last.lstrip("# ")), r.stdout[-200:])


def main() -> int:
    with tempfile.TemporaryDirectory() as d:
        test_pair_list()
        run_all(Path(d))
        test_bundle(Path(d))
        test_uninstall(Path(d))
    for f in failures:
        print(f"FAIL {f}")
    print(f"\n{'FAILED' if failures else 'PASSED'}: local brands directory ({len(failures)} failing)")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
