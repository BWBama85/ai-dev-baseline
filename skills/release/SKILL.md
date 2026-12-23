---
name: release
description: Cut a release of this project. Chooses the version, lands the version and changelog change through review, tags the exact merged commit, publishes it and verifies it. Use when the owner asks for a release. Follows the project's own release procedure where it has one.
argument-hint: [version | major | minor | patch]
---

# /release

A release is cut from what is already merged and reviewed, never from a working tree. Being
asked to release is the owner's go-ahead for the tag and what the tag sets off; this runs to the
end like `/implement`. A run the owner asked for (`/implement` step 8) is that
request for the release it reaches.

## 0. Ready

Run this first, exactly as written, with nothing else in the call but `--reviewers` where the
request gave it:

```bash
~/.claude/baseline/bin/baseline ready
```

- A `RELOAD` line: the baseline was just updated. Read this file again from the top.
- Exit 1: fix each `FIX` line and run it again. Work starts only after it prints `READY`.
- Who reviews is settled before this call, as `/implement` step 0 says: where the request named
  them, add `--reviewers <names>` to it.
- `NOT SET UP`: follow `/adopt` first.

## 1. How this project releases

Read the `Release:` line of the project's baseline block.

- **`none`**: this project does not cut releases; a merge is how it ships. Say so and stop.
- **`see <file>`**: the project has its own procedure, which knows its build, its deploy, what
  its last release was and how to tell that a release worked. Read that file and follow it. From
  this page keep only step 2's first two points (waiting pull requests, a green default branch),
  the rule that whatever it changes in the repository goes through `/peer-review` before it
  merges, and the end of step 7's report: what comes next. The rest of this page is for `tag`.
- **`tag`**: a version tag on the default branch is the release. Go on.

## 2. What is being released

In this order, since each can change the answer to the next:

- **Waiting pull requests.** Look at the open ones. One that has passed every review and was
  meant for this release is merged first, the way `/implement` step 6 merges. Name any you leave
  out.
- **A sound default branch.** Fetch. CI on the default branch's newest commit has passed. Where
  no CI runs for that commit (a project without CI, or one whose CI runs on pull requests only),
  run the project's check on it. Red: a release is not cut from a red branch. Land the fix first,
  through `/implement` and as a change of its own, then take this step again from its start.
- **The last release** is the newest version tag in the project's own scheme that is reachable
  from the default branch. Its existing tags show the scheme (`v1.2.3`, or `1.2.3` with no
  prefix); use it wherever this page writes `vX.Y.Z`. For example
  `git -c versionsort.suffix=- tag --merged origin/<default> --list 'v[0-9]*' --sort=-v:refname`.
  Tags that are not versions do not count. For a full release, pre-release tags (those with a
  hyphen) do not count either, so that it covers everything since the last full release. No such
  tag: this is the first release, and it covers the whole history.
- **The candidate** is the default branch's newest commit now. What it holds beyond the last
  release (`git log <last release>..<candidate>`, or `git log <candidate>` for a first release)
  is what is being released.

## 3. Choose the version

- With nothing between the last release and the candidate, there is nothing to release: say so
  and stop. The one exception is a release that was tagged and then cut short, which the last
  paragraph of step 7 finishes.
- Use the version you were given, or decide one in the project's scheme from what changed,
  reading the merged pull requests and the diff, not only titles: something that breaks a
  user's setup or data is a major version, new behaviour is a minor one, fixes alone are a
  patch. A pre-release has a hyphen (`v2.0.0-rc.1`).
- The version has to be new and has to move forward: one that already has a tag, or is not
  above the last release, is refused. The exception is a version you were given whose tag
  exists and whose release was never published: that is a release cut short, and it goes
  to step 5's last point, which settles the tag on the host, and on from there. Say which version you chose and why.

## 4. Prepare it

If you were given a version whose `Release <version>` pull request has already merged and which
has no tag, the preparation is done (this is the second run under `Merge: manual`): go to step 5
with that pull request, or, where more than one of that title has merged, with the last to merge.
Otherwise, first read the project's description for its users: its
README, and the documentation the README links to inside the repository. Read it against what
this release holds beyond the last one, the merged pull requests and the diff as step 3 reads
them, and note each place where that made it untrue or left it out: a command, an option, a
default, a file, a step someone follows. A project with no such description has nothing to read
here. A project with no version file, no changelog and nothing to correct in its description has
nothing to prepare: go to step 5. Otherwise:

- Work on a branch from the candidate, in a separate git worktree if the tree here holds work
  that is not yours.
- Set the new version wherever the project records it: search for the last version's string
  (a `VERSION` file, `package.json`, `Cargo.toml`, a plugin header, a constant).
- Add the changelog entry, if the project keeps a changelog: what changed for someone who uses
  the project, grouped by kind, taken from the merged pull requests. Not a list of commits.
- Correct the description for its users at each place the reading above noted, so that what is
  published at the tag describes this release. The correction is part of the `Release <version>`
  pull request, so it goes through the check and `/peer-review` with the rest. With nothing to
  correct, the description is left as it is.
- This is a change like any other. Run the check, take it through `/peer-review`, and open the
  pull request with the title `Release <version>`.
- Merge it the way `/implement` step 6 does. With `Merge: manual`, stop with the pull request
  ready and say that `/release <version>` is to be run once it is merged, ending the report as
  step 7 ends one whose release waits: the merge command, then `/release <version>`, then `/next`.

## 5. Tag the exact commit

- The commit to tag is the merge of the last `Release <version>` pull request to merge, step 4's
  or the correction below (`gh pr view <n> --json mergeCommit --jq .mergeCommit.oid`), or the
  candidate when step 4 had nothing to prepare. Where that commit is red (its CI has failed, or the
  project's check where no CI runs for it), the commit to tag is instead the first one after it on
  the default branch that passes, which holds the fix. Where none has passed once their CI has
  finished, land the fix first, as step 2 does for a red branch. Fetch, so that the commit is here,
  and confirm it is on the default branch
  (`git merge-base --is-ancestor <commit> origin/<default>`).
- Read again what it holds beyond the last release, as in step 2: that is this release,
  including anything that merged while it was being prepared.
  - The version still fits it, and the description for users still describes it: go on. Notes
    that miss something are no reason to stop, since step 6 writes the published notes from what
    this commit holds; complete the changelog file afterwards through an ordinary change.
  - The description for users no longer describes it (something merged since step 4 changed what
    it says): do not tag yet. Correct it as step 4 does, in a pull request of its own, also titled
    `Release <version>`, that goes through the check and `/peer-review`. Merge that the way step 4
    merges, and take this step again from its start, with that merge as the commit to tag.
  - The version no longer fits it (a breaking change landed under a patch number): do not tag.
    That version is given up, which costs nothing since it has no tag. Start again at step 2,
    choosing the version afresh and not the one you were given. In step 4 the given-up version's
    number and changelog entry become the new version's: the changelog never lists a release
    that did not happen.
- Wait for the commit's CI to pass, or run the project's check on it where no CI runs for it. Red:
  do not tag it. Take this step again from its start, which says what to tag instead.
- Tag it and push the tag, nothing else:

  ```bash
  git tag -a vX.Y.Z <commit> -m "vX.Y.Z"
  git push origin vX.Y.Z
  ```

- A tag that exists is a release that happened. Never move one and never delete one. If a
  release turns out wrong, fix it through `/implement` and cut the next patch.
- If the tag already exists, see what the host has under exactly that name:
  `git ls-remote origin refs/tags/vX.Y.Z 'refs/tags/vX.Y.Z^{}'`. The line ending in `^{}` is the
  commit of an annotated tag; a single line is the commit itself. The host has it at this
  commit: the tagging is done. The host has nothing and the tag here names this commit
  (`git rev-parse 'vX.Y.Z^{commit}'`): push it. Anything else: stop and say so. For a release
  cut short, "this commit" is the one its tag names.

## 6. Publish it

- If the tag starts a workflow (a build, a deploy), wait for it first. A failure is diagnosed,
  not re-run; its fix is a change through `/implement` and a new patch release.
- Where the host has releases and the tag has none yet (`gh release view vX.Y.Z`; the project's
  workflow may have published it), publish this one from the tag. Its notes are the changelog
  entry, completed with anything step 5 found that it misses, or, where the project keeps no
  changelog, the merged pull requests since the last release. On GitHub:
  `gh release create vX.Y.Z --verify-tag --title vX.Y.Z --notes-file <file>`
  (`--generate-notes` in place of the file where there is no changelog), with `--prerelease`
  for a pre-release, so that it is not shown as the latest release.

## 7. Verify and report

Confirm with the host that the tag exists; where the host has releases, that this one is
published, and marked as a pre-release if it is one; and that what the tag set off has finished:
the package is published, the site is serving the new version. Report the version and why that
one, what is in it, the commit it is cut from, what was left out, and anything left for a
person, with the exact command.

End it with what comes next, the way `/implement` step 7 ends its report: what `/next`
recommends once the release is published, or, where it is not (its pull request waits under
`Merge: manual`, or a cause went to the owner), what is waiting, on what, and the commands that
finish it, then `/next`, to be run once they have. Do not start that next piece of work.

A run that was cut short part-way is not picked up by guesswork. Say which of these already
exist for the version (its pull request, its tag here, its tag on the host, its published
release) and finish the steps that are left, in order.
