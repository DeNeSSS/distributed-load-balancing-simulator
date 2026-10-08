#!/usr/bin/env bash

set -euo pipefail

if [[ $# -lt 1 || $# -gt 3 ]]; then
	printf 'Usage: %s NODE_NAME [LOAD_BALANCER] [EVAL]\n' "$(basename "$0")" >&2
	exit 64
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
exec "$script_dir/start.sh" "$1" "${2:-no_load_balance}" "${3:-}" server_node
