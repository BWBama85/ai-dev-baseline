---
name: implement
description: Take a task from request to a reviewed, shippable change. Argument is an issue number or a plain description of the work. Works in any kind of project.
argument-hint: <issue number | what to do>
---

# /implement

## 1. Understand

- An issue number: read it from the project's tracker (`gh issue view <n>` on GitHub,
  `glab issue view <n>` on GitLab; if you cannot tell where issues live, ask) and confirm it
  describes this repository. If it describes another codebase, stop and say which.
- Free text: that is the task.
- Read the project's CLAUDE.md, including the lessons in its baseline block, and the code or
  system you are about to change.
- Write down, in a few lines, the goal and what "done" means. If something that matters is
  ambiguous, ask the owner now.

## 2. Branch

In a git repository, start a branch from the up-to-date default branch. Never work on the default
branch. If the tree already holds uncommitted work that is not yours, ask before doing anything
with it.

## 3. Build

Make the smallest change that meets the goal. Where the project has tests, changed behaviour gets
a test. Run targeted tests as you go.

A change to a live system is reviewed before it is made. Write a change record first: what will
change and why, the exact commands, the dry-run output, how to undo it, and how you will verify
it. Keep it as a file in a git repository (the infrastructure repository, or a repository of
change records kept for that system), take the record through step 5, and only then run it,
following "Live systems" in the baseline rules. Add the outcome to the record.

## 4. Check

Run the project's check once: the `Check:` line in its CLAUDE.md, or its evident test or lint
command when there is no such line. If the project has no automated check, verify by hand what you
changed and record how.

A failure is diagnosed to its cause and fixed. Do not re-run hoping for green.

## 5. Review

Commit the work, then follow `/peer-review` from its step 1 through its step 4 (read
`~/.claude/skills/peer-review/SKILL.md` if it is not loaded). The task file is what you wrote in
step 1.

Commit every fix and every check the loop produces. What you ship must be what the reviewers
passed: if anything changed after the last passing round, other than a lesson line added to
CLAUDE.md, run the check and one more round first.

## 6. Ship

- With a remote: push the branch and open a pull request, or whatever the host calls it. The body
  says what changed, how it was checked, and the review result (reviewers, rounds, verdicts). Use
  a closing keyword such as `Closes #n` only for an issue the change fully resolves.
- If the project has CI, read its result on the pull request once it finishes. Red is diagnosed.
- Merging is the owner's, unless the project's CLAUDE.md says otherwise.
- With no remote: leave the commits on the branch and say so.

## 7. Report

What changed, how it was verified, the review result, anything left open and who decides it.
