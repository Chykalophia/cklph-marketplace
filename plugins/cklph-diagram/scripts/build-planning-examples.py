#!/usr/bin/env python3
"""Render the planning-type examples for a brand, source-first.

The planning types (sitemap, wireframe, accountability, scope-tiers,
scope-boundary) follow the same harness as build-examples.py: each module in
``planning_types/`` returns a source record and draws the SVG from it alone,
and scaffold.py builds the page around the drawing.

    python3 scripts/build-planning-examples.py --brand cklph --out out/
    python3 scripts/build-planning-examples.py --brand _default --mode dark --types sitemap
"""

from __future__ import annotations

import argparse
import importlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))

from planning_types import build_examples  # noqa: E402

TYPES = ["sitemap", "wireframe", "accountability", "scope-tiers", "scope-boundary"]


def module(name: str):
    return importlib.import_module(f"planning_types.{name.replace('-', '_')}")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--brand", required=True)
    ap.add_argument("--mode", default="light", choices=["light", "dark"])
    ap.add_argument("--out", type=Path, default=ROOT / "out")
    ap.add_argument("--types", nargs="*", default=TYPES, choices=TYPES)
    args = ap.parse_args()

    tokens = build_examples.brand_tokens
    try:
        slug = tokens.resolve_slug(args.brand)
        brand = tokens.load(slug)
    except tokens.BrandError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    problems = tokens.validate(brand, args.mode)
    if problems:
        print(f"REFUSED — will not render '{args.brand}':", file=sys.stderr)
        for p in problems:
            print(f"  - {p}", file=sys.stderr)
        return 1

    args.out.mkdir(parents=True, exist_ok=True)
    for name in args.types:
        mod = module(name)
        src = mod.source(slug, args.mode)
        rep = build_examples.diagram_source.validate(src)
        if rep.errors:
            for f in rep.errors:
                print(f.line(), file=sys.stderr)
            return 1
        page = build_examples.scaffold.page(src, args.mode, mod.draw(src))
        (args.out / f"{src['id']}.json").write_text(json.dumps(src, indent=2, ensure_ascii=False) + "\n",
                                                   encoding="utf-8")
        path = args.out / f"{src['id']}.html"
        path.write_text(page, encoding="utf-8")
        print(f"wrote {path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
