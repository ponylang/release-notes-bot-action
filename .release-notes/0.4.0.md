## Collect release notes without cloning into the workspace

The new Pony action collects release notes without cloning the repository into your workspace. It uses the same workflow inputs and `API_CREDENTIALS`. It processes each new path once in the order GitHub first lists it as added. Store notes as UTF-8 text. The bot does not run Git filters.

You can also download a static x86-64 Linux binary and its SHA-512 checksum from the GitHub release.

## Keep newer release notes when rerunning an old workflow

Rerunning a workflow could delete a newer pull request’s note or publish it under the wrong pull request if both used the same filename. The bot now leaves the branch unchanged if a source file changed after the push. This includes files that someone removed and added again with the same contents.

The bot checks up to 64 commits, starting at the branch tip and following the first parent of each commit. If it cannot find the push commit, the workflow fails without changing the branch.

## Run the release notes bot in Pony

The action image now runs a compiled Pony program and no longer needs Python. You can keep the same workflow inputs.

