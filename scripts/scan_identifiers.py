#!/usr/bin/env python3
"""Fail when a git-tracked file, or its path, names a client from the hashed denylist.

Usage:
  python3 scripts/scan_identifiers.py                  scan every tracked file in the working tree
  python3 scripts/scan_identifiers.py --staged         scan the staged blobs (what the next commit holds)
  python3 scripts/scan_identifiers.py --message FILE   scan a commit message, and who the commit will name
  python3 scripts/scan_identifiers.py --push REMOTE    scan what a push adds. Reads git's pre-push lines on stdin
  python3 scripts/scan_identifiers.py --root DIR       scan another checkout
  python3 scripts/scan_identifiers.py --add "Name"     append the hash of a name to the denylist
  python3 scripts/scan_identifiers.py --add -          same, reading the name from stdin
  python3 scripts/scan_identifiers.py --add ... --local   write to the gitignored local denylist instead

Exit 0 clean, 1 a hit, 2 a denylist is missing (fail closed: a missing list must never pass). The local
list is the only optional one.

Text is lowercased and split into [a-z0-9]+ words. Every run of 1 to 4 consecutive words is joined with
no separator and hashed with sha256, so "Acme Corp", "acme-corp", "AcmeCorp" and "acmecorp.com" all hash
the entry "acmecorp". So do these, which hide a name inside a longer word:
  AcmeCorpWebsite, clientAcmeCorp, acmecorp2   words are also split where the case changes or a digit starts
  acme%20corp                                  a URL escape separates words
  acmecorpstaging.com, getacmecorp.io          in a domain, a word that starts or ends with the name counts
  a name broken over two lines                 reported on the first of them
Paths and symlink targets are read the same way, for every tracked file. The denylist holds only those hex
digests, one per line; '#' starts a comment.

NOT FOUND: a name run into other lowercase text outside a domain (acmecorpstaging, as a project slug), a
misspelled or shortened name, a name of more than 4 words written with spaces, and names inside binary files
or pictures.

--push reads every commit that REMOTE does not have yet: its message, author and committer, the paths it
changes and their contents, plus the names and messages of the tags and branches pushed. A name that a later
commit removes is still in the history, so it is a hit.

Denylists, in order (all that exist are loaded):
  --denylist PATH (repeatable), else $CKLPH_IDENTIFIER_DENYLIST, else
  scripts/.identifier-denylist.sha256 next to this script, else
  ../cklph-marketplace-private/scripts/.identifier-denylist.sha256 beside the scanned checkout (or beside
  its main checkout, for a linked worktree).
  Plus the local list: $CKLPH_IDENTIFIER_DENYLIST_LOCAL, else scripts/.identifier-denylist.local here.

Files where naming clients is the point (an internal ops reference, say) are listed in the scanned
checkout's scripts/.identifier-allow (with --staged, the staged version of it): one path per line, a trailing / for a whole folder, globs allowed.
That file holds paths only, never a name.

Hits print path:line and the matched text; line 0 is the path itself. With $CI set only path:line is
printed, with any name in the path masked, so a CI log never copies the name. Idea from elementalsouls/Claude-BugHunter (MIT), scripts/scan_identifiers.py.
"""
import fnmatch
import functools
import hashlib
import os
import re
import subprocess
import sys

MAX_WORDS = 4
MAX_PARTS = 6        # parts of words, so a 4-word name with a capital or a digit inside still fits
MIN_IN_DOMAIN = 5    # shorter starts and ends of a word match by chance
WORD = re.compile(r"[a-z0-9]+")
PART = re.compile(r"[A-Z]+(?![a-z])|[A-Z]?[a-z]+|[0-9]+")
ESCAPE = re.compile(r"%[0-9A-Fa-f]{2}")
# Only names that end like a real domain, or every `module.method` in code would count.
DOMAIN = re.compile(r"(?:[a-z0-9-]+\.)+(?:com|net|org|io|co|dev|app|ai|us|uk|ca|au|eu|de|info|biz|shop|store|site|"
                    r"online|agency|cloud|tech|health|care|law|xyz|me|tv|pro|studio|design|media|group|local|test)\b")
HEX = re.compile(r"^[0-9a-f]{64}$")
HERE = os.path.dirname(os.path.abspath(__file__))
TRACKED_LIST = ".identifier-denylist.sha256"
LOCAL_LIST = ".identifier-denylist.local"
ALLOW = os.path.join("scripts", ".identifier-allow")
SIBLING = os.path.join("cklph-marketplace-private", "scripts", TRACKED_LIST)


def digest(s):
    return hashlib.sha256(s.encode()).hexdigest()


def normalize(name):
    return "".join(WORD.findall(name.lower()))


def git(root, *args, data=None):
    return subprocess.run(["git", "-C", root, *args], input=data, capture_output=True, check=True).stdout


def sibling_candidates(root):
    """The private checkout beside the scanned one, and beside its main checkout when root is a linked worktree."""
    out = [os.path.join(os.path.dirname(root), SIBLING)]
    try:
        common = git(root, "rev-parse", "--path-format=absolute", "--git-common-dir").decode().strip()
        main = os.path.dirname(common)
        if main != root:
            out.append(os.path.join(os.path.dirname(main), SIBLING))
    except (subprocess.CalledProcessError, OSError):
        pass
    return out


def primary_lists(explicit, root):
    if explicit:
        return explicit
    env = os.environ.get("CKLPH_IDENTIFIER_DENYLIST")
    if env:
        return [env]
    here = os.path.join(HERE, TRACKED_LIST)
    if os.path.isfile(here):
        return [here]
    return [p for p in sibling_candidates(root) if os.path.isfile(p)][:1]


def local_list():
    return os.environ.get("CKLPH_IDENTIFIER_DENYLIST_LOCAL") or os.path.join(HERE, LOCAL_LIST)


def missing_primary(explicit, root):
    """What stops the required denylist from loading, or None. A local list never stands in for it."""
    paths = primary_lists(explicit, root)
    if not paths:
        return "no identifier denylist loaded"
    gone = [p for p in paths if not os.path.isfile(p)]
    return f"no identifier denylist at {', '.join(gone)}" if gone else None


def load(paths):
    hashes, used = set(), []
    for p in paths:
        if not os.path.isfile(p):
            continue
        used.append(p)
        with open(p) as f:
            for n, line in enumerate(f, 1):
                line = line.split("#", 1)[0].strip().lower()
                if not line:
                    continue
                if not HEX.match(line):
                    print(f"FAIL: {p}:{n} is not a sha256 hex digest", file=sys.stderr)
                    sys.exit(2)
                hashes.add(line)
    return hashes, used


def runs(words, longest, hashes):
    """Spans of up to `longest` consecutive (text, start, end) words that spell a listed name."""
    for i in range(len(words)):
        joined = ""
        for j in range(i, min(i + longest, len(words))):
            joined += words[j][0]
            if digest(joined) in hashes:
                yield words[i][1], words[j][2]


def words_in(text):
    return [(m.group(), m.start(), m.end()) for m in WORD.finditer(text)]


@functools.lru_cache(maxsize=4)   # each line is read as itself and as the one after
def flatten(line):
    """(line, its lowercase form, the words of that), with each URL escape blanked out. The length stays the
    same, so spans point into the original: str.lower() makes some characters longer, and those are kept."""
    line = ESCAPE.sub("   ", line)
    low = line.lower()
    if len(low) != len(line):
        low = "".join(c.lower() if len(c.lower()) == 1 else c for c in line)
    return line, low, words_in(low)


def spans_in_line(line, hashes):
    line, low, words = flatten(line)
    found = set(runs(words, MAX_WORDS, hashes))
    parts = [(m.group().lower(), m.start(), m.end()) for m in PART.finditer(line)]
    if len(parts) != len(words):
        found.update(runs(parts, MAX_PARTS, hashes))
    for domain in DOMAIN.finditer(low):
        for word, start, end in words_in(domain.group()):
            start, end = domain.start() + start, domain.start() + end
            for size in range(MIN_IN_DOMAIN, len(word)):
                if digest(word[:size]) in hashes:
                    found.add((start, start + size))
                if digest(word[-size:]) in hashes:
                    found.add((end - size, end))
    return sorted(found)


def hits_over_break(line, following, hashes):
    """Names whose first words end `line` and whose last words start `following`."""
    before, after = flatten(line)[2][1 - MAX_WORDS:], flatten(following)[2][:MAX_WORDS - 1]
    edge = len(before)
    words = [(w, i, i + 1) for i, (w, _, _) in enumerate(before + after)]
    return [" ".join(w for w, _, _ in words[a:b]) for a, b in runs(words, MAX_WORDS, hashes) if a < edge < b]


def hits_in_line(line, hashes):
    return [line[a:b] for a, b in spans_in_line(line, hashes)]


def mask(path, hashes):
    chars = list(path)
    for a, b in spans_in_line(path, hashes):
        chars[a:b] = "*" * (b - a)
    return "".join(chars)


def scan_path(path, hashes, out):
    for match in hits_in_line(path, hashes):
        out.append((path, 0, match))


def scan_text(path, data, hashes, out):
    if b"\0" in data[:8192]:
        return
    lines = data.decode("utf-8", "replace").splitlines()
    for n, line in enumerate(lines, 1):
        for match in hits_in_line(line, hashes) + hits_over_break(line, "".join(lines[n:n + 1]), hashes):
            out.append((path, n, match))


def load_allow(root, rev):
    """The allow list of the working tree (rev None), the index (rev "") or a commit."""
    if rev is not None:
        # The commit is judged by the allow list it holds, so a reviewer sees every exemption.
        rel = ALLOW.replace(os.sep, "/")
        listed = git(root, "ls-tree", rev, "--", rel) if rev else git(root, "ls-files", "--", rel)
        text = git(root, "show", f"{rev}:{rel}").decode() if listed else ""
    else:
        try:
            with open(os.path.join(root, ALLOW)) as f:
                text = f.read()
        except FileNotFoundError:
            text = ""
    return [p for p in (line.split("#", 1)[0].strip() for line in text.splitlines()) if p]


def skipper(root, rev=None):
    allow = load_allow(root, rev)

    def skip(path):
        if os.path.basename(path) in (TRACKED_LIST, LOCAL_LIST):
            return True
        return any(path.startswith(p) if p.endswith("/") else fnmatch.fnmatchcase(path, p) for p in allow)
    return skip


def scan_worktree(root, hashes):
    out, skip = [], skipper(root)
    for path in os.fsdecode(git(root, "ls-files", "-z")).split("\0"):
        if not path or skip(path):
            continue
        scan_path(path, hashes, out)
        full = os.path.join(root, path)
        if os.path.islink(full):
            scan_text(path, os.fsencode(os.readlink(full)), hashes, out)
            continue
        if not os.path.isfile(full):
            continue
        with open(full, "rb") as f:
            scan_text(path, f.read(), hashes, out)
    return out


def scan_staged(root, hashes):
    entries, out, skip = [], [], skipper(root, "")
    for rec in os.fsdecode(git(root, "ls-files", "-s", "-z")).split("\0"):
        if not rec:
            continue
        meta, path = rec.split("\t", 1)
        mode, sha, _ = meta.split()
        if skip(path):
            continue
        scan_path(path, hashes, out)
        if mode != "160000":   # a submodule entry names a commit of another repo, not a blob
            entries.append((path, sha))
    scan_blobs(root, entries, hashes, out)
    return out


def scan_blobs(root, entries, hashes, out):
    """Scan (label, blob id) pairs."""
    if not entries:
        return
    blob = git(root, "cat-file", "--batch", data="".join(s + "\n" for _, s in entries).encode())
    pos = 0
    for path, _ in entries:
        nl = blob.index(b"\n", pos)
        size = int(blob[pos:nl].split()[2])
        scan_text(path, blob[nl + 1:nl + 1 + size], hashes, out)
        pos = nl + 1 + size + 1


def scan_message(root, path, hashes):
    out = []
    with open(path, "rb") as f:
        scan_text("commit message", f.read(), hashes, out)
    for var in ("GIT_AUTHOR_IDENT", "GIT_COMMITTER_IDENT"):
        scan_text(var, git(root, "var", var), hashes, out)
    return out


def scan_push(root, remote, lines, hashes):
    """lines: `<local ref> <local id> <remote ref> <remote id>`, as git gives them to a pre-push hook."""
    out, seen = [], set()
    for line in lines:
        _, local_id, remote_ref, remote_id = line.split()
        if not local_id.strip("0"):
            continue   # deletes the remote ref
        scan_path(remote_ref, hashes, out)
        if git(root, "cat-file", "-t", local_id).strip() == b"tag":
            scan_text(f"tag {remote_ref}", git(root, "cat-file", "tag", local_id), hashes, out)
        known = [f"--remotes={remote}"]
        if remote_id.strip("0") and subprocess.run(["git", "-C", root, "cat-file", "-e", remote_id], capture_output=True).returncode == 0:
            known.append(remote_id)
        commits = git(root, "rev-list", local_id, "--not", *known)
        for sha in commits.decode().split():
            if sha not in seen:
                seen.add(sha)
                text = git(root, "show", "-s", "--format=%an <%ae>%n%cn <%ce>%n%B", sha)
                scan_text(f"commit {sha[:12]}", text, hashes, out)
        # -m: a merge is compared with each parent, so what was typed into the merge itself is read too.
        raw = git(root, "diff-tree", "--stdin", "-r", "-m", "--root", "--no-renames", "--raw", "-z", data=commits)
        skip, sha, entries = skipper(root, local_id), "", {}
        records = iter(os.fsdecode(raw).split("\0"))
        for rec in records:
            if not rec.startswith(":"):
                sha = rec.strip()[:12]
                continue
            path = next(records)
            _, mode, _, blob, _ = rec.split()
            if mode == "000000" or skip(path) or (path, blob) in entries:
                continue
            entries[path, blob] = None if mode == "160000" else f"{path} in commit {sha}"
            scan_path(path, hashes, out)
        scan_blobs(root, [(label, blob) for (_, blob), label in entries.items() if label], hashes, out)
    return out


def add(name, local, explicit, root):
    if name == "-":
        name = sys.stdin.read()
    key = normalize(name)
    if not key:
        sys.exit("FAIL: the name has no letters or digits")
    if len(WORD.findall(name.lower())) > MAX_WORDS:
        print(f"note: only runs of up to {MAX_WORDS} words are hashed; the spaced form of this name will not match")
    if local:
        target = local_list()
    else:
        targets = primary_lists(explicit, root)
        if not targets:
            print("FAIL: no denylist to add to. Run this from cklph-marketplace-private, set "
                  "$CKLPH_IDENTIFIER_DENYLIST, or pass --local.", file=sys.stderr)
            return 2
        target = targets[0]
    h = digest(key)
    existing, _ = load([target])
    if h in existing:
        print(f"already listed in {target}")
        return 0
    with open(target, "a") as f:
        f.write(h + "\n")
    print(f"added 1 hash to {target}")
    return 0


def main(argv):
    staged = local = False
    explicit, name, root, message, remote = [], None, None, None, None
    it = iter(argv)
    for a in it:
        if a == "--staged":
            staged = True
        elif a == "--local":
            local = True
        elif a == "--denylist":
            explicit.append(next(it))
        elif a == "--root":
            root = next(it)
        elif a == "--message":
            message = os.path.abspath(next(it))
        elif a == "--push":
            remote = next(it)
        elif a == "--add":
            name = next(it)
        elif a in ("-h", "--help"):
            print(__doc__.strip())
            return 0
        else:
            print(f"unknown argument: {a}", file=sys.stderr)
            return 2
    try:
        root = git(root or os.getcwd(), "rev-parse", "--show-toplevel").decode().strip()
    except (subprocess.CalledProcessError, OSError):
        print(f"FAIL: {root or os.getcwd()} is not a git checkout", file=sys.stderr)
        return 2
    if name is not None:
        return add(name, local, explicit, root)

    problem = missing_primary(explicit, root)
    hashes, _ = load(primary_lists(explicit, root) + [local_list()])
    if problem or not hashes:
        print(f"FAIL CLOSED: {problem or 'the identifier denylist is empty'}. Set $CKLPH_IDENTIFIER_DENYLIST or check out "
              "cklph-marketplace-private beside this repo.", file=sys.stderr)
        return 2
    try:
        if message:
            hits = scan_message(root, message, hashes)
        elif remote:
            hits = scan_push(root, remote, sys.stdin.read().splitlines(), hashes)
        else:
            hits = scan_staged(root, hashes) if staged else scan_worktree(root, hashes)
    except (subprocess.CalledProcessError, OSError, ValueError) as e:
        print(f"FAIL CLOSED: the scan stopped part way: {e}", file=sys.stderr)
        return 2
    quiet = bool(os.environ.get("CI"))
    for path, n, match in hits:
        line = f"{mask(path, hashes)}:{n}" if quiet else f"{path}:{n}: {match}"
        print(line.encode("utf-8", "replace").decode())
    return 1 if hits else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
