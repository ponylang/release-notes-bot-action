# How to cut a release-notes-bot-action release

This document is aimed at members of the team who might be cutting a release of release-notes-bot-action. It serves as a checklist that can take you through doing a release step-by-step.

## Prerequisites

* You must have commit access to the release-notes-bot-action repository.

## Releasing

Please note that this document was written with the assumption that you are using a clone of the `release-notes-bot-action` repo. You have to be using a clone rather than a fork. It is advised that you do this by making a fresh clone of the `release-notes-bot-action` repo from which you will release.

```bash
git clone git@github.com:ponylang/release-notes-bot-action.git release-notes-bot-action-release-clean
cd release-notes-bot-action-release-clean
```

Before getting started, you will need a number for the version that you will be releasing as well as an agreed upon "golden commit" that will form the basis of the release.

The "golden commit" must be `HEAD` on the `main` branch of this repository. At this time, releasing from any other location is not supported.

For the duration of this document, that we are releasing version is `0.3.1`. Any place you see those values, please substitute your own version.

```bash
git tag release-0.3.1
git push origin release-0.3.1
```

The PR and release builds use the nightly Pony compiler until a release supports the locked dependencies. The compiler breakage checks continue to use nightly after that switch.

The release workflow creates a GitHub release and publishes the image, the static Linux archive and its SHA-512 checksum. After the workflow creates the version tag, run `git fetch origin --tags`. Use `git show 0.3.1:action.yml` to verify that the tag references `docker://ghcr.io/ponylang/release-notes-bot-action:0.3.1`. Check that the versioned image and the archive contain the same `release-notes-bot` executable. The announcement job checks the checksum and compares the executables before it publishes the release notes.

If an upload fails, rerun the publish job before announcement. The job replaces existing assets. Check both files after a retry. If the announcement fails, rerun the failed job. If the uploads succeed and no announcement starts, fetch the branch and tags with `git fetch origin --tags`. Use `git log --oneline 0.3.1..origin/main` to find the commit that switches the action back to the Dockerfile after the release. Tag that commit with `git tag announce-0.3.1 COMMIT` and run `git push origin announce-0.3.1`.

## Nightly images

Dispatch Nightlies on main. The workflow tests and builds with the same builder digest. It publishes `ghcr.io/ponylang/nightly/release-notes-bot-action` with a UTC `YYYYMMDD` tag. Check that the repository has admin access to the package for retention and that users can pull it. The workflow removes tags older than 90 days.

## Test in action-testing

Use a temporary base branch in `ponylang/action-testing`. Configure a push workflow on that branch with the candidate image and the permissions in the README. Merge a fixture pull request that adds two note files and has a changelog label. Verify the commit author. Check that the bot appends each note once to `.release-notes/next-release.md` and removes both source files in one commit. A push without new notes should produce no commit.
