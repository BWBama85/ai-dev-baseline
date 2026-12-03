---
name: release
description: Cut a release of this project. Chooses the version, lands the version and changelog change through review, tags the exact merged commit, publishes it and verifies it. Use when the owner asks for a release. Follows the project's own release procedure where it has one.
argument-hint: [version | major | minor | patch]
---

# /release

A release is cut from what is already merged and reviewed, never from a working tree. Being
asked to release is the owner's go-ahead for the tag and what the tag sets off; this runs to the
end like `/implement`.

## 0. Ready

Run this first, exactly as written, with nothing else in the call:

```bash
~/.claude/baseline/bin/baseline ready
```

Fix each `FIX` line and run it again until it prints `READY`. On `NOT SET UP`, follow `/adopt`
first.

## 1. How this project releases

Read the `Release:` line of the project's baseline block.

- **`none`**: this project does not cut releases; a merge is how it ships. Say so and stop.
- **`see <file>`**: the project has its own procedure, which knows its build and its deploy. Read
  that file and follow it in place of steps 3 to 6 below. Steps 2 and 7 still apply, and whatever
  it changes in the repository still goes through `/peer-review` before it merges.
- **`tag`**: a version tag on the default branch is the release. Go on.

## 2. Is there something to release, and is it sound

- Fetch, and find the last release: the newest version tag reachable from the default branch
  (`git describe --tags --abbrev=0 origin/<default>`). List what has merged since
  (`git log <last>..origin/<default> --oneline`). Nothing: say so and stop.
- CI on the default branch's newest commit has passed. Red: stop here. A release is not cut from
  a red branch, and fixing it is a task for `/implement`.
- Look at the open pull requests. One that has passed every review and was meant for this
  release is merged first, the way `/implement` step 6 merges. Name any you leave out.

## 3. Choose the version

Use the one you were given. Otherwise follow the project's existing scheme and decide from what
changed, reading the merged pull requests and the diff since the last release, not only titles:
something that breaks a user's setup or data is a major version, new behaviour is a minor one,
fixes alone are a patch. A pre-release has a hyphen (`v2.0.0-rc.1`). Say which you chose and why.

## 4. Prepare it

- Branch from the up-to-date default branch.
- Set the new version wherever the project records it: search for the last version's string
  (a `VERSION` file, `package.json`, `Cargo.toml`, a plugin header, a constant).
- Add the changelog entry, if the project keeps a changelog: what changed for someone who uses
  the project, grouped by kind, taken from the merged pull requests. Not a list of commits.
- This is a change like any other. Run the check, take it through `/peer-review`, open the pull
  request, and merge it the way `/implement` step 6 does. With `Merge: manual`, stop with the
  pull request ready and say that `/release` is to be run again once it is merged.
- A project with no version file and no changelog has nothing to prepare: go on.

## 5. Tag the exact commit

- The commit to tag is the merge of step 4's pull request
  (`gh pr view <n> --json mergeCommit --jq .mergeCommit.oid`), or the default branch's newest
  commit when step 4 had nothing to prepare. Confirm it is on the default branch
  (`git merge-base --is-ancestor <commit> origin/<default>`) and wait for its CI to pass.
- Tag it and push the tag, nothing else:

  ```bash
  git tag -a vX.Y.Z <commit> -m "vX.Y.Z"
  git push origin vX.Y.Z
  ```

- A tag that exists is a release that happened. Never move one and never delete one. If a
  release turns out wrong, fix it through `/implement` and cut the next patch.

## 6. Publish it

- Where the host has releases, publish this one from the tag, with the changelog entry as its
  notes. On GitHub: `gh release create vX.Y.Z --verify-tag --title vX.Y.Z --notes-file <file>`.
- If the tag starts a workflow (a build, a deploy), wait for it. A failure is diagnosed, not
  re-run; its fix is a change through `/implement` and a new patch release.

## 7. Verify and report

Confirm with the host that the tag and the release exist and that what the tag set off has
finished: the package is published, the site is serving the new version. Report the version and
why that one, what is in it, the commit it is cut from, what was left out, and anything left for
a person, with the exact command.
