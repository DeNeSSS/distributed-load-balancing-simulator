#!/usr/bin/env bash

set -euo pipefail

# Alapértelmezett értékek
worker_count=""
load_balancer="round_robin"
request_count="20"

usage() {
    printf 'Usage: %s -w WORKER_COUNT [-l LOAD_BALANCER] [-r REQUEST_COUNT]\n' "$(basename "$0")" >&2
    printf 'Example: %s -w 3 -l round_robin -r 30\n' "$(basename "$0")" >&2
    exit 64
}

while getopts "w:l:r:h" opt; do
    case "$opt" in
        w) worker_count="$OPTARG" ;;
        l) load_balancer="$OPTARG" ;;
        r) request_count="$OPTARG" ;;
        h|*) usage ;;
    esac
done

if [[ -z "$worker_count" ]] || ! [[ "$worker_count" =~ ^[1-9][0-9]*$ ]]; then
    printf 'Error: -w WORKER_COUNT must be a positive integer\n' >&2
    usage
fi

if ! [[ "$request_count" =~ ^[0-9]+$ ]]; then
    printf 'Error: -r REQUEST_COUNT must be a non-negative integer\n' >&2
    usage
fi

cookie="${DISTLB_COOKIE:-distlb}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd -- "$script_dir/.." && pwd)"
host_name="$(hostname -s)"
worker_nodes=()

for ((index = 1; index <= worker_count; index++)); do
    worker_nodes+=("worker${index}@${host_name}")
done

worker_cmd='echo -ne "\033]0;$1\007"; cd "$2" && env DISTLB_COOKIE="$3" "$4/start.sh" -n "$1" -l no_load_balance || { echo -e "\n[Hiba] A futtatás leállt!"; exec bash; }'

# --- 1. ABLAK: Workerek ---
worker_args=()
for ((index = 1; index <= worker_count; index++)); do
    node_name="worker${index}"
    if [[ $index -eq 1 ]]; then
        worker_args+=(--window)
    else
        worker_args+=(--tab)
    fi
    worker_args+=(--command="bash -lc '$worker_cmd' _ \"${node_name}\" \"${project_root}\" \"${cookie}\" \"${script_dir}\"")
done

gnome-terminal "${worker_args[@]}" 2>/dev/null

sleep "${DISTLB_STARTUP_DELAY:-2}"

# --- 2. ABLAK: Load Balancer és Data Generator ---
service_args=(--window)

# 1. Fül: Load Balancer (Átállítja a módot :classic-ra, majd csatlakozik a workerekhez)
lb_cmd='echo -ne "\033]0;Load Balancer\007"; cd "$1" && env DISTLB_COOKIE="$2" "$3/start.sh" -n load_balancer -l "$4" -e "$5" || { echo -e "\n[Hiba] A futtatás leállt!"; exec bash; }'

worker_nodes_elixir="[$(printf ':"%s",' "${worker_nodes[@]}" | sed 's/,$//')]"
connect_expression="ServerNode.set_mode(:classic); Enum.each(${worker_nodes_elixir}, &ServerNode.connect/1)"
safe_connect="${connect_expression//\"/\\\"}"
service_args+=(--command="bash -lc '$lb_cmd' _ \"${project_root}\" \"${cookie}\" \"${script_dir}\" \"${load_balancer}\" \"${safe_connect}\"")

service_args+=(--tab)

# 2. Fül: Data Generator (Regisztrálja a Load Balancert és forgalmat indít)
dg_cmd='echo -ne "\033]0;Data Generator\007"; cd "$1" && env DISTLB_COOKIE="$2" "$3/start.sh" -n data_generator -a data_generator -e "$4" || { echo -e "\n[Hiba] A futtatás leállt!"; exec bash; }'
data_expression="Process.sleep(3000); DataGenerator.add_nodes([:\"load_balancer@${host_name}\"]); DataGenerator.generate_traffic(${request_count}) |> IO.inspect(label: \"generated requests\")"
safe_data="${data_expression//\"/\\\"}"
service_args+=(--command="bash -lc '$dg_cmd' _ \"${project_root}\" \"${cookie}\" \"${script_dir}\" \"${safe_data}\"")

gnome-terminal "${service_args[@]}" 2>/dev/null