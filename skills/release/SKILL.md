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

**First, where the last release stands.** A release leaves three things: a pull request titled
`Release <version>` (step 4 gives it that title; a project with nothing to prepare has none), a
tag, and the published release. Look at the newest of each before choosing anything:

- The newest `Release <version>` pull request is open: that release is under way. Carry on from
  step 4's last point with it.
- It has merged and its version has no tag: go to step 5 with that version and that pull request.
- The newest version tag has no published release, on a host that has releases, or what the tag
  starts has not finished: go to step 6 with that tag.
- Otherwise the last release is complete, and this run cuts a new one.

For a new release, in this order, since each can change the answer to the next:

- **Waiting pull requests.** Look at the open ones. One that has passed every review and was
  meant for this release is merged first, the way `/implement` step 6 merges. Name any you leave
  out.
- **A sound default branch.** Fetch. CI on the default branch's newest commit has passed; where
  the project has no CI, run its check on that commit. Red: stop here. A release is not cut from
  a red branch, and fixing it is a task for `/implement`.
- **The last release** is the newest version tag in the project's own scheme that is reachable
  from the default branch. Its existing tags show the scheme (`v1.2.3`, or `1.2.3` with no
  prefix); use it wherever this page writes `vX.Y.Z`. For example
  `git -c versionsort.suffix=- tag --merged origin/<default> --list 'v[0-9]*' --sort=-v:refname`.
  Tags that are not versions do not count. For a full release, pre-release tags (those with a
  hyphen) do not count either, so that it covers everything since the last full release. No such
  tag: this is the first release, and it covers the whole history.
- **The candidate** is the default branch's newest commit now. Write its id down: the version
  and the notes are decided for what is in it.
- Nothing between the last release and the candidate: say so and stop.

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
- A project with no version file and no changelog has nothing to prepare: go to step 5.
- This is a change like any other. Run the check, take it through `/peer-review`, and open the
  pull request with the title `Release <version>`.
- Merge it the way `/implement` step 6 does. With `Merge: manual`, stop with the pull request
  ready and say that `/release` is to be run again once it is merged.

## 5. Tag the exact commit

- The commit to tag is the merge of step 4's pull request
  (`gh pr view <n> --json mergeCommit --jq .mergeCommit.oid`), or the candidate when step 4 had
  nothing to prepare. Fetch, so that the commit is here, and confirm it is on the default branch
  (`git merge-base --is-ancestor <commit> origin/<default>`).
- Read what it holds beyond the last release: `git log <last release>..<commit>`. That is this
  release, including anything that merged while it was being prepared. If the version or the
  notes no longer fit it, correct them through one more reviewed pull request with the same
  title, and come back to this step with its merge.
- Wait for the commit's CI to pass, or run the project's check on it where there is no CI.
- Tag it and push the tag, nothing else:

  ```bash
  git tag -a vX.Y.Z <commit> -m "vX.Y.Z"
  git push origin vX.Y.Z
  ```

- A tag that exists is a release that happened. Never move one and never delete one. If a
  release turns out wrong, fix it through `/implement` and cut the next patch.
- If the tag already exists, see what the host has: `git ls-remote --tags origin 'vX.Y.Z*'`. Of
  its lines, the one ending in `^{}` is the commit of an annotated tag; a single line is the
  commit itself. The host has it at this commit: the tagging is done, carry on with whatever of
  steps 6 and 7 is missing. The host has nothing and the tag here names this commit
  (`git rev-parse 'vX.Y.Z^{commit}'`): push it. Anything else: stop and say so.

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
