#!/usr/bin/env bash

set -euo pipefail

mapfile -t beam_pids < <(
    ps -eo pid=,args= |
        awk '$0 ~ /beam(\.smp)?/ && $0 ~ /[[:space:]]--?(sname|name)[[:space:]]/ {print $1}'
)

if ((${#beam_pids[@]} == 0)); then
    printf 'Nincs futó BEAM node.\n'
    exit 0
fi

for pid in "${beam_pids[@]}"; do
    printf 'Leállítás: %s\n' "$pid"
    kill "$pid"
done
