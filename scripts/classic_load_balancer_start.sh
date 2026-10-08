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

# 1. WORKEREK EGY ABLAKBAN, KÜLÖN FÜLEKEN
worker_args=()
for ((index = 1; index <= worker_count; index++)); do
    node_name="worker${index}"

    # Az első worker új ablakot nyit, a többi fülként (tab) csatlakozik hozzá
    if [[ $index -eq 1 ]]; then
        worker_args+=(--window)
    else
        worker_args+=(--tab)
    fi

    # Felépítjük a belső bash parancsot dupla idézőjelekkel
    bash_cmd="echo -ne \"\\033]0;${node_name}\\007\"; cd \"${project_root}\" && env DISTLB_COOKIE=\"${cookie}\" \"${script_dir}/server_node_start.sh\" \"${node_name}\" no_load_balance || { echo -e \"\\n[Hiba] A futtatás leállt!\"; exec bash; }"

    # Hozzáadjuk az argumentumokhoz (--command használatával, ami garantálja a helyes fülkezelést)
    worker_args+=(--command="bash -lc '$bash_cmd'")
done

# Egyetlen parancsként indítjuk el a terminált - így biztosan egy ablakba kerülnek!
gnome-terminal "${worker_args[@]}" 2>/dev/null

# Várjuk meg amíg a workerek elindulnak
sleep "${DISTLB_STARTUP_DELAY:-2}"

# 2. LOAD BALANCER KÜLÖN ABLAKBAN, NÉVVEL ELÁTVA
connect_expression="Enum.each([$(printf ':"%s",' "${worker_nodes[@]}" | sed 's/,$//')], &ServerNode.connect/1)"

gnome-terminal --window -- bash -lc \
    'echo -ne "\033]0;${6}\007"; cd "$1" && env DISTLB_COOKIE="$2" "$3/load_balancer_start.sh" load_balancer "$4" "$5" || { echo -e "\n[Hiba] A futtatás leállt!"; exec bash; }' \
    _ "$project_root" "$cookie" "$script_dir" "$load_balancer" "$connect_expression" "Load Balancer"

# 3. DATA GENERATOR KÜLÖN ABLAKBAN, NÉVVEL ELÁTVA
data_expression="Process.sleep(3000); DataGenerator.generate_traffic([:\"load_balancer@${host_name}\"], ${request_count}) |> IO.inspect(label: \"generated requests\")"

gnome-terminal --window -- bash -lc \
    'echo -ne "\033]0;${5}\007"; cd "$1" && env DISTLB_COOKIE="$2" "$3/data_generator_start.sh" data_generator "$4" || { echo -e "\n[Hiba] A futtatás leállt!"; exec bash; }' \
    _ "$project_root" "$cookie" "$script_dir" "$data_expression" "Data Generator"