# Contributing

[STANDARD.md](./STANDARD.md) says how plugins and skills are built. [AGENTS.md](./AGENTS.md) holds the comment rules.
This file says how a change reaches `main`.

## Every change
1. Work on a branch. Nothing is committed straight to `main`.
2. Turn on the client-name and credential guards once per clone: `git config core.hooksPath .githooks`. The
   name guard needs the private denylist, and refuses every commit without it. No access to the private repo?
   Leave the hooks off and run `bash scripts/scan-credentials.sh --staged` before each commit. A maintainer runs
   the name scan before merging.
3. A change to a plugin bumps `version` in its `plugin.json` and adds the matching `CHANGELOG.md` entry.
   A lockfile change counts when the plugin installs from it. Copy a changed `description` to
   `.claude-plugin/marketplace.json` word for word.
4. A bug fix comes with a test that fails without it. Never skip or loosen a test to get a green run.
5. Open a pull request and fill in the template. CI must pass, and someone other than the author reviews it.
   With only one maintainer available, the result of `/cklph-os:review`, recorded in the pull request, stands in
   for that review.

## Changes that need a closer review
Hooks, anything that runs a shell or talks to a network, `.github/`, and `scripts/`. Run
`/cklph-os:review` at red-team intensity and put the result in the pull request.

## Dependencies
GitHub Actions are pinned to a commit SHA. npm packages install from the lockfile with `npm ci`. Dependabot
opens the updates, and each one goes through the same pull request steps.

## Emergency change
When a live security problem cannot wait for a review, the maintainer may merge once CI passes. Say why in the
pull request, and get it reviewed within one working day.

## Undoing a change
Revert the pull request and bump the version again. Installs update only when the version number goes up.
