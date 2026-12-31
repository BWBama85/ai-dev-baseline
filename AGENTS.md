# Working on ai-dev-baseline

This repository is the baseline itself: the rules, skills and scripts that one install puts on a
machine and every project uses. README.md says what it does for a user.

## What must stay true

- **Small.** The whole repository should be readable in fifteen minutes. Before adding a file, a
  flag or a mechanism, ask whether one sentence in a skill would do the job. Shell is only for
  what has to be deterministic: installing, updating, and running the review protocol.
- **Add nothing for a failure that has not happened.** v3 reached 207,000 lines by guarding
  hypotheticals, and each guard then needed tests, and those tests needed guards.
- **Neutral.** Nothing in `rules/` or `skills/` may assume a language, a framework, a host such as
  GitHub, or that the project has tests.
- **Claude builds; the reviewers decide.** A reviewer is one executable in `reviewers/`. It is
  handed a prompt, must reply in `prompts/reply.schema.json`, must be unable to write, and must be
  unable to read outside the copy it is given (`reviewers/fence.sh`). `baseline ready` proves each
  for real. Codex reviews. Any other reviewer takes part, beside Codex or in its place, only where
  one of two things names it: the setting the owner makes for a project (`git config
  baseline.reviewers`), or `--reviewers` on the owner's request. Nothing a project's files say
  names a reviewer, and nothing may add one unasked.
- **Runs to the end.** Nothing a skill tells Claude to do may need a permission prompt or an
  answer from the owner, short of the three cases in "Run to the end" in `rules/baseline.md`.
- **One footprint per project:** the block `/adopt` writes into its AGENTS.md, the
  `linguist-generated` marks it adds to `.gitattributes` for generated files, and the changes the
  CI standards need in the GitHub Actions workflows it already has. What `/adopt` does not change
  itself goes in the project's tracker, as issues.
- **The installer owns only** symlinks into this clone, its hook entries (the update hook, the hook
  that hides keys from sessions, the memory hook on macOS, and the hooks that record Claude's time
  where the owner turned those on), and its no-prompt entries.

## Layout

| Path | What |
|---|---|
| `rules/baseline.md` | The rules loaded in every session of every project; a reviewer is shown their "CI" section |
| `rules/lessons.md` | Lessons that hold in every project; loaded by Claude and shown to reviewers |
| `skills/<name>/SKILL.md` | `/plan`, `/research`, `/implement`, `/peer-review`, `/adopt`, `/release`, `/next` |
| `prompts/review.md`, `prompts/reply.schema.json` | What a reviewer is told, and the shape of its reply |
| `prompts/research.md`, `prompts/research.schema.json` | What a reviewer is told when it is asked a research question, and the shape of its answers |
| `reviewers/<name>` | One adapter per reviewer: `codex`, which reviews unless others are named, and `gemini` and `pi`, which review where they are named |
| `reviewers/fence.sh` | What a reviewer can read and write on the disk; every adapter starts its CLI inside it |
| `bin/baseline` | `ready`, `review`, `research`, `approved`, `pr`, `usage`, `load`, `guard`, `answer`, `next`, `update`, `doctor`, `version` |
| `bin/memory` | What `baseline load` and `baseline guard` run: tells which session each of the Mac's processes belongs to, and stops the command that is about to use up its memory |
| `hooks/session-start.sh` | Calls `baseline update`, throttled |
| `hooks/record-time.sh` | Appends one line when a turn starts or ends and when Claude waits for the owner, where the owner turned recording on, and starts the owner's tracker |
| `hooks/memory.sh` | On macOS, before a shell command: starts the memory guard, and tells a session what it stopped |
| `hooks/hide-keys.pl` | Puts a mark in place of each key in what a command or a file read shows, before the session sees it |
| `bin/watch-releases`, `.github/workflows/watch.yml` | Once a day, lists new releases of the four CLIs in one issue |
| `allowed_signers` | The public keys an install takes a release from |
| `install.sh`, `uninstall.sh` | Links into `~/.claude`, and into Pi's agent directory where Pi is installed, settings entries, and their removal |
| `test.sh` | Every test, in parts that run side by side; `./test.sh <part>` runs one |

## Adding a reviewer

Add an executable `reviewers/<name>` that honours the contract in the header of
`reviewers/codex`, its name in lower-case letters, digits and hyphens, and starts its CLI inside the
fence of `reviewers/fence.sh`, and run `baseline doctor --probe`.
It reviews where it is named: in a project's `baseline.reviewers` setting, or with
`--reviewers`. The majority rule counts however many reviewers there are.

## Releasing

Installs follow the newest `v*` tag that has no hyphen, not `main`: that tag is what "a new
release" means, and every project picks it up the next time work starts there. `/release` cuts
one (`Release: tag` in the block below): it bumps `VERSION` and adds the `CHANGELOG.md` entry in
a pull request, and once that has merged tags the commit its step 5 names. A tag with a hyphen
(`v4.1.0-rc.1`) is a pre-release that no install follows.

Every release tag is signed: an install refuses any other, and checks it against the
`allowed_signers` of the release it is on. The private key is a file on the owner's machine, not
in this repository. With these settings in the clone, the tag command of `/release` step 5 signs
by itself:

```bash
git config gpg.format ssh
git config user.signingKey ~/.config/ai-dev-baseline/release-signing-key
git config tag.gpgSign true
```

Before the tag is pushed it is checked as an install will check it, against the keys of the last
release. They are read from the tagged commit instead where the last release has no such file, and
for the release that replaces a lost key, which no install can take by itself. `<signers>` is a
new file outside the repository:

```bash
git show <last release>:allowed_signers > <signers>
git -c gpg.ssh.allowedSignersFile=<signers> verify-tag vX.Y.Z
```

A tag that fails this is not pushed, and is no release yet: delete it here, put the signing right
and tag again. Where the key is not on this machine, the release waits for the owner. README.md,
"Signed releases", says how a key is replaced.

Before a release of the baseline is cut, `rules/`, `skills/` and `prompts/review.md`, as they
stand in the commit `/release` step 5 is to tag, are put through Claude Code's prompt audit,
which looks for instructions written for older models, references to what no longer exists, and
contradictions. Claude runs it by loading the bundled `claude-api` skill and following its prompt
audit over those paths; `/doctor prompt-audit <path>` starts the same audit for a person who
types it. A release under which none of those files
changed since the last release skips the audit
(`git diff --quiet <last release> <that commit> -- rules skills prompts/review.md` exits 0).
A new default model in Claude Code calls for the same audit, whether or not those files changed:
it is run for the issue that covers that release of Claude Code ("Agent CLI releases to review"),
over the files as `main` has them, and the comment that closes that issue stands in for the
release's report.
Each thing the audit finds is handled as any change is: filed as an issue the way `/plan` files
one, or left with a reason in the release's report. What it finds does not hold up the release it
was found in. The release's report gives the number of lines in `rules/` and `skills/` beside the
number at the last release (`git grep -c '' <ref> -- rules skills`, summed, at that commit and at
the last release's tag). A part of the audit that Claude cannot run itself, a command only a
person can type among it, is not a step of the release: the report names it, with the command,
as left for a person.
A release that changes what `/adopt` puts in a project raises the `Setup` number in the block
`skills/adopt/SKILL.md` shows, which is where `baseline ready` and `/next` read it from; one that
does not leaves it.
An issue titled `lesson: ...` is a lesson some project found that holds everywhere: fold it into
`rules/lessons.md` in the next release.

<!-- baseline:start -->
## Baseline

- Check: `./test.sh && shellcheck --severity=warning install.sh uninstall.sh bin/baseline bin/watch-releases hooks/session-start.sh hooks/record-time.sh hooks/memory.sh reviewers/codex reviewers/gemini reviewers/pi reviewers/fence.sh test.sh && perl -wc hooks/hide-keys.pl`
- Versions: latest stable
- Merge: auto
- PR review: codex
- Release: tag
- Issues: planned
- Setup: 5

### Lessons

- A script an update can replace while it runs (`bin/baseline`, the hook) is all functions and ends in `main "$@"; exit`, because bash reads a script from disk as it goes.
- A test that needs a temporary directory exits when `mktemp` fails; an empty path turns every `git -C "$dir"` into a write to the real checkout.
- A new check is finished only after it has been seen failing on input it should reject.
- Paths can hold spaces and non-ASCII characters: read file lists from git with `-z`, and quote a path wherever a shell will parse it again.
- For `agy`, neither `--mode plan` nor `--sandbox` is containment: plan mode ends the run on a refused command, and a sandboxed command is retried with the sandbox bypassed. The deny rules in `reviewers/gemini` are what keep it from writing, and `reviewers/fence.sh` from reading outside its copy.
- When a skill says what `bin/baseline` sends a reviewer or keeps between rounds, read the code that does it before writing the sentence (#781).
- When `README.md` or `CHANGELOG.md` sums up a rule a skill states, or what code does, it keeps every condition on it (when, where, unless, up to what size), or it promises what the skill or the code does not (#783, release 4.15.1).
- Claude Code matches a sandbox exclusion or allow rule against the text of the call, so both the `~/` and the full-path spelling are installed, and a `cd`, pipe or redirect in the call defeats them.
- A reviewer CLI can update itself between two runs on the same day. Behaviour that matters is proven by `baseline ready`, not remembered.
- A reviewer's files and the copy it reads live outside the repository and apart from the other reviewers': its CLI loads instruction files from the directories above it, and Gemini can read what sits beside its prompt.
- A claim about Claude Code or a reviewer CLI ("a trailing ` *` matches the bare command") is settled by a headless probe, not by argument.
- For `pi`, the list of tools it is started with is what keeps it from running a command or writing where its fence (`reviewers/fence.sh`) lets its program write: it has no sandbox of its own, and without `--tools` it writes when asked. `--no-approve` keeps a reviewed project's own `.pi` settings, which can add tools, from loading. `-nc` does not cover the owner's `SYSTEM.md` and `APPEND_SYSTEM.md`: each reaches the model unless its own option (`--system-prompt`, `--append-system-prompt`) is given, and given as a full path to a file of the adapter's: Pi reads the argument as a file when the directory it runs in has one of that name.
- A test that pins a skill's rule pins whole sentences, first word to final stop, through `says`, which reads across line breaks: a pin that stops early misses the "do not", the "unless" or the clause after it.
- A skill points to a command's own output for what to do after a failure. It does not restate that output: three rounds of #690 each found a detail a restatement got wrong.
- To leave part of a change out of a git diff, diff against a tree built with that part already as the other side has it. Filtering git's rendered patch, or naming paths to it, broke on renames, submodules, directory/file swaps and the project's own diff settings in turn.
- Read-only means every tool, not the filesystem alone: a reviewer CLI started with the owner's config carries connectors that write to outside services. Ask it for its tool list when its launch flags change.
- Review: do not flag a setup or a sequence nobody has: a remote not named `origin`, a default branch that is neither `main` nor `master`, a git directory that turns read-only while one command runs, another person pushing to or rearranging a stack between two commands, a rebase backwards, a run killed between two of its own commands. A finding needs a way to reach the failure from the documented workflow.
<!-- baseline:end -->
