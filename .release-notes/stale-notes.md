## Keep newer release notes when rerunning an old workflow

Rerunning a workflow could delete a newer pull request’s note or publish it under the wrong pull request if both used the same filename. The bot now leaves the branch unchanged if a source file changed after the push. This includes files that someone removed and added again with the same contents.

The bot checks up to 64 commits, starting at the branch tip and following the first parent of each commit. If it cannot find the push commit, the workflow fails without changing the branch.
