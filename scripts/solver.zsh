#!/bin/zsh
# SPDX-License-Identifier: Apache-2.0
set -eu
umask 077
root="$HOME/Library/Containers/net.valdemar.casebook/Data/Library/Caches/net.valdemar.casebook"
pid=$(pgrep -x -u "$UID" Casebook || true)
[[ "$pid" == <-> && -d "$root/Queue-$pid" ]] || { print -u2 "Open one Mac Casebook library with queue controls enabled."; exit 1; }
base="$root/Queue-$pid/$(uuidgen)"
trap 'rm -f "$base.tmp" "$base.request" "$base.reply"' EXIT
print -r -- "${*:-status}" > "$base.tmp"
mv "$base.tmp" "$base.request"
for i in {1..100}; do
  if [[ -f "$base.reply" ]]; then
    answer=$(<"$base.reply")
    print -r -- "$answer"
    [[ "$answer" != error:* ]]
    exit
  fi
  sleep 0.05
done
print -u2 "Casebook did not respond within five seconds."
exit 1
