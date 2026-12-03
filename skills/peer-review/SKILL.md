---
name: peer-review
description: Have Codex and Gemini independently review the current change, fix what they find, and repeat until both pass. Use before calling any behaviour-changing work done.
argument-hint: [what the change is for]
---

# /peer-review

You wrote the change. Codex and Gemini review it. Each answers PASS or a list of findings.

## 1. Prepare

- Work from inside the project's git repository, with the change on disk. The review covers
  everything that differs from the default branch: commits, staged and unstaged edits.
- `git add` every new file that belongs to the change. Untracked files are never sent to a
  reviewer, so that a stray credentials file cannot leak; the command lists what it left out.
- The review reads the working tree. Commit exactly that afterwards, not a partly staged index.
- Write the task to a file (`mktemp`): what was asked and what "done" means, in the owner's terms.
  Use the issue text or the request itself. The reviewers judge the change against it, so do not
  describe your solution there.
- Reviewers come from the `Reviewers:` line in the project's CLAUDE.md. With no such line, use
  both.

## 2. Run the review

```bash
~/.claude/baseline/bin/baseline review --task "$task" [--notes "$notes"] [codex] [gemini]
```

- This starts the reviewers' own CLIs, which the Bash sandbox blocks. Run it with the sandbox
  disabled.
- It takes minutes. Run it as a background task and act when it finishes. Do not poll it.
- Change nothing in the repository while it runs. A tree that changed during a review makes the
  review incomplete.
- Exit 0: every reviewer passed. Exit 1: findings, printed in full. Exit 2: no findings, but a
  reviewer did not complete (not installed, not signed in, timed out). That is not a pass.

## 3. Handle the findings

Decide each finding on its merits.

- **It is right.** Fix it. Then look for the same mistake elsewhere in the change and fix those
  too; a reviewer usually reports one instance.
- **It is wrong or out of scope.** Leave the code alone. Write one or two lines of why in a notes
  file. The reviewers read it next round.
- **It is right but bigger than the task.** Ask the owner: fix it now, or track it separately.

Then run step 2 again with `--notes`, whether you fixed findings, answered them, or both. If you
changed anything, run the project's check first. Every round is a complete fresh review.

The loop ends when a round finishes with every reviewer on PASS. If three rounds have not got
there, or a reviewer repeats a finding you already answered, stop and bring the open findings to
the owner with your recommendation. Never ship with a finding open on your own authority, and
never drop out of the loop without saying so.

When a reviewer did not complete, the other reviewer's pass still counts as a review. Say plainly
which reviewer is missing and why. Do not report it as two reviews.

## 4. Learn

For each finding you accepted, ask what would have stopped the mistake. Take the first that fits:

1. **A check.** If a test, a lint rule, a type or an assertion can catch this class of mistake,
   add it. That needs no lesson.
2. **A lesson.** If you could make the same kind of mistake in this project again, add one line
   under `### Lessons` in the baseline block of the project's CLAUDE.md. Write the rule for the
   class of mistake, not the story of this one: "Escape user input in every `$wpdb` query", not
   "the search form had an injection bug".
3. **Nothing.** A one-off slip with no general rule teaches nothing. Write nothing.

Keep the list short enough to be read every session:

- Merge a new lesson into an existing one when they overlap.
- Delete a lesson once a check enforces it, or once the code it was about is gone.
- Twenty lines at most. To add another, merge or drop the least useful.
- A lesson that would hold in any project belongs in the baseline's own rules. Tell the owner.

A check you add is part of the change. Run the project's check again, and if anything changed
after the last passing round, other than a lesson line in CLAUDE.md, run one more round before
you report.

An owner correcting you, and a check failing after you believed the work was done, are lessons by
the same procedure. If CLAUDE.md has no baseline block, offer `/adopt`. Do not add the block
unasked.

## 5. Report

Say which reviewers ran, how many rounds it took, the final verdict of each, any finding you
answered instead of fixing (with the reason), and any lesson or check you added.
