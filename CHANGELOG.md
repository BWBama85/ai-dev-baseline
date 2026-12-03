# Changelog

Installs follow the newest `v*` tag, so each entry here reaches every project at its next session.

## 4.0.0

A reset. v3 had grown to about 207,000 lines across 240 files; v4 is about a thousand lines and
does one thing: Claude builds, Codex and Gemini review, and findings become lessons.

### What v4 is

- `rules/baseline.md`: one page of rules for every project, loaded from `~/.claude/rules/`.
- `/implement`, `/peer-review`, `/adopt`.
- `baseline review`: starts Codex and Gemini read-only on the current change and returns PASS,
  findings, or incomplete. `baseline update` and `baseline doctor`.
- One SessionStart hook that follows the newest release tag.
- Lessons: at most twenty lines in the project's CLAUDE.md, written as rules, and replaced by a
  check whenever a check can do the job.
- A project's whole footprint is one block in its CLAUDE.md.

### What is gone

- Codex and Gemini as primary agents, their generated skills and root docs, and `scripts/build.sh`.
- `agents.toml`, roles, role dispatch, gate detection, `.ai-dev-baseline/` and the pattern ledger.
- The Stop-hook gates that ran at the end of every turn.
- `/roadmap`, `/cleanup`, `/create-issue`, `/debug`, `/new-release`, `/resolve-pr-threads` and
  `/release`. `/implement-issue` is now `/implement`.
- The pinned install mode, the settings fragment, the command allowlist, repo-settings management.
- `selfcheck.sh`, the mutation harnesses, the nightly workflow and 31 required CI jobs. CI is one
  job that runs shellcheck and `./test.sh`.
- The bash 5.3 floor. Any bash from 3.2 works.

### Upgrading

See "Upgrading from v3" in README.md. Everything through v3.1.1 remains in git history.
