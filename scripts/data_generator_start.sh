#!/usr/bin/env bash

set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
	printf 'Usage: %s NODE_NAME [EVAL]\n' "$(basename "$0")" >&2
	exit 64
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
exec "$script_dir/start.sh" "$1" consistent_hash "${2:-}" data_generator