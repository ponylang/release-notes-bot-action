## Collect release notes without cloning into the workspace

The new Pony action collects release notes without cloning the repository into your workspace. It uses the same workflow inputs and `API_CREDENTIALS`. It processes each new path once in the order GitHub first lists it as added. Store notes as regular UTF-8 files. The bot does not run Git filters. The bot stops without changing the branch if a selected file is a symlink.

You can also download a static x86-64 Linux binary and its SHA-512 checksum from the GitHub release.

