#!/usr/bin/env bash

set -euo pipefail

# Alapértelmezett értékek
node_name=""
load_balancer="round_robin"
eval_expression=""
application="server_node"
task="timer"

usage() {
    printf 'Usage: %s -n NODE_NAME [-l LOAD_BALANCER] [-t TASK] [-e EVAL] [-a APPLICATION]\n' "$(basename "$0")" >&2
    printf 'Example: %s -n worker1 -l no_load_balance -a server_node\n' "$(basename "$0")" >&2
    exit 64
}

while getopts "n:l:e:a:h" opt; do
    case "$opt" in
        n) node_name="$OPTARG" ;;
        l) load_balancer="$OPTARG" ;;
        t) task="$OPTARG" ;;
        e) eval_expression="$OPTARG" ;;
        a) application="$OPTARG" ;;
        h|*) usage ;;
    esac
done

if [[ -z "$node_name" ]]; then
    printf 'Error: -n NODE_NAME is required\n' >&2
    usage
fi

cookie="${DISTLB_COOKIE:-distlb}"
mix_env="${DISTLB_MIX_ENV:-dev}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd -- "$script_dir/.." && pwd)"

case "$application" in
    server_node|data_generator) ;;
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
exec env MIX_ENV="$mix_env" LOAD_BALANCER="$load_balancer" TASK="$task" iex "${iex_args[@]}"