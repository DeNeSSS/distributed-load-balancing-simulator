#!/usr/bin/env bash

set -euo pipefail

if [[ $# -lt 1 || $# -gt 3 ]]; then
	printf 'Usage: %s WORKER_COUNT [LOAD_BALANCER] [REQUEST_COUNT]\n' "$(basename "$0")" >&2
	printf 'Example: %s 3 round_robin 20\n' "$(basename "$0")" >&2
	exit 64
fi

worker_count="$1"
load_balancer="${2:-consistent_hash}"
request_count="${3:-20}"
cookie="${DISTLB_COOKIE:-distlb}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd -- "$script_dir/.." && pwd)"
host_name="$(hostname -s)"
worker_nodes=()

if ! [[ "$worker_count" =~ ^[1-9][0-9]*$ ]]; then
	printf 'WORKER_COUNT must be a positive integer\n' >&2
	exit 64
fi

if ! [[ "$request_count" =~ ^[0-9]+$ ]]; then
	printf 'REQUEST_COUNT must be a non-negative integer\n' >&2
	exit 64
fi

case "$load_balancer" in
	consistent_hash|round_robin|no_load_balance)
		;;
	*)
		printf 'LOAD_BALANCER must be consistent_hash, round_robin, or no_load_balance\n' >&2
		exit 64
		;;
esac

for ((index = 1; index <= worker_count; index++)); do
	worker_nodes+=("worker${index}@${host_name}")
done

worker_tabs=(--window --title="DISTLB workers")
for ((index = 1; index <= worker_count; index++)); do
	node_name="worker${index}"
	worker_tabs+=(--tab --title="$node_name" -- bash -lc "cd '$project_root' && exec env DISTLB_COOKIE='$cookie' '$script_dir/start.sh' '$node_name' no_load_balance")
done

gnome-terminal "${worker_tabs[@]}"

# Give the worker applications time to start before the load-balancer connects.
sleep "${DISTLB_STARTUP_DELAY:-2}"

connect_expression="Enum.each([$(printf ':"%s",' "${worker_nodes[@]}" | sed 's/,$//')], &ServerNode.connect/1)"
gnome-terminal --window --title="DISTLB load balancer" -- bash -lc \
	"cd '$project_root' && exec env DISTLB_COOKIE='$cookie' '$script_dir/start.sh' load_balancer '$load_balancer' '$connect_expression'"

data_expression="Process.sleep(3000); DataGenerator.generate_traffic([:\"load_balancer@${host_name}\"], ${request_count}) |> IO.inspect(label: \"generated requests\")"
gnome-terminal --window --title="DISTLB data generator" -- bash -lc \
	"cd '$project_root' && exec env DISTLB_COOKIE='$cookie' '$script_dir/start.sh' data_generator consistent_hash '$data_expression'"
