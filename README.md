# Release notes bot

The bot checks each commit in a push for new files under `.release-notes/`. It skips `next-release.md` and version files such as `1.2.3.md`. GitHub lists up to 3,000 changed files per commit. The bot can only process files that GitHub lists.

When a push adds notes, the bot looks up the merged pull request for the head commit on the pushed branch. It appends the notes to `.release-notes/next-release.md` if the pull request has at least one of these labels.

- `changelog - added`
- `changelog - changed`
- `changelog - fixed`

**The bot removes the new files even when the pull request has none of these labels.** Keep only release notes in this directory. Store notes as UTF-8 text in Git. If the bot cannot find a merged pull request after two retries, it fails and leaves the files in place.

To prompt contributors to add notes, see the [release notes reminder](https://github.com/ponylang/release-notes-reminder-bot-action).

## Example workflow

```yml
name: Release Notes Bot

permissions:
  contents: write
  pull-requests: read

on:
  push:
    branches:
      - main
    tags-ignore:
      - '**'
    paths-ignore:
      - .release-notes/next-release.md
      - .release-notes/[0-9]+.[0-9]+.[0-9]+.md

jobs:
  release-notes-bot:
    runs-on: ubuntu-latest
    name: Update release notes
    steps:
      - name: Update
        uses: docker://ghcr.io/ponylang/release-notes-bot-action:0.3.16
        with:
          git_user_name: "Ponylang Main Bot"
          git_user_email: "ponylang.main@gmail.com"
        env:
          API_CREDENTIALS: ${{ secrets.GITHUB_TOKEN }}
```

GitHub supplies the workflow token. Pass it to the bot in `API_CREDENTIALS`.

The Pony version reads a Git snapshot over HTTPS. It reads and writes Git blobs directly. It does not run checkout or clean filters. It leaves your workspace unchanged. It processes each path once, in the order GitHub first lists it as added.

The Pony bot can read a symbolic link to a regular or executable file in the same Git snapshot. Use a relative target. The bot rejects a link to another link, a link in a parent directory and a link as the destination. Without a changelog label, it removes a source link without reading its target.

If another push changes the branch, the bot checks each source and any target it reads. It follows first parents for up to 64 commits including the tip. If it cannot find the push commit or a source changed, the workflow fails without pushing. Otherwise, it applies the edit to the new tip. The bot preserves concurrent changes to the destination. When the pull request has a changelog label, the workflow fails without pushing if a note links to a destination that changed.

If the bot loses the push response, it checks the branch history for its commit. If it cannot confirm the push, check the commit ID in the log before you rerun the workflow.

## Run the Linux binary

Starting with the first Pony release, download `release-notes-bot-action-x86-64-unknown-linux.tar.gz` and its `.sha512` file from the same GitHub release. Compare the output of `sha512sum` with the digest in the file. Extract the archive.

Set `GITHUB_EVENT_PATH` to the push event JSON file. Set `API_CREDENTIALS` to a GitHub token with the permissions in the example. Set `INPUT_GIT_USER_NAME` and `INPUT_GIT_USER_EMAIL` to the commit author’s name and email address. The binary uses the system CA bundle. To select another bundle, set `SSL_CERT_FILE` to a regular PEM file. Run `release-notes-bot` from the version directory.
