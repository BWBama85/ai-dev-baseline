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

It reads the project's open issues with their parents, sub-issues and blocking links, `/plan`'s
mark and the release goals (open milestones named for a version), the open pull requests and
branches that belong to them, the `Release` line of the project's block, and what has merged
since the last release. Every line it prints starts with its kind:

- `next:` the recommendation, as the command to run: `/implement <issue>`, `/plan <issue>`,
  `/release <version>`, or `nothing`.
- `why:` the reason, in a sentence.
- `layer:` where the recommendation is a stack, each layer bottom first, and whether it has
  merged, has an open pull request, has a branch, or is not started.
- `ready:` what else can be taken up, in order, one line each.
- `blocked:` what waits, and on which issues.
- `elsewhere:` a sub-issue in another repository, which is left out here as `/implement` leaves
  it out.
- `close:` a parent whose sub-issues are all closed, ready to close.

The order it follows: work that is started and unfinished comes first, then a release that is
due, then the current release goal's issues (the open milestone with the lowest version above
the last release), later goals in version order, and issues in no goal, the oldest first within
each. A parent whose open sub-issues are its layers is one piece of work, offered as the parent.
An issue that blocks another is offered no later than the one it blocks. An issue without
`/plan`'s mark is offered to plan, not to build, and so is a stack with a layer without it, as
`/plan <that layer>`. Work that waits on an open issue outside it is not offered until that
issue is closed. So is a stack with a layer that `/plan` split again into layers of its own,
since a stack is built one level down. A release is due where the project's `Release` line is
not `none`, the current goal has no open issue, changes have merged since the last release, and
no started stack still has a layer to merge.

- Exit 1: the tracker could not be read. Say so, with what it printed.
- `next: unknown`: there is no tracker to read here. Where `/plan` wrote a plan file, its first
  layer not yet merged is next; where there is none, say that nothing is recorded.

## 2. Report

Give the recommendation and its reason first, with the command, then the rest as it printed it.
Do not start the work: the owner runs the command.
