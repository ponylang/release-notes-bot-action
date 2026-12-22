## Fix release notes being lost

There were two ways for the bot to lose a PR's release notes. The notes stayed in their own file in `.release-notes/` and never got to `next-release.md`.

When two PRs merged close together, both runs added their notes at the same place in `next-release.md`. The run that pushed second got a merge conflict and failed. It now starts again from the other run's commit and adds its notes to that.

The bot looked for a commit's PR with a GitHub search, and a search can miss a PR. The bot then did nothing and reported success. It now asks GitHub for the commit's PRs directly. If a commit adds release notes and still has no PR, the bot fails, so a workflow that sends an alert on failure will send one.

