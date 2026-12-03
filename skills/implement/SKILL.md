---
name: implement
description: Take a task from request to a reviewed, merged change with no further input. Argument is an issue number or a plain description of the work. Works in any kind of project.
argument-hint: <issue number | what to do>
---

# /implement

This runs from the request to the end without the owner. Decide what you can decide; the
reviewers settle the rest. "Run to the end" in the baseline rules says when to stop for a person.

## 0. Ready

Run this first, exactly as written, with nothing else in the call:

```bash
~/.claude/baseline/bin/baseline ready
```

- A `RELOAD` line: the baseline was just updated. Read this file again from the top.
- Exit 1: each `FIX` line names what is wrong and what to run. Fix it and run `ready` again.
  Work starts only after it prints `READY`.
- `NOT SET UP`: follow `/adopt` first, as its own change, and see it landed on the default branch
  (its step 5) before you branch for this task. Where its step 5 says the adoption stays on its
  own branch (no remote, and a default branch with work in progress), branch for this task from
  the reviewed adoption commit instead, and say in your report where both sets of commits are.
  Either way the task is built on a project that has its check, reviewers and lessons in place.

## 1. Understand

- An issue number: read it from the project's tracker (`gh issue view <n>` on GitHub,
  `glab issue view <n>` on GitLab) and confirm it describes this repository. If it describes
  another codebase, stop and say which.
- Free text: that is the task.
- Read the project's instructions, including the lessons in its baseline block, and the code or
  system you are about to change.
- Write the task file (`mktemp`): what was asked, in the owner's words; what "done" means; and,
  under a heading `Assumptions`, every choice the request left open and how you settled it. The
  reviewers judge the change against this file.

## 2. Branch

Start a branch from the up-to-date default branch, or from the reviewed adoption commit when
step 0 sent you there; in that case the adoption commit is also the `--base` of this task's first
review round, so that the adoption is not reviewed twice. Never work on the default branch. If
the tree holds uncommitted work that is not yours, leave it exactly as it is and do this task in
a separate git worktree.

## 3. Build

Make the smallest change that meets the goal. Where the project has tests, changed behaviour gets
a test. Run targeted tests as you go. Anything you add or upgrade is the latest stable release,
looked up now, unless the project's block says otherwise ("Current by default" in the rules).

A change to a live system is reviewed before it is made. Write a change record first: what will
change and why, the exact commands, the dry-run output, how to undo it, and how you will verify
it. Keep it as a file in a git repository (the infrastructure repository, or a repository of
change records kept for that system), take the record through step 5, and only then run it.
Afterwards add the outcome to the record and take the record through step 5 once more, as a new
review, before it ships. Reviewing the outcome does not repeat the operation.

## 4. Check

Run the project's check once: the `Check:` line in its baseline block, or its evident test or lint
command. If the project has no automated check, verify by hand what you changed and record how.
A failure is diagnosed to its cause and fixed. Do not re-run hoping for green.

## 5. Review

Commit the work, then follow `/peer-review` from its step 1 to its step 4 (read
`~/.claude/skills/peer-review/SKILL.md` if it is not loaded), with the task file from step 1.
It ends only on `PASS`, and `PASS` is for one exact tree. What you ship is that tree:

```bash
~/.claude/baseline/bin/baseline approved
```

Exit 0 names the commit that is exactly what the reviewers passed. Anything else means something
changed after the pass: commit it and start a new review, as `/peer-review` step 4 says.

## 6. Ship

- Only after `baseline approved` exits 0: push the branch and open a pull request, or whatever
  the host calls it. The body says what
  changed, how it was checked, and the review result: reviewers, rounds, and any finding the
  majority dropped. Use a closing keyword such as `Closes #n` only for an issue the change fully
  resolves.
- If the project has CI, wait for its result. Red is diagnosed and fixed, and a fix goes back
  through step 5.
- The pull request may have a reviewer of its own: `PR review: codex` in the block. It reviews
  on the host, and it decides too. Run exactly this call for every pull request, as a background
  task, and act when it finishes. It waits for the verdict, and passes at once where the project
  names no such reviewer:

  ```bash
  ~/.claude/baseline/bin/baseline pr <number>
  ```

  - **Exit 0, `PASS`**: it passed the pull request's current head commit.
  - **Exit 1, `FAIL`**: findings, each a review thread with an id. Where you agree, fix it, take
    the fix through step 5, push, and answer the thread with the commit that fixed it. Where you
    believe it is wrong, leave the code and answer the thread with your reason. An answer is a
    file and one call, which also resolves the thread:
    `~/.claude/baseline/bin/baseline answer <thread-id> <file>`. Then run `baseline pr <number>`
    again, with `--again` when no commit changed. It asks for the new review itself. A finding
    the reviewer raises a second time is fixed, not answered again.
  - **Exit 2, `FAIL`**: it gave no verdict, and its message says which of two things happened.
    The wait ran out: run `baseline pr <number>` again without `--again`, since the review has
    been asked for. GitHub refused or could not be reached: run the same command again, with
    `--again` if you gave it. Only a cause you cannot act on
    (the reviewer is not connected to this repository, a quota) goes to the owner.
- `Merge: auto` in the project's block (the default): merge once the review has passed, CI has
  passed and the pull request's reviewer has passed, all for the commit `baseline approved`
  named, and merge only that commit. Wait until everything the host requires
  is satisfied, then ask for an immediate merge that is conditional on that commit. On GitHub:
  `gh pr merge --squash --match-head-commit <that commit>`, which refuses if anyone has pushed to
  the branch since. Where the repository does not allow squash merges, use the method it does
  allow (`--merge` or `--rebase`) with the same condition. Do not arm a merge for later (`--auto`): the head can move before it fires.
  Where an immediate, conditional merge is not available (a host that cannot condition a merge
  on a commit, or a branch that merges through a queue), do not merge: leave the pull request
  ready and say so. If the head has moved, the new head is reviewed first. Afterwards ask the host
  whether the pull request is merged, and report it as merged only when the host says so.
  `Merge: manual`: stop with the pull request ready.
- With no remote: leave the commits on the branch and say so.

## 7. Report

What changed, how it was verified, the review result, what was merged, anything the project has
fallen behind on, and anything left for a person, with the exact command.
