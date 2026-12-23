# Changelog

All notable changes to `cklph-youtube` are documented here.
Format: [Keep a Changelog](https://keepachangelog.com); versioning follows [SemVer](https://semver.org).

## [0.1.1] — 2026-12-23

### Security
- `pip`, `venv` and `yt-dlp` run from an empty directory the script owns. `python -m` puts the current
  directory first on the import path and `yt-dlp` reads `yt-dlp.conf` from it, so a `pip.py` in the
  folder you ran the skill from was executed. `YT_COOKIES_FILE` may still be a relative path.
- The caption URL taken from the watch page must be `https` on `youtube.com`.

### Fixed
- A virtualenv left half-built by a failed or interrupted first run was reused forever, with no pip in
  it. It is now completed, or skipped in favor of the documented fallback.
- `YT_COOKIES_FILE` and `CKLPH_YT_VENV` expand `~` when no shell did, as in `settings.json`. A cookies file
  that does not exist is an error instead of an unexplained bot check.
- A failed `pip install` is reported with pip's own error instead of a later import error.
- The watch-page method reads caption tracks that hold a nested list.
- The skill description is shorter; the trigger phrases stay.

## [0.1.0] — 2026-11-05

### Added
- `transcript`, ported from the claude.ai skill `youtube-transcript`.

### Changed (from the claude.ai version)
- Dependencies install into a private virtualenv instead of `pip install --break-system-packages` into whatever Python ran the script. On a Mac that meant Homebrew's Python; from a project's venv, that project's packages. The script now re-runs itself inside `~/.cache/cklph-youtube/venv`, and keeps the old install only as a fallback where a venv can't be created.
- `yt-dlp` runs as `python -m yt_dlp` from that venv, rather than relying on a `yt-dlp` on PATH.
- The VTT reader closes its file, and drops only rolling repeats: a line that genuinely recurs later
  ("Yeah.") is kept instead of silently lost.
- With several subtitle files, the first `--lang` wins (exact code before variants such as `en-orig`),
  not the alphabetically first file.
- Output goes to `transcript-<video-id>.txt` by default, so transcripts no longer overwrite each other;
  the output file is closed properly, and yt-dlp's temp folder is removed even when it fails.
- `YT_PROXY_HTTP` alone now enables the proxy methods (they needed `YT_PROXY_HTTPS`).
- Captions that are only a number ("2024") are kept; cue identifiers are recognised by the timing line
  under them. HTML entities (`&amp;`, `&#39;`) are decoded.
- A bot check on one yt-dlp player client moves on to the next instead of abandoning all six. The final
  error says how many clients hit a bot check and what the others failed with.
- The skill routes `no_captions` straight to the no-captions guidance, and reads `attempts` before
  treating exit 3 as a block.
- Offline tests in `tests/` (20), each fix included.
