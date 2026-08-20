#!/bin/ksh
cd [YOUR_QOWNNOTES_FOLDER] || exit 1

git add -A
git diff --cached --quiet || git commit -m "sync: $(date)"

git push || exit 1

# Fail fast if the Obsidian machine is offline
ssh -o ConnectTimeout=5 -o BatchMode=yes [you@obsidian] 'cd [YOUR_QOWNNOTES_FOLDER] && git pull'
