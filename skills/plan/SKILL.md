---
name: plan
description: Turn a request into issues sized for stacked pull requests, one issue per reviewable layer, in order. Use for work larger than one small change, to split an issue that is too big, to file work for later, or to go through a project's existing open issues and size each one. /implement runs it for you when given plain text, or an issue that does not carry its mark.
argument-hint: <what is wanted | issue number to split | existing issues>
---

# /plan

An issue is one layer of work: one branch, one pull request, one review. A reviewer who is shown
one small change finds what is wrong with it; shown a large one, they find something different
every time and the review never settles. So the plan decides how well everything after it goes.

Do this without asking. Where the request leaves a choice open, settle it and write it in the
issue under `Assumptions`.

Every issue this skill files or sizes, a parent included, gets two things:

- **The mark:** the label `planned`, which says the issue has been sized and can be built. A
  tool can read it without judging the issue's text. Where the tracker has no such label yet,
  create it first: `gh label create planned --description "Sized as layers by /plan"`. On a host
  without labels, the mark is the issue body's last line, `Planned by /plan.`
- **A release goal:** an open milestone named for a version, such as `v4.7.0`, in the scheme of
  the project's version tags. Work for the next release goes in the open milestone with the
  lowest version above the last release. Where there is none, create it, named for the version
  that the work it will hold calls for after the last release, by the rule of `/release` step 3
  (`v0.1.0` where there is no release yet):
  `gh api "repos/{owner}/{repo}/milestones" -f title=<version>`. Work for later goes in a later
  one. A stack's parent and its layers go in the same milestone. Where the project's block says
  `Release: none`, or the tracker has no milestones, leave this out.

## 1. Understand

- Read the request, or the issue you were asked to split, and confirm it describes this
  repository. The commands here are GitHub's (`gh issue view <n>`); on another host use its own
  tracker (`glab issue view <n>` on GitLab) for each step.
- Asked to research a request as well, follow `/research` first (read
  `~/.claude/skills/research/SKILL.md` if it is not loaded) and plan from what that found.
- Read the code or system it changes. A plan made without reading it is a guess.
- Search the tracker before filing anything, so that nothing is filed twice:
  `gh issue list --state open --search "<key words>"`.
- An issue that carries the mark has been sized already: report it, with its layers where it is a
  parent, and the command that builds it as step 4 writes it, and stop. The one exception is an
  issue you were asked to split because it turned out, before it was built, to be too large for
  one review, because its review refused it or stopped, or because its branch already exists and
  is larger than step 2 allows a layer: that goes on at step 2, and step 3 says how a branch that
  already exists is split.
- Asked for the project's existing issues, or for an issue that does not carry the mark, go on at
  step 5.

## 2. Split it into layers

Most requests are one layer. Do not split for the sake of it. Split when the change has parts a
reviewer would want to judge separately, using these rules:

- **One concern per layer.** A refactor that makes room for a change is its own layer, below the
  change. A behaviour change and a rename never share one.
- **Small enough to hold in mind.** Aim for under about 300 changed lines, not counting generated
  files, lockfiles and pure moves. A layer that will pass about 1,000 is split again:
  `baseline review` refuses a change over 1,000 before any reviewer sees it, and says so over 300.
- **Few enough files to hold in mind.** A layer that must touch six or more files is split too,
  however few its lines. Files count as the lines do: a test file counts, and generated files,
  lockfiles and pure moves do not. A layer that cannot be split, because the project would not
  work after one of its parts without the others, has under `Done means` at least one line for
  each part of it.
- **The project works after every layer.** Its check passes with that layer and the ones below
  it, without the ones above. Tests travel with the code they test.
- **Ordered by what depends on what.** What the rest builds on goes at the bottom: a data shape
  before the logic that uses it, the logic before the interface on top of it.
- **Only what depends on each other is stacked.** Work that could land in any order is not a
  layer of this stack. Give it its own issue, and it gets its own pull request.

## 3. Write the issues

One issue per layer. The title is the outcome, in plain words. The body:

```markdown
## Goal

What is wanted and why, in the owner's terms.

## Done means

- Each line names what to run, open or read, and what it shows when the layer is done.

## Scope

What this layer changes, and what it leaves to which later layer.

## Assumptions

Each choice the request left open, and how it was settled. Leave the heading out when there are none.
```

Do not describe the solution. The reviewers judge the change against this text.

An issue planned from research carries a section `## Research` after `Scope`: the findings the
plan rests on, each with its source, and the way chosen with who chose it. It is on the parent
where there are layers. `Goal` and `Done means` stay outcomes.

Each line under `Done means` names what to run, open or read (a command, an address, a file) and
what it shows when the layer is done: "`./test.sh` passes, with a test that a search for an empty
string returns no rows", not "the search handles empty input". A line that leaves the reader to
decide what would show it is decided by whoever wrote the change. Where the project has tests,
the issue for a bug has the line that a named test fails before the change and passes after it.
Where nothing can be run, a line still names where to look: in a project without tests, what to
open or read and what a person sees there; in a change to a live system, the read-only command or
the address that shows the system's state, and what it shows once the change is made.

- **One layer:** file the issue.
  `gh issue create --label planned --milestone <goal> --title "<outcome>" --body-file <file>`
- **More than one:** first a parent issue that holds the whole request in the owner's words and
  the order of the layers. Then each layer as its sub-issue, bottom layer first, each from the
  second on blocked by the one before it:
  `gh issue create --parent <parent> --blocked-by <previous layer> --label planned --milestone <goal> --title "<outcome>" --body-file <file>`
  Where the host's tracker has no sub-issues or blocking links, list the layers in order in the
  parent issue and name the parent in each layer's issue.
- **An issue you were asked to split** becomes the parent: leave its text as it is and file the
  layers under it. Where its parts could all land in any order, and it is not itself a layer of a
  stack, there is nothing to stack: file each part as its own issue, naming the original, and close
  the original with a comment that lists them. A closed issue holds nothing back, so the parts
  first take over its release goal and its blocking links, each link on the parts it concerns.
- **A branch that already exists and has to be split** (its review was refused or stopped, or it
  is larger than step 2 allows a layer): the branch's issue becomes the parent or is closed, as
  for an issue you were asked to split. Where the branch has no issue, first
  file one that says what the branch is for, and split that. Where the branch's review
  stopped, quote each blocking finding it left open in the issue of the layer that takes the code
  it is about: the reviewers of a new branch are not shown what was open on the old one. Then:
  1. Commit everything the review covered, uncommitted edits included, so that the old branch
     holds all of it; where those edits sit on the default branch, create a branch for them
     before committing.
  2. Build the layers as a stack on what the old branch was reviewed against (the default
     branch, or the layer below it in an existing stack, which the old branch first leaves as
     `/implement` step 2 says), bottom first, each passing the project's check by itself. Carry
     the work over from the old branch one layer at a time; its commits are not replayed, since
     they mix the layers. Before each layer, switch to the old branch, merge into it what that
     layer will stand on (the up-to-date default branch, or the layer below it), and switch
     back. This rewrites nothing, and without it a file taken from the old branch undoes what
     has merged since, or what a review put into the layer below. What is left to carry over is
     then `git diff <what the layer will stand on> <old branch>`. Take a file whose changes
     there all belong to the layer with
     `git restore --source=<old branch> --staged --worktree -- <paths>` (which also carries over
     a deletion), and of any other file only the hunks that do. A layer that stood on the old
     branch comes last: its own work is carried over in the same way, from its branch onto a new
     one. A part that is an issue of its own is built in the same way, on a branch of its own from
     the default branch.
  3. Nothing is rebased or force-pushed except by `gh stack`, on the new stack's own branches.
     The old branch is never rewritten.
  4. Work on the old branch that belongs to no layer, something it grew that no issue asked
     for or that a review took out of a layer, is filed as an issue of its own, written as this
     step writes one, or dropped. The report says which, piece by piece.
  5. Once the new pull requests are open, close each old pull request, where there is one,
     with a comment naming them:
     `gh pr close <old number> --comment "Split into the stack #<bottom>, ..., #<top>."`
     Leave the old branch in place: deleting a branch is the owner's to ask for.
- **No tracker** (no remote, or a host without issues): write the same plan into a file, one
  section per layer in order. That file is what `/implement` works from.

## 4. Report

The issues in order, bottom layer first, one line each, and the command that builds them:
`/implement <parent issue>` where the layers are its sub-issues, `/implement <issue> <issue> ...`
with every layer in order where the tracker has no sub-issues, or `/implement <issue>` for a
single layer. An issue you filed apart from the stack, because it does not depend on it, gets
its own `/implement <issue>` line. Where you split a branch that already exists, it also names
that branch, and each piece of its work that went to no layer, with the issue it was filed as or
the word dropped.

## 5. Existing issues

Issues written before the project was adopted, or by hand since, were written for another way of
working: several concerns in one, no "done means", no size. Asked for the project's existing
issues, go through every open issue in its tracker, whoever opened it
(`gh api --paginate "repos/{owner}/{repo}/issues?state=open" --jq '.[] | select(.pull_request | not) | .number'`);
asked for one issue, go through that one. An issue that carries the mark is left as it is. Pull
requests are not issues and are left alone. Read each issue with the code it would change, then
give it one outcome:

- **It is one layer already**, by the rules of step 2: add the mark and its release goal, and add
  the sections of step 3 that it lacks under its own text, which stays as it is. The lines it
  adds under `Done means` take the form step 3 gives them. Where it must touch six or more files
  and cannot be split, they include a line for each part of it that has none.
- **It is too large, or holds several concerns** that depend on each other: it becomes a parent,
  and its layers are filed under it as for an issue you were asked to split.
- **It holds parts that do not depend on each other:** file each part as its own issue, naming
  the original, and close the original with a comment that lists them. A part that an open issue
  covers already (step 1's search) is not filed again: that issue is named in the comment.
- **Its work is already on the default branch:** close it with a comment naming the commit
  (`gh issue close <n> --comment "Done in <commit>"`).
- **It is not work to build** (a question, an idea the owner is keeping): leave it unmarked, and
  list it in the report.

An issue that already has a branch or an open pull request is planned like any other, and the
report names the branch. Where that branch is too large for one review, the report says so and
points to how step 3 splits a branch that already exists.

The report lists every issue with its outcome, then the order to build in: release goal by
version, then issues in no release goal, the oldest first within each, and an issue blocked by
another always after it, with the `/implement` command for each piece of work as step 4 writes
it.
