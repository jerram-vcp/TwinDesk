#!/bin/bash
set -eu
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm "$out/wire" "$out/avc" "$out/displays" "$out/response" "$out/release"; rmdir "$out"' EXIT
for t in wire avc displays response release; do
  cc -I../Common -std=c11 -Wall -Wextra -O1 -fsanitize=address,undefined "$t.c" -o "$out/$t"
  "$out/$t"
done
