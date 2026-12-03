# ai-dev-baseline

One development workflow for every project on your machine: **Claude builds, Codex and Gemini
review, and what the reviewers catch becomes a lesson.**

It is deliberately small. There is one page of rules, three skills, one script and one hook, about
1,300 lines in all with its tests, and you can read the whole thing in ten minutes.

## The loop

```
you ──▶ Claude: understand ▶ build ▶ check ──▶ Codex ─┐
                    ▲                          Gemini ─┤
                    │                                  ▼
                    └──── fix, or answer ◀── findings, or PASS ──▶ ship ▶ learn
```

1. **Claude** does the work: reads the task and the code, makes the smallest change that meets the
   goal, and runs the project's check once.
2. **Codex and Gemini** each review the change independently. Codex runs in its read-only sandbox
   and Gemini in plan mode, so neither can edit. Each answers `PASS` or a numbered list of
   findings.
3. **Claude** fixes the findings that are right, answers the ones that are wrong, and asks for a
   fresh review. This repeats until both pass. If it has not converged after three rounds, Claude
   stops and asks you.
4. **Claude learns.** For each real finding it adds a check when a check can catch that class of
   mistake, and otherwise one line under `Lessons` in the project's CLAUDE.md. That list is capped
   at twenty lines and is loaded in every session, and the reviewers check against it.

## What gets installed

| Piece | Where | What it is |
|---|---|---|
| Rules | `~/.claude/rules/baseline.md` | The page Claude follows in every project |
| `/implement` | `~/.claude/skills/implement` | A task, from request to a reviewed pull request |
| `/peer-review` | `~/.claude/skills/peer-review` | The review loop and the learning step, usable alone |
| `/adopt` | `~/.claude/skills/adopt` | Sets a project up |
| `baseline` | `~/.claude/baseline/bin/baseline` | `review`, `update`, `doctor` |
| Update hook | one entry in `~/.claude/settings.json` | Follows the newest release |

All of these are symlinks into one clone of this repository. Nothing is installed for Codex or
Gemini: they are handed a prompt when a review runs.

## Install

You need Claude Code, `git`, `jq`, and the reviewers' CLIs signed in: `codex`, and `agy` (the
Antigravity CLI, which is how Gemini is reached). Works on macOS and Linux (WSL included), with
any bash from 3.2.

```bash
git clone https://github.com/BWBama85/ai-dev-baseline ~/Code/ai-dev-baseline
cd ~/Code/ai-dev-baseline
./install.sh
~/.claude/baseline/bin/baseline doctor
```

The installer only creates symlinks that point into the clone, and one hook entry. A file of
yours at a path it wants is reported and left alone. `./uninstall.sh` removes exactly what was
added.

## Adopt a project

Open the project in Claude Code and run `/adopt`. It works on a new or an existing project, and it
adds one block to the project's CLAUDE.md after showing it to you:

```markdown
<!-- baseline:start -->
## Baseline

- Check: `npm test`
- Reviewers: codex, gemini

### Lessons

<!-- baseline:end -->
```

That block is the whole footprint. No config file, no state directory, no per-project hooks and no
CI are added, so adopting cannot break a project, and removing the block undoes it.

`Check` is whatever tells you a change did not break this project:

| Project | Check |
|---|---|
| Rust game | `cargo test && cargo clippy -- -D warnings` |
| PHP website | `composer test` |
| Android app | `./gradlew testDebugUnitTest lint` |
| iOS app | `xcodebuild test -scheme App -destination 'platform=iOS Simulator,name=iPhone 16'` |
| Servers with Ansible | `ansible-lint && ansible-playbook --check site.yml` |
| A server managed by hand | `none: state the change, dry-run it, verify the service afterwards` |

Then work the way you already do: `/implement 42`, or `/implement add rate limiting to the login
form`, or ask for anything and run `/peer-review` before you call it done.

## Staying current

Projects hold no copy of the baseline, so there is nothing to update per project. The install
follows the newest release tag: at session start, at most once every four hours, the hook fetches
and fast-forwards the clone to the newest `v*` tag, then re-runs the installer. It never moves a
clone that has uncommitted changes or sits on a feature branch; it tells you instead.
`baseline update` does the same on demand. A fresh clone sits on `main`, which can be a few merged
changes ahead of the newest release; it joins the release line at the next tag.

## Testing, on purpose light

- The project's own check runs once per task, before review. Nothing runs at the end of every
  turn.
- The baseline adds no CI to your projects. Whatever CI a project has, Claude reads its result and
  diagnoses a failure.
- Review is done by two other models, not by more test machinery. They are asked for concrete
  defects only: no style notes and no wording debates.

## Upgrading from v3

v4 replaces v3 entirely. In the clone your install points at:

```bash
git switch main && git pull --ff-only
./install.sh
```

The v4 installer removes v3's symlinks under `~/.claude`, `~/.codex` and `~/.gemini`, and v3's
five hook entries in `~/.claude/settings.json`, saving the previous settings beside the file as
`settings.json.baseline-backup`. It does not remove anything else v3 wrote. If you applied v3's
command allowlist or sandbox settings and want them taken out as well, run v3's own
`./uninstall.sh` before you pull.

In each project, run `/adopt`. It carries the check command over from `agents.toml` and offers to
remove the v3 files (`agents.toml`, `.ai-dev-baseline/`, `.claude/scripts/`), none of which v4
reads.

## Working on the baseline itself

See [CLAUDE.md](CLAUDE.md). `./test.sh` is the whole test suite and takes seconds.
