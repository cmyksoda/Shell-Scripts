#!/bin/bash
cd [YOUR_OBSIDIAN_FOLDER] || exit 1

git add -A
git diff --cached --quiet || git commit -m "sync: $(date)"

# If push fails (e.g., no internet), don't bother trying to SSH
git push || exit 1

# Fail fast if the QOwnNotes machine is offline
ssh -o ConnectTimeout=5 -o BatchMode=yes [you@qownnotes] 'cd [YOUR_QOWNNOTES_FOLDER] && git pull'
