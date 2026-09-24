#!/usr/bin/env bash

set -euo pipefail

if [[ $# -lt 1 || $# -gt 3 ]]; then
	printf 'Usage: %s NODE_NAME [LOAD_BALANCER] [EVAL]\n' "$(basename "$0")" >&2
	printf 'Example: %s worker1 no_load_balance\n' "$(basename "$0")" >&2
	exit 64
fi

node_name="$1"
load_balancer="${2:-consistent_hash}"
eval_expression="${3:-}"
cookie="${DISTLB_COOKIE:-distlb}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd -- "$script_dir/.." && pwd)"

iex_args=(--sname "$node_name" --cookie "$cookie" -S mix)
if [[ -n "$eval_expression" ]]; then
	iex_args+=(--eval "$eval_expression")
fi

cd "$project_root"
exec env MIX_ENV=dev DISTLB_LOAD_BALANCER="$load_balancer" iex "${iex_args[@]}"