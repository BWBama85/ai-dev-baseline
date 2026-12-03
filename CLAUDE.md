# Working on ai-dev-baseline

This repository is the baseline itself: the rules, skills and scripts that one install puts on a
machine and every project uses. README.md says what it does for a user.

## What must stay true

- **Small.** The whole repository should be readable in ten minutes. Before adding a file, a flag
  or a mechanism, ask whether one sentence in a skill would do the job. Shell is only for what has
  to be deterministic: installing, updating, and starting the reviewers.
- **Add nothing for a failure that has not happened.** v3 reached 207,000 lines by guarding
  hypotheticals, and each guard then needed tests, and those tests needed guards.
- **Neutral.** Nothing in `rules/` or `skills/` may assume a language, a framework, a host such as
  GitHub, or that the project has tests.
- **Claude builds; Codex and Gemini review.** Reviewers are handed a prompt. Nothing is installed
  for them and they never write.
- **One footprint per project:** the block `/adopt` writes into its CLAUDE.md. No generated files,
  no config parser, no project state.
- **The installer owns only symlinks into this clone and its own hook entry.**

## Layout

| Path | What |
|---|---|
| `rules/baseline.md` | The rules loaded in every session of every project |
| `skills/<name>/SKILL.md` | `/implement`, `/peer-review`, `/adopt` |
| `prompts/review.md` | What a reviewer is told, and the reply format `baseline review` parses |
| `bin/baseline` | `review`, `update`, `doctor` |
| `hooks/session-start.sh` | Calls `baseline update`, throttled |
| `install.sh`, `uninstall.sh` | Links, the hook entry, and removal of both |
| `test.sh` | Every test |

## Releasing

Installs follow the newest `v*` tag, not `main`. To release: bump `VERSION` and add the
`CHANGELOG.md` entry in a pull request, merge it, tag the merge commit `vX.Y.Z`, push the tag.

<!-- baseline:start -->
## Baseline

- Check: `./test.sh && shellcheck --severity=warning install.sh uninstall.sh bin/baseline hooks/session-start.sh test.sh`
- Reviewers: codex, gemini

### Lessons

- A script an update can replace while it runs (`bin/baseline`, the hook) is all functions and ends in `main "$@"; exit`, because bash reads a script from disk as it goes.
- A test that needs a temporary directory exits when `mktemp` fails; an empty path turns every `git -C "$dir"` into a write to the real checkout.
- A new check is finished only after it has been seen failing on input it should reject.
- Paths can hold spaces and non-ASCII characters: read file lists from git with `-z`, and quote a path wherever a shell will parse it again.
- A reviewer CLI's read-only mode is proven by probing it, never taken from its help text: plain `agy -p` writes files, and `agy --mode plan` answers a refused shell command with an empty reply.
<!-- baseline:end -->
