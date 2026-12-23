#!/usr/bin/env python3
"""Mechanical citation check for a report (HTML or Markdown).

LLM research tools invent or break links: deep-research agents produced ~10.7%
hallucinated URLs in one 2026 study, and an automated liveness check plus
correction brought that under 1% (Rao, Wong & Callison-Burch, arXiv 2604.03173).
This script does the mechanical part so the verifier can spend judgement on logic.

It checks:
  1. every cited URL resolves (HTTP status), run in parallel
  2. optional: each load-bearing number/quote appears on its source page
     (--claims CSV with columns: url,expect   e.g.  https://baymard.com/...,70.22)
  3. HTML footnotes: every href="#s-..." has a matching id, numbering is gapless

  python3 check_citations.py report.html
  python3 check_citations.py report.html --claims claims.csv --json

Exit codes: 0 nothing failed, 1 a link is dead, unreachable, refused or not checked, a figure was not
confirmed, or a footnote is broken, 2 bad arguments. "Blocked" pages (401, 403, 429) are listed but do not
fail the run. A redirect that loops or leads nowhere counts as dead.
A URL that leads to a private, loopback or other non-public address, directly or through a redirect, is
refused and never fetched. With a proxy set, the proxy looks names up itself, so this script looks them up
too: a name that is private here is refused, and one that does not resolve here is "not checked" and never
sent to the proxy. A name that is public here but private for the proxy cannot be caught.
"""
import argparse
import concurrent.futures as cf
import csv
import html as htmlmod
import html.entities
import http.client
import ipaddress
import json
import re
import socket
import string
import sys
import urllib.error
import urllib.parse
import urllib.request

URL_RE = re.compile(r"""https?://(?:\[[0-9A-Fa-f:.]+\])?[^\s"'<>\[\]`]*""")
MD_LINK_RE = re.compile(r"\]\(\s*(?=<?https?://)")
HTML_ATTR_RE = re.compile(r"""\b(?:href|src)\s*=\s*(["'])(https?://.*?)\1""", re.IGNORECASE | re.DOTALL)
UA = "Mozilla/5.0 (citation-check; +https://github.com/Chykalophia/cro-research-reporting)"


def markdown_target_end(text, start):
    """Index just past a Markdown link target: it ends at a space or at the parenthesis that closes the link."""
    depth = 0
    for i in range(start, len(text)):
        c = text[i]
        if c.isspace() or (c == ")" and depth == 0):
            return i
        depth += (c == "(") - (c == ")")
    return len(text)


def unescape_url(url):
    """Decode entities that end in ";". html.unescape also reads "&region=" as "®ion="."""
    def decode(m):
        return htmlmod.unescape(m.group()) if m.group(1)[0] == "#" else html.entities.html5.get(m.group(1), m.group())
    return re.sub(r"&(#\d+;|#[xX][0-9a-fA-F]+;|\w+;)", decode, url)


def ascii_url(url):
    """The form that goes on the wire: an IDNA host, and percent-encoded non-ASCII in the path and query."""
    p = urllib.parse.urlsplit(url)
    host = p.netloc if p.netloc.isascii() else p.netloc.encode("idna").decode("ascii")
    path, query = (urllib.parse.quote(s, safe=string.punctuation) for s in (p.path, p.query))
    return urllib.parse.urlunsplit((p.scheme, host, path, query, ""))


def extract_urls(text):
    found = []  # (position, url)
    rest = list(text)
    # Links with a delimiter are read exactly, then blanked, so the loose pattern sees only bare URLs.
    for m in HTML_ATTR_RE.finditer(text):
        found.append((m.start(2), m.group(2)))
        rest[m.start(2):m.end(2)] = " " * len(m.group(2))
    for m in MD_LINK_RE.finditer("".join(rest)):
        start = m.end()
        if text[start] == "<":
            start += 1
            end = text.find(">", start)
            end = len(text) if end < 0 else end
        else:
            end = markdown_target_end(text, start)
        found.append((start, text[start:end]))
        rest[start:end] = " " * (end - start)
    for m in URL_RE.finditer("".join(rest)):
        u = m.group().rstrip(".,;:*")
        # keep balanced parentheses (Wikipedia-style paths), drop the ones around the URL
        while u.endswith(")") and u.count(")") > u.count("("):
            u = u[:-1].rstrip(".,;:*")
        found.append((m.start(), u))
    urls = []
    for _, u in sorted(found):
        u = unescape_url(u).strip()
        if u not in urls and "fonts.googleapis" not in u and "fonts.gstatic" not in u:
            urls.append(u)
    return urls


class Refused(Exception):
    """The URL leads to an address that is not on the public internet."""


class NotChecked(Exception):
    """A proxy is set and the name does not resolve here, so nobody can tell where the URL leads."""


NAT64 = ipaddress.ip_network("64:ff9b::/96")
# Not public, though ipaddress calls some of them global: IPv4-compatible, site-local and local NAT64
# addresses, and the address where Azure serves its own virtual machines.
NOT_PUBLIC = [ipaddress.ip_network(n) for n in ("::/96", "fec0::/10", "64:ff9b:1::/48", "168.63.129.16/32")]


def require_public(address, host):
    ip = ipaddress.ip_address(address.split("%")[0])
    if ip.version == 6:  # judge the IPv4 address that the packet ends up at
        ip = ip.ipv4_mapped or ip.sixtofour or (ipaddress.ip_address(int(ip) & 0xFFFFFFFF) if ip in NAT64 else ip)
    if not ip.is_global or ip.is_multicast or any(ip in n for n in NOT_PUBLIC):
        raise Refused(f"{host} is not a public address ({ip})")


def connect_public(address, timeout=None, source_address=None):
    """Resolve once and connect to the address that was checked, so DNS cannot change in between."""
    host, port = address
    ips = [info[4][0] for info in socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)]
    for ip in ips:
        require_public(ip, host)
    for i, ip in enumerate(ips):
        try:
            return socket.create_connection((ip, port), timeout, source_address)
        except OSError:
            if i == len(ips) - 1:
                raise
    raise OSError(f"no address for {host}")


class PublicHTTP(http.client.HTTPConnection):
    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self._create_connection = connect_public


class PublicHTTPS(http.client.HTTPSConnection):
    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self._create_connection = connect_public


def url_host(req):
    # urllib decodes "%6cocalhost" before it connects, so the checks must see the decoded name too.
    return urllib.parse.unquote(urllib.parse.urlsplit(req.full_url).hostname or "").rstrip(".")


def proxied(req):
    """True if the request goes to a proxy, after a local lookup says that its target is public."""
    if not (req.has_proxy() or getattr(req, "_tunnel_host", None)):
        return False
    host = url_host(req)
    try:
        infos = socket.getaddrinfo(host, None, type=socket.SOCK_STREAM)
    except (OSError, UnicodeError) as e:
        raise NotChecked(f"{host} does not resolve on this machine, so it was not sent to the proxy") from e
    for info in infos:
        require_public(info[4][0], host)
    return True


class HTTPHandler(urllib.request.HTTPHandler):
    def http_open(self, req):
        return self.do_open(http.client.HTTPConnection if proxied(req) else PublicHTTP, req)


class HTTPSHandler(urllib.request.HTTPSHandler):
    def https_open(self, req):
        return self.do_open(http.client.HTTPSConnection if proxied(req) else PublicHTTPS, req,
                            context=self._context)


class LocalNameGuard(urllib.request.BaseHandler):
    """Runs on every hop, before any lookup."""

    def http_request(self, req):
        host = url_host(req)
        if host == "localhost" or host.endswith(".localhost"):
            raise Refused(f"{host} is this machine")
        try:
            # inet_aton also reads short forms such as 127.1 and 2130706433
            require_public(socket.inet_ntoa(socket.inet_aton(host)), host)
        except OSError:
            if ":" in host:
                require_public(host, host)
        return req

    https_request = http_request


def opener():
    # Built by hand: the default opener also follows a redirect to ftp://.
    o = urllib.request.OpenerDirector()
    for h in (urllib.request.ProxyHandler, urllib.request.UnknownHandler, HTTPHandler, HTTPSHandler, LocalNameGuard,
              urllib.request.HTTPDefaultErrorHandler, urllib.request.HTTPRedirectHandler,
              urllib.request.HTTPErrorProcessor):
        o.add_handler(h())
    return o


def fetch(url, timeout=20, want_body=False):
    try:
        req = urllib.request.Request(ascii_url(url), headers={"User-Agent": UA, "Accept": "text/html,*/*"})
        with opener().open(req, timeout=timeout) as r:
            body = r.read(3_000_000).decode("utf-8", "replace") if want_body else ""
            return {"status": r.status, "final_url": r.geturl(), "body": body}
    except urllib.error.HTTPError as e:
        return {"status": e.code, "final_url": url, "body": ""}
    except Refused as e:
        return {"status": None, "refused": True, "error": str(e), "final_url": url, "body": ""}
    except NotChecked as e:
        return {"status": None, "not_checked": True, "error": str(e), "final_url": url, "body": ""}
    except Exception as e:  # DNS, TLS, timeout
        return {"status": None, "error": f"{type(e).__name__}: {str(e)[:120]}", "final_url": url, "body": ""}


def fetch_with_retry(url, timeout, want_body):
    """One timeout should not fail a report, so an unreachable URL gets a second try."""
    res = fetch(url, timeout, want_body)
    return fetch(url, timeout, want_body) if classify(res) in ("error", NOT_CHECKED) else res


REFUSED = "refused (not a public address)"
NOT_CHECKED = "not checked (behind a proxy, and the name does not resolve here)"
BLOCKED = "blocked (check by hand)"


def classify(res):
    if res.get("refused"):
        return REFUSED
    if res.get("not_checked"):
        return NOT_CHECKED
    s = res.get("status")
    if s is None:
        return "error"
    if 200 <= s < 300:  # a redirect is followed, so a 3xx here is one that leads nowhere
        return "ok"
    if s in (401, 403, 429, 999):
        return BLOCKED
    return "dead"


def visible_text(page):
    page = re.sub(r"(?is)<(script|style)[^>]*>.*?</\1>", " ", page)
    page = re.sub(r"(?s)<[^>]+>", " ", page)
    return re.sub(r"\s+", " ", htmlmod.unescape(page))


def contains_figure(body, expect):
    """True if `expect` appears in `body` as a whole figure or phrase: "2" does not match
    inside "2024" and "0.8%" does not match inside "10.8%"."""
    exp = re.sub(r"\s+", " ", expect.strip())
    left = r"(?<!\w)(?<!\d[.,])" if exp[:1].isalnum() else ""
    right = r"(?!\w|[.,]\d)" if exp[-1:].isalnum() else ""
    return re.search(left + re.escape(exp) + right, body, re.IGNORECASE) is not None


def footnote_integrity(text):
    refs = re.findall(r'href="#(s-[\w-]+)"', text)
    ids = set(re.findall(r'id="(s-[\w-]+)"', text))
    missing = sorted(set(refs) - ids)
    uncited = sorted(ids - set(refs))
    # displayed citation numbers (slug ids like s-spiegel carry the number only in the link text)
    shown = [(t, int(n)) for t, n in re.findall(r'href="#(s-[\w-]+)"[^>]*>\s*(\d+)\s*</a>', text)]
    numbered = {t for t, _ in shown}
    nums = [n for _, n in shown]
    # a numeric id (s-3) is the entry's number only when no link displays one for it,
    # so a slug such as s-2024 cited as "1" is not read as citation 2024
    nums += [int(i[2:]) for i in ids if i[2:].isdigit() and i not in numbered]
    gaps = sorted(set(range(1, max(nums) + 1)) - set(nums)) if nums else []
    targets = {}
    for t, n in shown:
        targets.setdefault(n, set()).add(t)
    reused = sorted(n for n, ts in targets.items() if len(ts) > 1)
    return {"refs_without_entry": missing, "entries_never_cited": uncited, "numbering_gaps": gaps,
            "numbers_used_for_several_sources": reused}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("report")
    ap.add_argument("--claims", help="CSV with url,expect columns")
    ap.add_argument("--workers", type=int, default=8)
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args(argv)
    try:
        with open(args.report, encoding="utf-8") as f:
            text = f.read()
    except OSError as e:
        ap.error(f"cannot read report: {e}")
    urls = extract_urls(text)
    claims = []
    if args.claims:
        try:
            with open(args.claims, newline="") as f:
                rd = csv.DictReader(f)
                if not rd.fieldnames or not {"url", "expect"} <= set(rd.fieldnames):
                    ap.error("--claims CSV needs 'url' and 'expect' columns")
                claims = list(rd)
        except OSError as e:
            ap.error(f"cannot read claims file: {e}")
        if any(not (r.get("url") or "").strip() or not (r.get("expect") or "").strip() for r in claims):
            ap.error("--claims CSV has a row with a blank url or expect value")
        claims = [dict(r, url=r["url"].strip()) for r in claims]
        bad_urls = [r["url"] for r in claims if not re.match(r"https?://[^\s/]+", r["url"], re.IGNORECASE)]
        if bad_urls:
            ap.error(f"--claims CSV urls must start with http:// or https://: {bad_urls[0]}")
    if args.workers < 1:
        ap.error("--workers must be at least 1")
    need_body = {c["url"] for c in claims}
    with cf.ThreadPoolExecutor(args.workers) as ex:
        futs = {u: ex.submit(fetch_with_retry, u, 20, u in need_body) for u in set(urls) | need_body}
        res = {u: f.result() for u, f in futs.items()}

    links = [{"url": u, "status": res[u].get("status"), "result": classify(res[u]),
              "error": res[u].get("error")} for u in urls]
    claim_rows = []
    for c in claims:
        body = visible_text(res[c["url"]].get("body", ""))
        exp = c["expect"].strip()
        found = contains_figure(body, exp) if body else None
        claim_rows.append({"url": c["url"], "expect": exp, "found": found, "result": classify(res[c["url"]])})
    foot = footnote_integrity(text) if "<" in text else None
    out = {"links": links, "claims": claim_rows, "footnotes": foot}
    bad = [l for l in links if l["result"] != "ok"]
    failed_claims = [c for c in claim_rows if c["found"] is not True]

    if args.json:
        print(json.dumps(out, indent=2))
    else:
        print(f"## Citation check: {args.report}")
        print(f"- {len(urls)} unique URLs: {len(urls) - len(bad)} ok, {len(bad)} need attention")
        for l in bad:
            print(f"  - {l['result']}: {l['url']} ({l['status'] or l['error']})")
        if claim_rows:
            print(f"- Claims: {len(claim_rows) - len(failed_claims)}/{len(claim_rows)} found on the source page")
            for c in failed_claims:
                state = ("DEAD source" if c["result"] == "dead" else "page not readable") \
                    if c["found"] is None else "NOT FOUND"
                print(f"  - {state}: '{c['expect']}' at {c['url']}")
        if foot:
            issues = {k: v for k, v in foot.items() if v}
            print(f"- Footnotes: {'clean' if not issues else issues}")
        print("\nBlocked pages and 'not found' numbers need a human or WebFetch look: the figure may sit "
              "in a PDF, a table image or behind a paywall. Never keep a figure you could not confirm "
              "without labelling it unverified.")
    failed = ([l for l in bad if l["result"] != BLOCKED]
              or [c for c in failed_claims if c["result"] != BLOCKED]
              or (foot and any(foot.values())))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
