#!/usr/bin/env bash

set -euo pipefail

if [[ $# -lt 1 || $# -gt 4 ]]; then
	printf 'Usage: %s NODE_NAME [LOAD_BALANCER] [EVAL] [APPLICATION]\n' "$(basename "$0")" >&2
	printf 'Example: %s worker1 no_load_balance\n' "$(basename "$0")" >&2
	exit 64
fi

node_name="$1"
load_balancer="${2:-consistent_hash}"
eval_expression="${3:-}"
application="${4:-server_node}"
cookie="${DISTLB_COOKIE:-distlb}"
mix_env="${DISTLB_MIX_ENV:-dev}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd -- "$script_dir/.." && pwd)"

case "$application" in
	server_node|data_generator)
		;;
	*)
		printf 'APPLICATION must be server_node or data_generator\n' >&2
		exit 64
		;;
esac

eval_file="$(mktemp "${TMPDIR:-/tmp}/distlb-iex.XXXXXX.exs")"
trap 'rm -f "$eval_file"' EXIT
printf 'Application.ensure_all_started(:%s)\n' "$application" > "$eval_file"
if [[ -n "$eval_expression" ]]; then
	printf '%s\n' "$eval_expression" >> "$eval_file"
fi

iex_args=(--sname "$node_name" --cookie "$cookie" --dot-iex "$eval_file" -S mix run --no-start)

cd "$project_root"
env MIX_ENV="$mix_env" DISTLB_LOAD_BALANCER="$load_balancer" iex "${iex_args[@]}"