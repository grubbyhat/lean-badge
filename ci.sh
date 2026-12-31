#!/usr/bin/env bash
# Commits, pushes, waits for the build and prints what failed or the results.
set -uo pipefail
cd "$(dirname "$0")"
git add -A && git commit -qm "$1

Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>"
git -c credential.helper= -c credential.helper='!gh auth git-credential' push -q origin main 2>&1 | tail -3
sha=$(git rev-parse HEAD)
for _ in $(seq 1 15); do
  id=$(gh run list -L 5 --json databaseId,headSha --jq ".[]|select(.headSha==\"$sha\")|.databaseId" | head -1)
  [ -n "$id" ] && break; sleep 2
done
timeout 90 gh run watch "$id" --interval 3 --exit-status > /dev/null 2>&1
gh run view "$id" --json status,conclusion --jq '"\(.status) \(.conclusion)"'
gh run view "$id" --log 2>/dev/null | grep -E $'\t(Build|Test on the fake badge)\t|^build\tUNKNOWN' | sed -E 's/^[^\t]*\t[^\t]*\t[^ ]+ //' | grep -vE '^##\[|^shell:' | tail -"${2:-70}" | cut -c1-240
