#!/usr/bin/env python3
"""Outcome tests for the import extractors: draw.io, Excalidraw and Mermaid.

Each extractor reads a file someone else made, so two things matter: a normal
file yields the right graph, and a broken or oversized one ends with exit 2 and
one line of explanation, never a traceback and never an invented graph.

    python3 scripts/test-extractors.py
"""

from __future__ import annotations

import base64
import json
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path
from urllib.parse import quote

SCRIPTS = Path(__file__).resolve().parent.parent / "skills/diagram/scripts"
sys.path.insert(0, str(SCRIPTS))
sys.dont_write_bytecode = True
import drawio_extract  # noqa: E402

failures: list[str] = []


def case(name: str, ok: bool, detail: object = "") -> None:
    print(f"{'ok  ' if ok else 'FAIL'} {name}" + ("" if ok else f"  → {str(detail).strip()[-300:]}"))
    if not ok:
        failures.append(name)


def extract(tool: str, path: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run([sys.executable, "-B", str(SCRIPTS / f"{tool}_extract.py"), str(path), *args],
                          capture_output=True, text=True, timeout=60)


def refused(tool: str, name: str, path: Path, content: str, says: str, *args: str) -> None:
    path.write_text(content, encoding="utf-8")
    r = extract(tool, path, *args)
    case(f"{tool} refuses {name}", r.returncode == 2 and says in r.stderr and "Traceback" not in r.stderr,
         f"exit {r.returncode} {r.stderr}")


# --------------------------------------------------------------------------- #
def vertex(cid: str, label: str = "", parent: str = "1", x: str = "0", style: str = "rounded=1") -> str:
    return (f'<mxCell id="{cid}" value="{label}" style="{style}" vertex="1" parent="{parent}">'
            f'<mxGeometry x="{x}" y="10" width="80" height="40" as="geometry"/></mxCell>')


def edge(cid: str, source: str, target: str, label: str = "") -> str:
    return (f'<mxCell id="{cid}" value="{label}" edge="1" parent="1" source="{source}" target="{target}">'
            f'<mxGeometry relative="1" as="geometry"/></mxCell>')


def model(cells: str) -> str:
    return f'<mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/>{cells}</root></mxGraphModel>'


def packed(xml: str) -> str:
    deflate = zlib.compressobj(9, zlib.DEFLATED, -15)
    return base64.b64encode(deflate.compress(quote(xml).encode()) + deflate.flush()).decode()


def mxfile(*pages: str) -> str:
    return "<mxfile>" + "".join(f'<diagram id="p{i}" name="Page {i}">{p}</diagram>' for i, p in enumerate(pages)) + "</mxfile>"


def test_drawio(tmp: Path) -> None:
    f = tmp / "a.drawio"
    cells = vertex("box", "Zone", x="100", style="swimlane") + vertex("a", "Form", "box", "5") + vertex("b", "CRM") \
        + edge("e", "a", "b", "POST")
    for name, page in (("a plain page", model(cells)), ("a compressed page", packed(model(cells)))):
        f.write_text(mxfile(page), encoding="utf-8")
        r = extract("drawio", f, "--json")
        got = json.loads(r.stdout)["pages"][0] if r.returncode == 0 else {"nodes": [], "edges": []}
        nodes = {n["id"]: n for n in got["nodes"]}
        case(f"drawio reads {name}", {n["label"] for n in nodes.values()} == {"Zone", "Form", "CRM"}
             and nodes["a"]["x"] == 105 and nodes["a"]["depth"] == 1
             and [(e["source"], e["target"], e["label"]) for e in got["edges"]] == [("a", "b", "POST")],
             r.stdout + r.stderr)

    refused("drawio", "a malformed compressed page", f, mxfile(packed("<mxGraphModel><root>")), "malformed XML")
    refused("drawio", "a coordinate that is not finite", f, mxfile(model(vertex("a", "A", x="1e999"))), "finite")
    refused("drawio", "coordinates that overflow when added", f,
            mxfile(model(vertex("a", "A", x="1e308") + vertex("b", "B", "a", x="1e308"))), "overflow")
    many = "".join(vertex(f"n{i}", "n") for i in range(drawio_extract.MAX_NODES + 1))
    refused("drawio", "too many nodes", f, mxfile(model(many)), "node limit")
    links = "".join(edge(f"e{i}", "a", "b") for i in range(drawio_extract.MAX_EDGES + 1))
    refused("drawio", "too many edges", f, mxfile(model(links)), "edge limit")
    refused("drawio", "too many pages", f, mxfile(*["<mxGraphModel/>"] * (drawio_extract.MAX_PAGES + 1)), "page limit")

    depth = drawio_extract.MAX_NODES
    chain = "".join(vertex(f"n{i}", "n", f"n{i - 1}" if i else "1", "1") for i in range(depth))
    f.write_text(mxfile(model(chain)), encoding="utf-8")
    r = extract("drawio", f, "--json")
    got = json.loads(r.stdout)["pages"][0]["analysis"]["max_depth"] if r.returncode == 0 else None
    case("drawio resolves a very deep parent chain", got == depth - 1, f"{got} {r.stderr}")

    # The decoded size is one allowance for the file, not one per page.
    full, drawio_extract.MAX_XML_BYTES = drawio_extract.MAX_XML_BYTES, 3000
    try:
        page = packed(model(vertex("a", "x" * 1000)))
        f.write_text(mxfile(page), encoding="utf-8")
        one = len(drawio_extract.parse_file(f))
        f.write_text(mxfile(page, page, page), encoding="utf-8")
        try:
            drawio_extract.parse_file(f)
            code = 0
        except SystemExit as stop:
            code = stop.code
        case("drawio shares one decoded-size allowance across pages", one == 1 and code == 2, code)
    finally:
        drawio_extract.MAX_XML_BYTES = full


def test_excalidraw(tmp: Path) -> None:
    f = tmp / "a.excalidraw"

    def box(cid: str, x: int) -> dict:
        return {"id": cid, "type": "rectangle", "x": x, "y": 0, "width": 100, "height": 50}

    def text(cid: str, container: str, value: str) -> dict:
        return {"id": cid, "type": "text", "x": 0, "y": 0, "width": 40, "height": 20,
                "containerId": container, "text": value}

    scene = {"type": "excalidraw", "elements": [
        box("a", 0), box("b", 300), text("ta", "a", "Form"), text("tb", "b", "CRM"),
        {"id": "e", "type": "arrow", "x": 100, "y": 25, "width": 200, "height": 0, "points": [[0, 0], [200, 0]],
         "startBinding": {"elementId": "a"}, "endBinding": {"elementId": "b"}}]}
    f.write_text(json.dumps(scene), encoding="utf-8")
    r = extract("excalidraw", f, "--json")
    data = json.loads(r.stdout) if r.returncode == 0 else {}
    page = data.get("scene", {})
    case("excalidraw reads boxes, labels and a bound arrow",
         {n["label"] for n in page.get("nodes", [])} == {"Form", "CRM"}
         and [(e["source"], e["target"]) for e in page.get("edges", [])] == [("a", "b")], r.stdout + r.stderr)
    refused("excalidraw", "deeply nested JSON", f, "[" * 200000, "not valid Excalidraw JSON")
    refused("excalidraw", "a coordinate that is not finite", f,
            json.dumps({**scene, "elements": [box("a", 0)]}).replace('"x": 0', '"x": 1e999'), "finite")


MERMAID_LINKS = [
    # source line, expected (source, target, label) edges
    ("data-out --> B", [("data-out", "B", "")]),
    ("A --> tax-office[Tax office]", [("A", "tax-office", "")]),
    ("auth-oidc --> load-ok", [("auth-oidc", "load-ok", "")]),
    ("web-x --> x-ops", [("web-x", "x-ops", "")]),
    ("foo-ok -->|yes| go-on", [("foo-ok", "go-on", "yes")]),
    ("A --o B", [("A", "B", "")]),
    ("A --x B", [("A", "B", "")]),
    ("A o--o B", [("A", "B", "")]),
    ("A x--x B", [("A", "B", "")]),
    ("A -.-> B ==> C", [("A", "B", ""), ("B", "C", "")]),
]


def test_mermaid(tmp: Path) -> None:
    f = tmp / "a.mmd"
    for line, want in MERMAID_LINKS:
        f.write_text(f"flowchart LR\n  {line}\n", encoding="utf-8")
        r = extract("mermaid", f, "--json")
        data = json.loads(r.stdout) if r.returncode == 0 else {}
        page = (data.get("diagrams") or data.get("pages") or [{}])[0]
        got = [(e["source"], e["target"], e["label"]) for e in page.get("edges", [])]
        ids = {n["id"] for n in page.get("nodes", [])}
        case(f"mermaid reads {line}", got == want and ids == {i for s, t, _ in want for i in (s, t)},
             f"{got} {sorted(ids)} {r.stderr}")
    refused("mermaid", "a line that is not a link", f, "flowchart LR\n  A[one] --> --> B\n", "line 2")


def main() -> int:
    with tempfile.TemporaryDirectory() as d:
        for test in (test_drawio, test_excalidraw, test_mermaid):
            test(Path(d))
    print(f"\n{'all cases pass' if not failures else f'{len(failures)} case(s) failed'}")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
