#!/usr/bin/env bash
# Optional check of the frozen R62 source baseline after applying patches/series.
# Later development may intentionally change these postimages.
set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
src=${1:?Usage: verify-oberon-source.sh KERNEL_SOURCE}
count=0
while IFS=$'\t' read -r expected path; do
    if [[ $expected = 000000000 ]]; then
        [[ ! -e "$src/$path" && ! -L "$src/$path" ]] ||
            { echo "Unexpected inherited file: $path" >&2; exit 1; }
    else
        actual=$(git -C "$src" hash-object -- "$path")
        [[ $actual = "$expected"* ]] ||
            { echo "Postimage mismatch: $path ($actual, expected $expected)" >&2; exit 1; }
    fi
    count=$((count + 1))
done < "$here/../docs/oberon-baseline.tsv"
echo "Oberon source baseline: $count postimage/absence checks passed"
