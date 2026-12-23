# Changelog

All notable changes to `cklph-wp` are documented here.
Format: [Keep a Changelog](https://keepachangelog.com); versioning follows [SemVer](https://semver.org).

## [0.4.0] — 2026-12-23

### Security
- **`./.cklph-wp` is read as data, not sourced.** It comes with the project, so any `cwp` command in
  someone else's folder ran their shell code. `cwp` now takes only `KEY=VALUE` lines for
  `CKLPH_WP_HOST`, `CKLPH_WP_MUX`, `CKLPH_WP_PERSIST` and `CKLPH_WP_MAXLIFE`, and exits 2 on anything
  else. Export other variables, `CKLPH_WP_CM` included, in your shell.
- A host that starts with `-` is rejected: ssh reads it as an option. The watchdog gets its values as
  arguments instead of spliced into a command string.
- **The project file cannot redirect or loosen your connection.** A `CKLPH_WP_HOST` in `./.cklph-wp` that
  differs from the exported one exits 2. `CKLPH_WP_PERSIST` and `CKLPH_WP_MAXLIFE` from the file can only
  lower the limits (90s and 600s, or what you exported). An exported `CKLPH_WP_MUX` wins over the file,
  an empty one included.

### Added
- `meta-read --json` and `meta-write --json` read and write array (serialized) meta. An array that holds
  PHP objects is refused, because JSON would turn them into arrays. Whole-number floats come back as
  integers (`1.0` becomes `1`).
- `meta-write --allow-empty`, for when you do want to blank a value.

### Fixed
- **`meta-write` could blank a page and exit 0.** A payload the gateway dropped was written as an empty
  value. The server now checks the byte count before it writes, reads the value back, and `cwp` exits 2
  unless the server confirms. An empty or whitespace-only local file is refused without `--allow-empty`,
  and `meta-read --json` exits 2 instead of saving an empty file.
- Plain `meta-read` printed a PHP dump for an array, and `meta-write` then replaced the array with that
  text. Both now stop and name `--json`.
- `put` says the file is missing when the remote size check fails, instead of exiting with no message.

## [0.3.2] — 2026-11-25

### Fixed
- **`cwp put` lost binary files without an error.** Flywheel's SSH gateway drops raw binary sent on
  stdin: `ssh` exits 0 and no file is written, even at 1 MB. `put` printed "uploaded" anyway. It now
  sends base64 and decodes on the server (`base64 -d`), then reads the remote size back and exits 2
  with "upload incomplete" if it does not match. Verified live on Flywheel with a 40 MB random binary
  (hash match). Tests cover the byte-exact round trip and a gateway that drops the payload; both
  fail against the old `put`.

## [0.3.1] — 2026-10-27

### Fixed
- **Remote-shell quoting.** `cwp wp <args>` joined its arguments into one string that the remote shell
  re-split, so `--post_title='Two Words'` set the title to "Two" and any `cwp wp eval '...(...)'` was a
  shell syntax error. Each argument is now POSIX-single-quoted (`_q`, portable to any remote `sh`),
  so arguments arrive exactly as typed locally. `cwp eval` uses the same quoting, so PHP containing a
  single quote now works. Behavior change only for callers that relied on the remote shell
  re-interpreting arguments (no documented example did).
- **`meta-read` / `meta-write` / `put` injection.** The meta key and the remote path went into the
  remote command unquoted (a key like `x;touch y` ran `touch` remotely). Keys must now match
  `[A-Za-z0-9_.:-]+`; the `put` path is quoted.
- **`.cklph-wp` file vs directory.** `site-profile` wrote `./.cklph-wp/site-profile.md`, which turns
  `./.cklph-wp` into a directory, and then `cwp` silently loaded no config. The config stays the FILE
  `./.cklph-wp`; per-site notes move to `./.cklph-wp.d/` (`site-profile.md`, `probe.php`). `cwp` warns
  if it finds a `./.cklph-wp` directory.
- Stale "always multiplexed" wording in the `cwp` header and help, README, `wp-connect` and
  `hosting-gotchas` now matches the 0.3.0 default (fresh connection per command; `CKLPH_WP_MUX=1` for
  bounded multiplexing).
- Docs use `cwp eval '<php>'` and `"${CLAUDE_PLUGIN_ROOT}/scripts/cwp"`; the README says how to put
  `cwp` on PATH for other plugins. `version-docs` section 2 is now the single home for "read control
  names from the installed source". README heading no longer carries a stale version number.
- **`CKLPH_WP_MUX` is strict.** Multiplexing turns on only for exactly `CKLPH_WP_MUX=1`. Before, any
  non-empty value (including `0`) enabled it; now unset, empty, `0` or anything else keeps the
  no-shared-socket default, and an unrecognized value prints a warning. `CKLPH_WP_PERSIST` and
  `CKLPH_WP_MAXLIFE` must be whole seconds greater than 0, checked before they are passed to
  OpenSSH (`ControlPersist`) and the watchdog (`sleep`) respectively. `0` is rejected for both:
  OpenSSH reads `ControlPersist=0` as "keep the master forever", which would defeat the idle-close.
- Meta keys may not start with `-` (wp-cli would read `--debug` as an option, not a key).
- Local checks with a fake `ssh` on PATH (MUX values, PERSIST/MAXLIFE validation, key validation and
  the quoted key reaching ssh): `bash tests/cwp.test.sh`. The checks pin PERSIST/MAXLIFE, so values
  exported in the caller's shell do not change the result.
- Every runnable example in this plugin's skills calls `"${CLAUDE_PLUGIN_ROOT}/scripts/cwp"` (quoted, so
  an install path containing spaces still works); the README
  fallback is the absolute install path (`scripts/cwp` alone only works from the plugin dir).

## [0.3.0] — 2026-06-09

### Changed (security default)
- **No shared SSH socket is now the DEFAULT.** `cwp` opens a fresh connection per command and closes
  it — nothing persists for another same-user process to ride. Multiplexing is now **opt-in** via
  `CKLPH_WP_MUX=1` (still security-bounded: idle-close 90s, hard cap 600s w/ rotate, watchdog). The
  `CKLPH_WP_NOMUX` flag is gone (no-mux is the default; set `CKLPH_WP_MUX=1` for the old behavior).
  Trade-off: per-command connections are slower and can hit managed-host rate limits on bursts — set
  `CKLPH_WP_MUX=1` (e.g. in `./.cklph-wp`) on a trusted machine when you need throughput. Verified:
  default creates no socket; `CKLPH_WP_MUX=1` mode unaffected.
- `wp-connect` reframed around the secure default + the UID-is-the-boundary explanation.

## [0.2.2] — 2026-06-09

### Security
- **`CKLPH_WP_NOMUX=1` mode** — no shared control socket at all: every command opens its own
  connection and closes it, so nothing persists for another same-user process to ride. This is the
  only way to truly eliminate the shared-socket interception vector (a `ControlMaster` socket can't be
  locked to a single process — Unix sockets are UID-scoped only). `ControlMaster=no` overrides any mux
  in `~/.ssh/config`. Verified: creates no socket; regular mux mode unaffected.
- `wp-connect` documents the UID-boundary reality and the strongest local posture (NOMUX + `ssh-add -c`
  agent confirmation + `ssh-add -t` key expiry + not running untrusted code as your user).

## [0.2.1] — 2026-06-09

### Security
- **Bounded the multiplexed SSH master** — a long-lived authenticated control socket is a standing
  risk (same-user processes can ride it with no re-auth; a compromised machine = a live pipe to the
  host). Replaced the 4h persist with: idle-close `CKLPH_WP_PERSIST` (default **90s**), a hard
  lifetime cap `CKLPH_WP_MAXLIFE` (default **600s**) that **rotates** the connection (close + reopen
  with fresh auth) past the cap, and a **background watchdog** that force-closes the master at the cap
  even if `cwp` is never run again (then cleans up the socket).
- `cwp status` now reports connection **age** and time until rotate/close; `cwp down` closes and
  removes the socket + sidecar files. `wp-connect` documents the model and says to `cwp down` when done.
- Deterministic per-host control path so lifetime can be tracked. Verified live (watchdog force-closes
  after the cap with no activity; reopens cleanly).

## [0.2.0] — 2026-06-09

### Added
- **`site-profile` skill** — per-project knowledge base. Probe a site once into a committed
  `.cklph-wp/site-profile.md` (versions, plugins, post types, taxonomies, custom fields, data
  structures, quirks, which templates actually render), read it at task start, keep it updated.
  Includes `references/profile-template.md` and the ACF/custom-field probe pattern.
- **`version-docs` skill** — write code for the *installed* versions: read the installed source as
  ground truth (control names, hooks, signatures), pull version-pinned docs (Context7 / WebFetch),
  verify on the install. Don't code WP/Elementor/Woo/ACF APIs from memory.
- **`cwp profile`** command — emits the markdown baseline for the site profile.

### Changed
- **`cwp` enforces SSH multiplexing itself** — `ControlMaster=auto` + `ControlPersist=4h`
  (`CKLPH_WP_PERSIST`) + `ServerAliveInterval` on every call, so one connection stays open and you
  don't time out mid-task. No longer depends on the `~/.ssh/config` alias defining it.
- **New `cwp up` / `cwp status` / `cwp down`** — open / check / close the kept-open master.
- `wp-connect` updated: the SSH alias now only needs identity; multiplexing is enforced by the wrapper.

## [0.1.0] — 2026-06-09

### Added
- Initial release, distilled from Flywheel/WP Engine client work.
- `wp-connect` skill — multiplexed SSH alias, slug/agent troubleshooting, the `cwp` wrapper.
- `wp-connect/references/hosting-gotchas.md` — restricted shell (no `&&`/`scp`), `/tmp` not shared vs
  shared webroot, protected `_*` meta + `wp_slash`, `data:` URI stripping, CDN cache-busting.
- `wp-data` skill — inspect/create/update posts, protected/large/serialized meta via streamed write,
  seeding content (e.g. WooCommerce reviews) through a webroot-hosted PHP eval-file.
- `scripts/cwp` — env-driven (`CKLPH_WP_HOST`) wp-cli wrapper with protected-safe `meta-write`
  (base64 over stdin + `wp_slash`), `put` (webroot upload), `eval`, and raw passthrough.
