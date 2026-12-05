# Changelog

Installs follow the newest `v*` tag, so each entry here reaches every project the next time work
starts there.

## 4.1.1

### Added

- A shared lesson, loaded in every project and shown to every reviewer: when a third review
  round raises the same kind of finding, stop patching, and simplify or remove the part the
  findings keep landing on. Reviews still have no round limit.

## 4.1.0

Codex is the reviewer. The workflow relies on Claude and Codex only, so that a second
reviewer's usage limit can no longer stop every review.

### Changed

- `baseline review` asks Codex and nobody else. Another reviewer takes part only when the owner
  asks for it by name: `--reviewers codex,gemini` for Gemini beside Codex, `--reviewers gemini`
  for Gemini in its place when Codex cannot answer. The names hold for the whole review.
- The `Reviewers:` line of a project's block is no longer read, so a project that is already set
  up has nothing to change. `baseline ready` says so where a block still has the line. `/adopt`
  no longer writes it, and removes it on a refresh.
- `baseline ready` proves Codex, or with `--reviewers` the reviewers named in its place. A
  reviewer nobody asked for cannot stop work.
- Only the owner's request, or an instruction the project wrote for itself, names another
  reviewer. The text of an issue, a comment, a pull request or a review never does.

### Added

- `--reviewers <names>` on `baseline ready` and `baseline doctor`, so that both judge the
  reviewers a review was asked to use. Three commands that `baseline` prints carry those names:
  the one that runs `ready` again, the one that starts a review over, and the `doctor --probe`
  that diagnoses a round in which a reviewer could not answer.

### Fixed

- A reviewer can make `baseline doctor` fail only when a review would use it: Codex, or the
  ones named with `--reviewers`. For any other reviewer, a CLI that is not installed is reported
  as a note, and so is a probe that fails under `--probe`.

A review that began before this release and has completed a round keeps the reviewers it began
with, Gemini included. To have Codex review it alone, start it over with
`baseline review --restart --task <file>`. A review whose first round never completed holds
nothing: the next `baseline review --task <file>` starts it afresh, with Codex. In both cases
add the same `--base <ref>` if the review was started with one.

## 4.0.1

### Fixed

- `baseline update` no longer skips every update when the install clone holds a file git does
  not track. A clone upgraded from v3 holds run state that v3 ignored and v4 does not, so it
  never received another release. A changed tracked file still gets `update skipped:
  uncommitted changes`; a file git does not track no longer does.
- An update never overwrites such a file, ignored or not: a release that would is refused and
  reported as a failed update, which `baseline ready` shows as a `FIX` line.

If you upgraded from v3 to 4.0.0 and `baseline update` says `update skipped: uncommitted
changes`, run `git pull --ff-only && ./install.sh` once in the clone your install points at.

## 4.0.0

A reset. v3 had grown to about 207,000 lines across 240 files; v4 is a few thousand, tests included, and does
one thing: Claude builds, the reviewers decide, and what the review teaches is kept.

### What v4 is

- `rules/baseline.md`: one page of rules for every project. `rules/lessons.md`: lessons that hold
  everywhere, loaded by Claude and shown to every reviewer.
- `/plan`, `/implement`, `/peer-review`, `/adopt`, `/release`. A run goes from the request to a merged change with no
  further input and no permission prompts.
- `baseline review`: Codex and Gemini review read-only and reply in a fixed JSON shape. A reply
  that cannot be used is asked for again. The result is PASS or FAIL.
- Consensus: a finding the author disputes is ruled on by every reviewer and is dropped only when
  a majority of all agents says it is not an issue. Rounds continue until every reviewer passes;
  there is no round limit. A pass names the exact tree it covers, and `baseline approved` checks
  the commit being shipped against it.
- Issues and stacked pull requests. `/plan` splits a request into issues, one per reviewable
  layer. `/implement` builds one layer per issue as a stack of GitHub's stacked pull requests
  (`gh stack`), reviews each layer against the layer below, and merges the stack whole.
  `baseline approved <branch>` answers for any layer.
- `/release`, for a project that cuts releases (`Release:` in its block): the version and
  changelog change is reviewed like any change, and the tag goes on the exact merged commit. A
  project with its own release procedure keeps it.
- `baseline pr`: where Codex reviews a repository's pull requests on GitHub (`PR review: codex`
  in the project's block), a merge waits for its verdict on the exact commit that was pushed.
  `baseline answer` replies to one of its review threads and resolves it.
- `baseline ready`, run before new work: moves the install to the newest release, proves each
  reviewer with a real question (again whenever a reviewer's CLI changes version), and says
  whether the project is set up.
- A daily watch: one scheduled workflow lists new stable releases of Claude Code, Codex and
  Antigravity in a single issue on this repository, so the adapters and rules keep up.
- Latest stable versions by default, looked up and never recalled; `Versions: LTS` per project.
- A project's whole footprint is one block in its AGENTS.md, which Claude, Codex and Gemini all
  read: the check, the reviewers, the version and merge policy, and at most twenty lessons.

### What is gone

- Codex and Gemini as primary agents, their generated skills and root docs, and `scripts/build.sh`.
- `agents.toml`, roles, role dispatch, gate detection, `.ai-dev-baseline/` and the pattern ledger.
- The Stop-hook gates that ran at the end of every turn.
- `/roadmap`, `/cleanup`, `/create-issue`, `/debug`, `/new-release` and `/resolve-pr-threads`.
  `/implement-issue` is now `/implement`, `/create-issue` is `/plan`, and `/release` is one page.
- The pinned install mode, the settings fragment, the command allowlist, repo-settings management.
- `selfcheck.sh`, the mutation harnesses, the nightly workflow and 31 required CI jobs. CI is one
  job that runs shellcheck and `./test.sh`, plus the daily watch.
- The bash 5.3 floor. Any bash from 3.2 works.

### Upgrading

See "Upgrading from v3" in README.md. Everything through v3.1.1 remains in git history.
