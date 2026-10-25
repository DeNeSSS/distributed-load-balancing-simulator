#!/usr/bin/env bash

set -euo pipefail

# Alapértelmezések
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

# Elixir tömb a workerekből
worker_nodes_elixir="[$(printf ':"%s",' "${worker_nodes[@]}" | sed 's/,$//')]"

# --- 1. ABLAK: Workerek (Elosztott mód) ---
worker_args=()
for ((index = 1; index <= worker_count; index++)); do
    node_name="worker${index}"
    
    if [[ $index -eq 1 ]]; then
        worker_args+=(--window)
        
        # Az 1-es worker kap egy extra feladatot: vár 2 másodpercet (amíg a többi fül elindul), majd összeköti a node-okat
        worker_connect_expr="Task.start(fn -> Process.sleep(2000); Enum.each(${worker_nodes_elixir}, &ServerNode.connect/1) end)"
        safe_worker_connect="${worker_connect_expr//\"/\\\"}"
        
        bash_cmd="echo -ne \"\\033]0;${node_name}\\007\"; cd \"${project_root}\" && env DISTLB_COOKIE=\"${cookie}\" \"${script_dir}/start.sh\" -n \"${node_name}\" -l \"${load_balancer}\" -e \"${safe_worker_connect}\" || { echo -e \"\\n[Hiba] A futtatás leállt!\"; exec bash; }"
    else
        worker_args+=(--tab)
        # A többi worker simán elindul, megkapva a load_balancer beállítást
        bash_cmd="echo -ne \"\\033]0;${node_name}\\007\"; cd \"${project_root}\" && env DISTLB_COOKIE=\"${cookie}\" \"${script_dir}/start.sh\" -n \"${node_name}\" -l \"${load_balancer}\" || { echo -e \"\\n[Hiba] A futtatás leállt!\"; exec bash; }"
    fi

    worker_args+=(--command="bash -lc '$bash_cmd'")
done

gnome-terminal "${worker_args[@]}" 2>/dev/null

# Várunk, hogy a workerek (és a mesh hálózatuk) felálljon
sleep "${DISTLB_STARTUP_DELAY:-2}"

# --- 2. ABLAK: Data Generator (Közvetlenül a workerekkel) ---
service_args=(--window)

dg_cmd='echo -ne "\033]0;Data Generator\007"; cd "$1" && env DISTLB_COOKIE="$2" "$3/start.sh" -n data_generator -a data_generator -e "$4" || { echo -e "\n[Hiba] A futtatás leállt!"; exec bash; }'

# Itt regisztráljuk be a node-okat az add_nodes segítségével, majd indítjuk a forgalmat
data_expression="Process.sleep(3000); DataGenerator.add_nodes(${worker_nodes_elixir}); DataGenerator.generate_traffic(${request_count}) |> IO.inspect(label: \"generated requests\")"
safe_data="${data_expression//\"/\\\"}" 

service_args+=(--command="bash -lc '$dg_cmd' _ \"${project_root}\" \"${cookie}\" \"${script_dir}\" \"${safe_data}\"")

gnome-terminal "${service_args[@]}" 2>/dev/null