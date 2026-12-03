---
name: adopt
description: Set a project up for the baseline workflow. New or existing project, any stack. Adds one marked block to the project's CLAUDE.md and changes nothing else without asking.
argument-hint: [path]
---

# /adopt

Adoption is one block in the project's CLAUDE.md. The rules, the skills and the reviewers are
installed once per machine and update themselves, so a project carries nothing else.

## 1. Look (read-only)

- What the project is: language and tooling, or the system it manages.
- How a change is verified today: test and lint commands, build scripts, CI, or by hand.
- Whether it is a git repository, and whether it has a remote.
- Whether CLAUDE.md exists, and whether it already has a baseline block. If it does, this is a
  refresh: propose only what should change.
- Leftovers from baseline v3: `agents.toml`, `.ai-dev-baseline/`, `.claude/scripts/precommit-gate.sh`,
  `.claude/state/`, and hooks in `.claude/settings.json` that call baseline scripts.

## 2. Choose the check

The check is the one command that says "this change did not break the project", cheap enough to
run once per task. Take it from what the project already has (`npm test`, `cargo test`,
`composer test`, `make check`, `ansible-playbook --check site.yml`, and so on). A v3 `agents.toml`
names it under `[gates]`.

If the project has no automated check, write `Check: none` followed by how a change is verified by
hand. Do not invent a test suite as part of adoption. You may suggest one.

## 3. Show the owner the block, then write it

```markdown
<!-- baseline:start -->
## Baseline

- Check: `<command>`
- Reviewers: codex, gemini

### Lessons

<!-- One line per lesson, twenty at most: rules a past mistake in this project taught. -->
<!-- baseline:end -->
```

After the owner agrees, append it to CLAUDE.md, or create CLAUDE.md holding only this block. On a
refresh, edit the existing block in place and keep its lessons; never add a second block. Touch
nothing else in the file. If the directory is not a git repository, ask before running `git init`;
`/peer-review` needs one.

## 4. v3 leftovers

If `.ai-dev-baseline/upstream.toml` says `mode = "pinned"`, the project carries a vendored v3
install (`.claude/adb/` or `.codex/adb/`, with skills and hooks of its own). That one has its own
uninstaller, `.claude/adb/lib/pinned-install.sh`. Stop and have the owner decide; it is removed
with that uninstaller, not by hand, before the v4 block is added.

Otherwise nothing in v4 reads the leftovers. List what you found and offer to remove it in the
same change. Before removing `.ai-dev-baseline/`, carry over what is still worth having: a rule in
`patterns.md` that still applies becomes a lesson; `decisions.md` is the project's history, so ask
whether to keep it elsewhere. Delete nothing without a yes.

## 5. Verify

- Run the check once. If it fails before you changed any code, report that; it is not yours to
  fix here.
- Run `~/.claude/baseline/bin/baseline doctor` and report which reviewers are usable.

## 6. Land it

Commit on a branch and open a pull request when there is a remote. Report what was added, what
was left alone, and anything the owner still has to decide.
