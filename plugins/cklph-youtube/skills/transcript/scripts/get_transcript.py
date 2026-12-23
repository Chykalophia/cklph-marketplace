#!/usr/bin/env python3
"""
Fetch a YouTube transcript with an automatic fallback chain.

Usage:
  python3 get_transcript.py <url-or-id> [--lang en,es] [--out FILE] [--timestamps]
  --out defaults to transcript-<video-id>.txt in the current directory, so transcripts of
  different videos never overwrite each other.

Fallback order (stops at first success):
  1. youtube-transcript-api (current 1.x instance API)
  2. youtube-transcript-api via proxy (only if YT_PROXY_HTTPS or YT_PROXY_HTTP is set)
  3. Watch-page scrape -> captionTracks -> timedtext XML
  4. yt-dlp auto/manual subtitles (system CA certs, several player clients,
     cookies if YT_COOKIES_FILE set)
  5. yt-dlp via proxy (only if YT_PROXY_HTTPS or YT_PROXY_HTTP is set)

If all fail from the sandbox (cloud IPs get blocked often), the SKILL.md lists
non-script fallbacks: scraping connectors, browser automation on the user's
own machine, then asking the user to paste.

Exit codes: 0 = success, 2 = no captions exist, 3 = all methods blocked/failed.
Every attempt is logged to stderr so the caller can report what was tried.

Dependencies (youtube-transcript-api, yt-dlp) go into a private virtualenv at
$XDG_CACHE_HOME/cklph-youtube/venv (default ~/.cache/cklph-youtube/venv), never into
the system Python. Override the location with CKLPH_YT_VENV. Only if a venv can't be
created (some sandboxes) does it fall back to installing into the running Python.
"""
import argparse, importlib, importlib.util, json, os, re, shutil, subprocess, sys, glob, tempfile
import urllib.parse, urllib.request

def proxy_url():
    """One proxy for both schemes: HTTPS wins, HTTP alone is enough."""
    return os.environ.get("YT_PROXY_HTTPS") or os.environ.get("YT_PROXY_HTTP")

def user_path(path):
    """Absolute, with ~ expanded: a value from settings.json or .env never passes through a shell."""
    return os.path.abspath(os.path.expanduser(path))

VENV = user_path(os.environ.get("CKLPH_YT_VENV") or os.path.join(
    os.environ.get("XDG_CACHE_HOME") or "~/.cache", "cklph-youtube", "venv"))

def log(msg): print(f"[transcript] {msg}", file=sys.stderr, flush=True)

def in_venv(): return sys.prefix != sys.base_prefix

def run_module(*args):
    """Run `python -m ...` from a fresh empty directory. -m puts the current directory first on sys.path,
    and yt-dlp reads yt-dlp.conf from it, so in the caller's directory a planted pip.py or config would run."""
    with tempfile.TemporaryDirectory(prefix="cklph-yt-cwd-") as cwd:
        return subprocess.run([sys.executable, "-m", *args], capture_output=True, text=True, cwd=cwd)

def venv_ready():
    # venv writes bin/python first and pip's RECORD last, so python alone can be a half-built venv.
    return os.path.exists(os.path.join(VENV, "bin", "python")) and bool(
        glob.glob(os.path.join(glob.escape(VENV), "lib", "python*", "site-packages", "pip-*.dist-info", "RECORD")))

def ensure_venv():
    """Re-exec once inside the private venv, creating it on first use."""
    # Test for OUR venv, not any venv: run from inside a project's venv, it must not install into that one.
    if os.path.realpath(sys.prefix) == os.path.realpath(VENV) or os.environ.get("CKLPH_YT_NO_VENV"): return
    py = os.path.join(VENV, "bin", "python")
    if not venv_ready():
        log(f"creating {VENV}")
        r = run_module("venv", VENV)
        if r.returncode != 0 or not venv_ready():
            log("could not create a venv; installing into the running Python instead")
            os.environ["CKLPH_YT_NO_VENV"] = "1"; return
    os.execv(py, [py, os.path.abspath(__file__)] + sys.argv[1:])

def extract_id(s):
    s = s.strip()
    if re.fullmatch(r"[A-Za-z0-9_-]{11}", s): return s
    for pat in [r"youtu\.be/([A-Za-z0-9_-]{11})", r"[?&]v=([A-Za-z0-9_-]{11})",
                r"/(?:shorts|embed|live|v)/([A-Za-z0-9_-]{11})"]:
        m = re.search(pat, s)
        if m: return m.group(1)
    raise SystemExit(f"Could not parse a video ID from: {s}")

def pip_install(pkg):
    # -U every run keeps yt-dlp current; YouTube breaks old versions often. Harmless inside the private
    # venv. --break-system-packages only on the no-venv fallback, where the Python is a throwaway sandbox.
    cmd = ["pip", "install", "-q", "-U", pkg]
    if not in_venv(): cmd.append("--break-system-packages")
    r = run_module(*cmd)
    importlib.invalidate_caches()
    if r.returncode == 0: return
    why = " | ".join((r.stderr or r.stdout or "").strip().splitlines()[-3:])[:300]
    if importlib.util.find_spec(pkg.replace("-", "_")) is None:
        raise RuntimeError(f"pip could not install {pkg}: {why}")
    log(f"pip could not update {pkg}, using the installed version: {why}")

def metadata(vid):
    try:
        url = f"https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v={vid}&format=json"
        with urllib.request.urlopen(url, timeout=15) as r:
            d = json.load(r); return {"title": d.get("title"), "channel": d.get("author_name")}
    except Exception as e:
        log(f"oEmbed metadata failed ({e.__class__.__name__}); continuing"); return {}

def fmt(segs, timestamps):
    if not timestamps: return " ".join(t for _, t in segs if t)
    out = []
    for start, t in segs:
        m, s = divmod(int(start), 60); h, m = divmod(m, 60)
        out.append(f"[{h:d}:{m:02d}:{s:02d}] {t}" if h else f"[{m:02d}:{s:02d}] {t}")
    return "\n".join(out)

NO_CAPTIONS = "NO_CAPTIONS"

def via_api(vid, langs, proxy=False):
    pip_install("youtube-transcript-api")
    from youtube_transcript_api import YouTubeTranscriptApi
    kwargs = {}
    if proxy:
        from youtube_transcript_api.proxies import GenericProxyConfig
        kwargs["proxy_config"] = GenericProxyConfig(
            http_url=os.environ.get("YT_PROXY_HTTP") or proxy_url(), https_url=proxy_url())
    api = YouTubeTranscriptApi(**kwargs)
    try:
        fetched = api.fetch(vid, languages=langs)
    except Exception as e:
        name = e.__class__.__name__
        if name in ("TranscriptsDisabled",): return NO_CAPTIONS
        if name == "NoTranscriptFound":
            # try any available language, translated to first requested lang if possible
            tl = api.list(vid)
            t = next(iter(tl))
            try: t = t.translate(langs[0])
            except Exception: pass
            fetched = t.fetch()
        else:
            raise
    return [(s.start, s.text.replace("\n", " ")) for s in fetched]

def _vtt_time(line):
    m = re.match(r"(\d+):(\d+):(\d+)\.\d+\s+-->", line) or re.match(r"(\d+):(\d+)\.\d+\s+-->", line)
    if not m: return None
    g = [int(x) for x in m.groups()]
    return g[0]*3600+g[1]*60+g[2] if len(g) == 3 else g[0]*60+g[1]

def parse_vtt(path):
    import html as H
    segs, start, header = [], 0.0, True
    with open(path, encoding="utf-8") as f:
        lines = [l.strip() for l in f.read().splitlines()]
    for i, line in enumerate(lines):
        t = _vtt_time(line)
        if t is not None:
            start, header = t, False; continue
        if not line or header: continue                     # WEBVTT, Kind:, Language: come before the first cue
        if line.startswith("NOTE"): continue
        if i + 1 < len(lines) and _vtt_time(lines[i + 1]) is not None: continue  # cue identifier: the line right above a timing line
        text = H.unescape(re.sub(r"<[^>]+>", "", line)).strip()
        # Auto-subs roll: each cue repeats the previous line or two. Drop only those near repeats, so a
        # line that genuinely recurs later ("Yeah.", a chorus) is kept.
        if text and text not in [t for _, t in segs[-3:]]:
            segs.append((start, text))
    return segs

def pick_vtt(files, langs):
    """The subtitle file for the first --lang that has one: exact code (en), then a variant (en-orig)."""
    def code(f):
        parts = os.path.basename(f).rsplit(".", 2)
        return parts[1] if len(parts) == 3 else ""
    files = sorted(files)
    for l in langs:
        for f in files:
            if code(f) == l: return f
        for f in files:
            if code(f).startswith(l + "-"): return f
    return files[0]

def via_ytdlp(vid, langs, proxy=False):
    tmp = tempfile.mkdtemp(prefix="cklph-yt-")
    try:
        return _ytdlp_into(tmp, vid, langs, proxy)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

def _ytdlp_into(tmp, vid, langs, proxy):
    cookies = os.environ.get("YT_COOKIES_FILE")
    # yt-dlp treats a missing file as an empty one, and the run then ends in an unexplained bot check.
    if cookies and not os.path.isfile(user_path(cookies)):
        raise RuntimeError(f"YT_COOKIES_FILE does not exist: {user_path(cookies)}")
    pip_install("yt-dlp")
    # Run as a module of THIS Python: the venv's yt-dlp is not on PATH.
    base = ["yt_dlp", "--skip-download", "--write-subs", "--write-auto-subs",
            "--sub-langs", ",".join(langs + [l + ".*" for l in langs]), "--sub-format", "vtt",
            "-o", f"{tmp}/%(id)s.%(ext)s", "--no-warnings",
            "--compat-options", "no-certifi"]  # use system CA store (sandbox egress proxies re-sign TLS)
    if cookies: base += ["--cookies", user_path(cookies)]
    if proxy: base += ["--proxy", proxy_url()]
    clients = ["default", "web", "android", "ios", "tv_embedded", "mweb"]
    bots, other = 0, ""  # bot-checked clients; the last non-bot error
    for client in clients:
        args = list(base)
        if client != "default": args += ["--extractor-args", f"youtube:player_client={client}"]
        r = run_module(*args, f"https://www.youtube.com/watch?v={vid}")
        files = glob.glob(f"{tmp}/*.vtt")
        if files:
            log(f"yt-dlp succeeded with player_client={client}")
            return parse_vtt(pick_vtt(files, langs))
        last_err = (r.stderr or r.stdout).strip().splitlines()[-1:] or [""]
        last_err = last_err[0]
        if "sign in to confirm" in last_err.lower():
            # Another player client often gets past a bot check that stopped this one: keep going.
            bots += 1; log(f"yt-dlp player_client={client}: YouTube bot check"); continue
        if "no subtitles" in last_err.lower() or "There are no subtitles" in (r.stdout or ""):
            return NO_CAPTIONS
        other = last_err; log(f"yt-dlp player_client={client} failed: {last_err[:160]}")
    if bots == len(clients):
        raise RuntimeError("yt-dlp: YouTube bot check on every client (needs YT_COOKIES_FILE or a different IP)")
    if bots:
        raise RuntimeError(f"yt-dlp: {bots} of {len(clients)} clients hit a bot check; the rest failed ({other[:160]})")
    raise RuntimeError(f"yt-dlp: all clients failed ({other[:160]})")

def caption_url(base):
    """The caption URL from the page, if it is https on youtube.com. urlopen also opens file:// and any host."""
    url = urllib.parse.urljoin("https://www.youtube.com", base)
    p = urllib.parse.urlsplit(url)
    host = p.hostname or ""
    if p.scheme != "https" or not (host == "youtube.com" or host.endswith(".youtube.com")):
        raise RuntimeError(f"caption URL is not on youtube.com: {url[:100]}")
    return url

def via_watchpage(vid, langs):
    """Scrape captionTracks from the watch page and pull the timedtext XML directly."""
    import html as H
    req = urllib.request.Request(f"https://www.youtube.com/watch?v={vid}&hl=en",
        headers={"User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
                 "(KHTML, like Gecko) Chrome/126 Safari/537.36", "Accept-Language": "en-US,en"})
    page = urllib.request.urlopen(req, timeout=20).read().decode("utf-8", "ignore")
    if "captionTracks" not in page:
        if "playabilityStatus" in page and '"captions"' not in page: return NO_CAPTIONS
        raise RuntimeError("watch page returned no captionTracks (likely bot wall)")
    # raw_decode stops at the matching bracket; a track can hold nested arrays (name.runs).
    tracks, _ = json.JSONDecoder().raw_decode(page, re.search(r'"captionTracks":\s*', page).end())
    pick = next((t for l in langs for t in tracks if t.get("languageCode","").startswith(l)), tracks[0])
    xml = urllib.request.urlopen(caption_url(pick["baseUrl"].replace("\\u0026", "&")), timeout=20).read().decode()
    return [(float(m.group(1)), H.unescape(re.sub(r"<[^>]+>", "", m.group(2))).replace("\n", " "))
            for m in re.finditer(r'<text start="([\d.]+)"[^>]*>(.*?)</text>', xml, re.S)]

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("video"); ap.add_argument("--lang", default="en")
    ap.add_argument("--out", default=None); ap.add_argument("--timestamps", action="store_true")
    a = ap.parse_args()
    vid, langs = extract_id(a.video), [l.strip() for l in a.lang.split(",") if l.strip()]
    a.out = os.path.abspath(a.out or f"transcript-{vid}.txt")
    ensure_venv()
    meta = metadata(vid)
    log(f"video_id={vid} title={meta.get('title')!r} channel={meta.get('channel')!r}")

    has_proxy = bool(proxy_url())
    methods = [("youtube-transcript-api", lambda: via_api(vid, langs))]
    if has_proxy: methods.append(("youtube-transcript-api+proxy", lambda: via_api(vid, langs, True)))
    methods.append(("watch-page-timedtext", lambda: via_watchpage(vid, langs)))
    methods.append(("yt-dlp", lambda: via_ytdlp(vid, langs)))
    if has_proxy: methods.append(("yt-dlp+proxy", lambda: via_ytdlp(vid, langs, True)))

    no_caption_votes, tried = 0, []
    for name, fn in methods:
        log(f"trying {name}...")
        try:
            segs = fn()
        except Exception as e:
            tried.append(f"{name}: {e.__class__.__name__}: {str(e)[:200]}")
            log(f"{name} failed -> {tried[-1]}"); continue
        if segs == NO_CAPTIONS:
            no_caption_votes += 1; tried.append(f"{name}: video reports no captions"); log(tried[-1]); continue
        if not segs:
            tried.append(f"{name}: empty result"); continue
        text = fmt(segs, a.timestamps)
        with open(a.out, "w", encoding="utf-8") as fh:
            fh.write(text)
        print(json.dumps({"status": "ok", "method": name, "video_id": vid, **meta,
                          "chars": len(text), "segments": len(segs), "out": a.out}))
        return 0

    status = "no_captions" if no_caption_votes and no_caption_votes == len(tried) else "blocked_or_failed"
    print(json.dumps({"status": status, "video_id": vid, **meta, "attempts": tried}))
    return 2 if status == "no_captions" else 3

if __name__ == "__main__":
    sys.exit(main())
