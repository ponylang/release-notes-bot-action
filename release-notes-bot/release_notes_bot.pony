"""
Collect new release notes for a merged pull request.

For a push that adds note files, the bot looks up the merged pull request
on the pushed branch. It appends the notes to the next release when the
pull request has a changelog label. It removes the source files in either
case. The bot makes one Git commit for the entire update.
"""
