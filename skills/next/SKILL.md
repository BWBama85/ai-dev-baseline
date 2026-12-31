---
name: next
description: Say what to do next in a project, in one answer the owner can act on. The issue to build with the command that builds it, or that a release is due, or that nothing is left. Reads the tracker and changes nothing. Use when the owner asks what is next.
---

# /next

The answer comes from the tracker, read by one command, so that two sessions give the same one.
Do not work it out from the issues' text, and change nothing: no issue, label, branch or pull
request.

## 1. Ask

Run this, exactly as written:

```bash
~/.claude/baseline/bin/baseline next
```

It reads the open issues with their sub-issues, blocking links, `/plan`'s mark, release goals
(open milestones named for a version), pull requests and branches, the block's `Release` line,
and what has merged since the last release. Every line it prints starts with its kind:

- `next:` the command to run (`/implement <issue>`, `/plan <issue>`, `/release <version>`,
  `/adopt`), or `nothing`; `why:` the reason, in a sentence.
- `layer:` for a stack, each layer bottom first: merged, a pull request, a branch, not started, or
  closed. A layer `closed as not planned` or `closed as a duplicate` was not built, and does not
  make its stack started; one `closed` any other way does.
- `ready:` what else can be taken up, in order; `blocked:` what waits, and on which issues.
- `elsewhere:` a sub-issue in another repository, left out as `/implement` leaves it out.
- `close:` a parent whose sub-issues are all closed, ready to close.

The order it follows: work that is started and unfinished comes first, then a release that is
due, then `/adopt` where the setup on the default branch is older than what `/adopt` now
writes, then the current release goal's issues (the open milestone with the lowest version
above the last release), later goals in version order, and issues in no goal, the oldest first
within each. Where a release is due, work that is started for a later goal comes after
it. An issue that is not started and carries the label `research: later` comes after the rest of its goal, or of the issues in no goal; no other label of research's changes the
order. A parent whose open sub-issues are its layers is one piece of work, offered as the
parent. An issue that blocks another is offered no later than the one it blocks. An issue without
`/plan`'s mark is offered to plan, not to build, and so is a stack with a layer without it, as
`/plan <that layer>`. Work that waits on an open issue outside it is not offered until that
issue is closed. A layer that has sub-issues of its own, open or closed, was split: its own
layers stand in its place, bottom first, with their marks, blocking links and progress. A release is due where the project's `Release` line is not `none`, the
current goal has no open issue, changes have merged since the last release, and no started stack
in no goal still has a layer to merge. A started stack in a later goal does not hold it back.

- Exit 1: the tracker could not be read. Say so, with what it printed.
- `next: unknown`: there is no tracker to read here. Where `/plan` wrote a plan file, its first
  layer not yet merged is next; where there is none, say that nothing is recorded. A `ready:`
  line for `/adopt` there comes after a layer already started and before one that is not.

## 2. Report

Give the recommendation and its reason first, with the command, then the rest as it printed it.
Do not start the work: the owner runs the command.
