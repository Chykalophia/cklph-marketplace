"""Open an untrusted page in headless Chrome so that it cannot run or load anything.

self_check.py decides whether a page is safe. This module assumes that it got
that wrong. Every tool that opens a page in Chrome goes through it:

  * the page is the srcdoc of a sandboxed frame, inside a wrapper written here
  * a content security policy on the wrapper, which the frame inherits, blocks
    every request but the two Google Fonts hosts, every frame and every file: URL
  * scripts are off. A tool that has to measure passes its own script, which
    carries a random nonce; nothing else in the page may run

The frame reports back with a message that carries a second random value. The
wrapper takes the first message from that frame that has it, and no other.
"""

from __future__ import annotations

import base64
import hashlib
import html as htmllib
import json
import re
import secrets
import subprocess
import tempfile
from pathlib import Path
from urllib.parse import urlsplit
from urllib.request import getproxies

FONT_CSS_HOST, FONT_FILE_HOST = "fonts.googleapis.com", "fonts.gstatic.com"
FLAGS = (
    "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check", "--hide-scrollbars",
    "--no-pings", "--dns-prefetch-disable", "--disable-background-networking", "--disable-component-update",
    # Virtual time waits for the frame only while it shares the wrapper's process.
    "--disable-features=IsolateSandboxedIframes",
)

FRAME = """<!DOCTYPE html>
<html><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="{policy}">
<style>html, body {{ margin: 0; background: transparent }} iframe {{ display: block; border: 0; width: {width}px; height: {height}px }}</style>
{listener}</head><body><iframe sandbox="{sandbox}" srcdoc="{page}"></iframe></body></html>
"""

LISTENER = """<script nonce="{nonce}">
addEventListener('message', function take(e) {{
  const frame = document.querySelector('iframe');
  if (!frame || e.source !== frame.contentWindow || !e.data || e.data.key !== '{key}') return;
  removeEventListener('message', take);
  const pre = document.createElement('pre');
  pre.id = 'out-{key}';
  pre.textContent = e.data.out;
  document.body.append(pre);
}});
</script>
"""


def route_flags(proxies: dict[str, str]) -> tuple[str, str]:
    """Give Chrome a way to the font hosts and to nothing else.

    The policy does not cover a bare connection hint; these do. With no proxy, other
    names do not resolve. With one, the proxy would look them up, so everything but
    the fonts is sent to a closed port. ``proxies`` is what urllib's getproxies() says.
    """
    fonts = (FONT_CSS_HOST, FONT_FILE_HOST)
    url = proxies.get("https") or proxies.get("all") or ""
    parts = urlsplit(url if "//" in url else f"//{url}")
    kind = {"https": "HTTPS", "socks4": "SOCKS", "socks5": "SOCKS5", "socks5h": "SOCKS5"}.get(parts.scheme, "PROXY")
    port = parts.port or {"HTTPS": 443, "PROXY": 80}.get(kind, 1080)
    way = f"{kind} {parts.hostname}:{port}" if parts.hostname else "DIRECT"
    script = (f"function FindProxyForURL(url, host) {{ return {json.dumps(fonts)}.indexOf(host) < 0"
              f" ? 'PROXY 127.0.0.1:9' : {json.dumps(way)}; }}")
    names = [*fonts, *filter(None, [parts.hostname])]
    return ("--host-resolver-rules=MAP * ~NOTFOUND" + "".join(f" , EXCLUDE {name}" for name in names),
            "--proxy-pac-url=data:application/x-ns-proxy-autoconfig;base64," + base64.b64encode(script.encode()).decode())


def script_hash(body: str) -> str:
    """The policy source that lets exactly this inline script run."""
    return f"'sha256-{base64.b64encode(hashlib.sha256(body.encode('utf-8')).digest()).decode()}'"


def wrap(page: str, width: int, height: int, *, script_src: str = "'none'", scripts: bool = False,
         listener: str = "") -> str:
    """The wrapper document around ``page``. With ``scripts`` false, nothing in it can run."""
    policy = (f"default-src 'none'; script-src {script_src}; "
              f"style-src 'unsafe-inline' https://{FONT_CSS_HOST}; font-src data: https://{FONT_FILE_HOST}; "
              "img-src data:; base-uri 'none'; form-action 'none'")
    return FRAME.format(policy=policy, width=width, height=height, listener=listener,
                        sandbox="allow-scripts" if scripts else "", page=htmllib.escape(page))


def _chrome(chrome: str, wrapped: str, args: list[str], timeout: int) -> subprocess.CompletedProcess:
    with tempfile.TemporaryDirectory() as tmp:
        f = Path(tmp) / "page.html"
        f.write_text(wrapped, encoding="utf-8")
        return subprocess.run([chrome, *FLAGS, *route_flags(getproxies()), "--virtual-time-budget=5000", *args, f.as_uri()],
                              capture_output=True, text=True, timeout=timeout)


def evaluate(chrome: str, page: str, script: str, *, width: int, height: int, window: tuple[int, int],
             timeout: int, allow: tuple[str, ...] = (), page_scripts: bool = False) -> tuple[dict | None, str]:
    """Run ``script`` at the end of ``page`` and return (what it passed to ``report``, Chrome's stderr).

    ``allow`` holds script_hash() values of page scripts that may run too.
    ``page_scripts`` lets every inline script run, for this repository's own pages only.
    """
    nonce, key = secrets.token_hex(16), secrets.token_hex(16)
    own = (f'<script nonce="{nonce}">document.currentScript.remove();\n'
           "(report => {\n" + script + "\n})("
           f"out => parent.postMessage({{ key: '{key}', out: JSON.stringify(out) }}, '*'));</script>")
    # A nonce in the policy would switch 'unsafe-inline' off.
    script_src = "'unsafe-inline'" if page_scripts else " ".join([f"'nonce-{nonce}'", *allow])
    # Appended, never inserted: a "</body>" to insert at can sit inside an attribute.
    wrapped = wrap(page + own, width, height, script_src=script_src, scripts=True,
                   listener=LISTENER.format(nonce=nonce, key=key))
    run = _chrome(chrome, wrapped, ["--force-device-scale-factor=1", f"--window-size={window[0]},{window[1]}",
                                    "--dump-dom"], timeout)
    found = re.search(rf'<pre id="out-{key}">(.*?)</pre>', run.stdout, re.S)
    return (json.loads(htmllib.unescape(found.group(1))) if found else None), run.stderr


def screenshot(chrome: str, page: str, shot: Path, *, width: int, height: int, scale: float,
               timeout: int) -> subprocess.CompletedProcess:
    """Paint ``page`` to a PNG on a transparent ground, with scripts off."""
    return _chrome(chrome, wrap(page, width, height),
                   ["--default-background-color=00000000", f"--force-device-scale-factor={scale}",
                    f"--window-size={width},{height}", f"--screenshot={shot}"], timeout)
