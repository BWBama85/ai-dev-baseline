---
name: release
description: Cut a release of this project. Chooses the version, lands the version and changelog change through review, tags the exact merged commit, publishes it and verifies it. Use when the owner asks for a release. Follows the project's own release procedure where it has one.
argument-hint: [version | major | minor | patch]
---

# /release

A release is cut from what is already merged and reviewed, never from a working tree. Being
asked to release is the owner's go-ahead for the tag and what the tag sets off; this runs to the
end like `/implement`. It can be run again at any point and carries on from where the release
stands.

## 0. Ready

Run this first, exactly as written, with nothing else in the call:

```bash
~/.claude/baseline/bin/baseline ready
```

- A `RELOAD` line: the baseline was just updated. Read this file again from the top.
- Exit 1: fix each `FIX` line and run it again. Work starts only after it prints `READY`.
- `NOT SET UP`: follow `/adopt` first.

## 1. How this project releases

Read the `Release:` line of the project's baseline block.

- **`none`**: this project does not cut releases; a merge is how it ships. Say so and stop.
- **`see <file>`**: the project has its own procedure, which knows its build, its deploy, what
  its last release was and how to tell that a release worked. Read that file and follow it. From
  this page keep only step 2's first two points (waiting pull requests, a green default branch)
  and the rule that whatever it changes in the repository goes through `/peer-review` before it
  merges. The rest of this page is for `tag`.
- **`tag`**: a version tag on the default branch is the release. Go on.

## 2. What is being released

Do these in order. Each one can change the answer to the next.

- **Waiting pull requests.** Look at the open ones. One that has passed every review and was
  meant for this release is merged first, the way `/implement` step 6 merges. Name any you leave
  out.
- **A green default branch.** Fetch. CI on the default branch's newest commit has passed. Red:
  stop here. A release is not cut from a red branch, and fixing it is a task for `/implement`.
- **The last release** is the newest version tag in the project's scheme that is reachable from
  the default branch, for example
  `git tag --merged origin/<default> --list 'v[0-9]*' --sort=-v:refname`. Tags that are not
  versions do not count. For a full release, pre-release tags (those with a hyphen) do not count
  either, so that it covers everything since the last full release. No such tag: this is the
  first release, and it covers the whole history.
- **The candidate** is the default branch's newest commit now. Write its id down: the version,
  the notes and the tag are all decided for this commit, whatever merges afterwards.
- Nothing between the last release and the candidate: say so and stop, unless a release is
  already under way (below).

**A release already under way.** Before choosing anything, look for one:

- An open pull request that sets a version nobody has tagged: it is the release's own. Report
  where it stands (its reviews, its CI, that it waits for the owner under `Merge: manual`) and
  stop.
- The default branch already records a version that has no tag: its preparation has merged. Find
  that pull request, take its merge commit, and go to step 5 with that version.
- The tag for that version exists: go to step 5's last point.

## 3. Choose the version

Use the one you were given. Otherwise follow the project's existing scheme and decide from what
changed between the last release and the candidate, reading the merged pull requests and the
diff, not only titles: something that breaks a user's setup or data is a major version, new
behaviour is a minor one, fixes alone are a patch. A pre-release has a hyphen (`v2.0.0-rc.1`).
Say which you chose and why.

## 4. Prepare it

- Branch from the candidate.
- Set the new version wherever the project records it: search for the last version's string
  (a `VERSION` file, `package.json`, `Cargo.toml`, a plugin header, a constant).
- Add the changelog entry, if the project keeps a changelog: what changed for someone who uses
  the project, grouped by kind, taken from the merged pull requests. Not a list of commits.
- This is a change like any other. Run the check, take it through `/peer-review`, open the pull
  request, and merge it the way `/implement` step 6 does. With `Merge: manual`, stop with the
  pull request ready and say that `/release` is to be run again once it is merged; step 2 picks
  the release up from there.
- A project with no version file and no changelog has nothing to prepare: go on.

## 5. Tag the exact commit

- The commit to tag is the merge of step 4's pull request
  (`gh pr view <n> --json mergeCommit --jq .mergeCommit.oid`), or the candidate when step 4 had
  nothing to prepare. Fetch, so that the commit is here. Confirm it is on the default branch
  (`git merge-base --is-ancestor <commit> origin/<default>`) and wait for its CI to pass.
- Tag it and push the tag, nothing else:

  ```bash
  git tag -a vX.Y.Z <commit> -m "vX.Y.Z"
  git push origin vX.Y.Z
  ```

- A tag that exists is a release that happened. Never move one and never delete one. If a
  release turns out wrong, fix it through `/implement` and cut the next patch.
- If the tag is already on the host (`git ls-remote --tags origin vX.Y.Z`): when it points at
  this commit, the tagging is done, so carry on with whatever of step 6 and 7 is missing. When
  it points anywhere else, stop and say so.

## 6. Publish it

- Where the host has releases, publish this one from the tag, with the changelog entry as its
  notes. On GitHub: `gh release create vX.Y.Z --verify-tag --title vX.Y.Z --notes-file <file>`,
  with `--prerelease` for a pre-release, so that it is not shown as the latest release.
- If the tag starts a workflow (a build, a deploy), wait for it. A failure is diagnosed, not
  re-run; its fix is a change through `/implement` and a new patch release.

## 7. Verify and report

Confirm with the host that the tag and the release exist, that a pre-release is marked as one,
and that what the tag set off has finished: the package is published, the site is serving the
new version. Report the version and why that one, what is in it, the commit it is cut from, what
was left out, and anything left for a person, with the exact command.
