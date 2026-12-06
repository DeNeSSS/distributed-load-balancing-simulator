#!/usr/bin/env bash

set -euo pipefail

# Alapértelmezések
worker_count=""
load_balancer="dynamic_poll_pull"
classic_load_balancer="${CLASSIC_LOAD_BALANCER:-round_robin}"
route_by="${ROUTE_BY:-queue}"
request_count="20"
tps=""
duration=""
worker_capacities=""
generator_eval=""
traffic_options_supplied=false
node_prefix="worker"

usage() {
    printf 'Usage: %s -w WORKER_COUNT [-c MAX_LOADS] [-l LOAD_BALANCER] [-b CLASSIC_LOAD_BALANCER] [-R ROUTE_BY] [-r REQUEST_COUNT] [-t TPS] [-d DURATION_SECONDS] [-e GENERATOR_EVAL] [-n NODE_PREFIX]\n' "$(basename "$0")" >&2
    printf 'Load balancers: delegator, dynamic_poll_pull, dynamic_poll_push, periodic_poll_pull, periodic_poll_push\n' >&2
    printf 'Classic strategies: round_robin, weighted_round_robin, ip_hash, id_hash\n' >&2
    printf 'ROUTE_BY: queue, last_x_average\n' >&2
    printf 'MAX_LOADS is a comma-separated value for each worker, e.g. -c 1,1,2\n' >&2
    printf 'GENERATOR_EVAL is an Elixir expression run after workers are registered; it replaces -r/-t/-d traffic generation.\n' >&2
    printf 'Example: %s -w 3 -c 1,1,2 -l dynamic_poll_pull -r 30 -t 10\n' "$(basename "$0")" >&2
    exit 64
}

while getopts "w:c:l:b:R:r:t:d:e:n:h" opt; do
    case "$opt" in
        w) worker_count="$OPTARG" ;;
        c) worker_capacities="$OPTARG" ;;
        l) load_balancer="$OPTARG" ;;
        b) classic_load_balancer="$OPTARG" ;;
        R) route_by="$OPTARG" ;;
        r) request_count="$OPTARG"; traffic_options_supplied=true ;;
        t) tps="$OPTARG"; traffic_options_supplied=true ;;
        d) duration="$OPTARG"; traffic_options_supplied=true ;;
        e) generator_eval="$OPTARG" ;;
        n) node_prefix="$OPTARG" ;;
        h|*) usage ;;
    esac

    case "$classic_load_balancer" in
        round_robin|weighted_round_robin|ip_hash|id_hash) ;;
        *)
            printf 'Error: -b CLASSIC_LOAD_BALANCER must be a supported classic strategy\n' >&2
            usage
            ;;
    esac

    case "$route_by" in
        queue|last_x_average) ;;
        *)
            printf 'Error: -R ROUTE_BY must be queue or last_x_average\n' >&2
            usage
            ;;
    esac
done

case "$load_balancer" in
    delegator|dynamic_poll_pull|dynamic_poll_push|periodic_poll_pull|periodic_poll_push) ;;
    *)
        printf 'Error: -l LOAD_BALANCER must be one of the distributed load balancers\n' >&2
        usage
        ;;
esac

if [[ -z "$worker_count" ]] || ! [[ "$worker_count" =~ ^[1-9][0-9]*$ ]]; then
    printf 'Error: -w WORKER_COUNT must be a positive integer\n' >&2
    usage
fi

if ! [[ "$node_prefix" =~ ^[a-z][a-zA-Z0-9_]*$ ]]; then
    printf 'Error: -n NODE_PREFIX must start with a lowercase letter and contain only letters, digits, or underscores\n' >&2
    usage
fi

if [[ -n "$worker_capacities" ]]; then
    IFS=, read -r -a worker_max_loads <<< "$worker_capacities"
    if [[ ${#worker_max_loads[@]} -ne $worker_count ]]; then
        printf 'Error: -c must provide exactly one capacity for each worker (-w %s)\n' "$worker_count" >&2
        usage
    fi
    for max_load in "${worker_max_loads[@]}"; do
        if ! [[ "$max_load" =~ ^[1-9][0-9]*$ ]]; then
            printf 'Error: each -c capacity must be a positive integer\n' >&2
            usage
        fi
    done
else
    worker_max_loads=()
    for ((index = 1; index <= worker_count; index++)); do
        worker_max_loads+=(1)
    done
fi

if [[ -n "$generator_eval" && "$traffic_options_supplied" == true ]]; then
    printf 'Error: -e replaces traffic generation; do not combine it with -r, -t, or -d\n' >&2
    usage
fi

if ! [[ "$request_count" =~ ^[0-9]+$ ]]; then
    printf 'Error: -r REQUEST_COUNT must be a non-negative integer\n' >&2
    usage
fi

if [[ -n "$tps" ]]; then
    if ! [[ "$tps" =~ ^[0-9]+([.][0-9]+)?$ ]] || ! awk -v value="$tps" 'BEGIN { exit !(value > 0) }'; then
        printf 'Error: -t TPS must be a positive number\n' >&2
        usage
    fi
fi

if [[ -n "$duration" ]]; then
    if ! [[ "$duration" =~ ^[0-9]+([.][0-9]+)?$ ]] || ! awk -v value="$duration" 'BEGIN { exit !(value > 0) }'; then
        printf 'Error: -d DURATION_SECONDS must be a positive number\n' >&2
        usage
    fi
fi

if [[ -n "$tps" && -n "$duration" ]]; then
    printf 'Warning: -t TPS takes precedence; -d DURATION_SECONDS will be ignored\n' >&2
fi

cookie="${DISTLB_COOKIE:-distlb}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd -- "$script_dir/.." && pwd)"
host_name="$(hostname -s)"
worker_nodes=()

for ((index = 1; index <= worker_count; index++)); do
    worker_nodes+=("${node_prefix}${index}@${host_name}")
done

# Elixir tömb a workerekből
worker_nodes_elixir="[$(printf ':"%s",' "${worker_nodes[@]}" | sed 's/,$//')]"

# --- 1. ABLAK: Workerek (Elosztott mód) ---
worker_args=()
for ((index = 1; index <= worker_count; index++)); do
    node_name="${node_prefix}${index}"

    if [[ $index -eq 1 ]]; then
        worker_args+=(--window)
    else
        worker_args+=(--tab)
    fi

    peer_nodes=()
    for ((peer_index = index + 1; peer_index <= worker_count; peer_index++)); do
        peer_nodes+=("${worker_nodes[peer_index-1]}")
    done

    start_args=(
        -n "$node_name"
        -l "$load_balancer"
        -m "${worker_max_loads[index-1]}"
    )
    if ((${#peer_nodes[@]} > 0)); then
        peer_nodes_elixir="[$(printf ':"%s",' "${peer_nodes[@]}" | sed 's/,$//')]"
        worker_connect_expr="Task.start(fn -> Process.sleep(2000); Enum.each(${peer_nodes_elixir}, &ServerNode.connect/1) end)"
        start_args+=(-e "$worker_connect_expr")
    fi

    printf -v start_command '%q ' "${start_args[@]}"
    bash_cmd="echo -ne \"\\033]0;${node_name}\\007\"; cd \"${project_root}\" && env DISTLB_COOKIE=\"${cookie}\" CLASSIC_LOAD_BALANCER=\"${classic_load_balancer}\" ROUTE_BY=\"${route_by}\" \"${script_dir}/start.sh\" ${start_command}|| { echo -e \"\\n[Hiba] A futtatás leállt!\"; exec bash; }"
    worker_args+=(--command="bash -lc '$bash_cmd'")
done

gnome-terminal "${worker_args[@]}" 2>/dev/null

# Várunk, hogy a workerek (és a mesh hálózatuk) felálljon
sleep "${DISTLB_STARTUP_DELAY:-2}"

# --- 2. ABLAK: Data Generator (Közvetlenül a workerekkel) ---
service_args=(--window)

generator_node="${node_prefix}g"
dg_cmd='echo -ne "\033]0;Generator\007"; cd "$1" && env DISTLB_COOKIE="$2" "$3/start.sh" -n "$5" -a generator -e "$4" || { echo -e "\n[Hiba] A futtatás leállt!"; exec bash; }'

# Itt regisztráljuk be a node-okat az add_nodes segítségével, majd indítjuk a forgalmat
if [[ -n "$generator_eval" ]]; then
    traffic_expression="$generator_eval"
elif [[ -n "$tps" ]]; then
    traffic_expression="Generator.generate_traffic_tps(${request_count}, ${tps})"
elif [[ -n "$duration" ]]; then
    traffic_expression="Generator.generate_traffic_interval(${request_count}, round(${duration} * 1000))"
else
    traffic_expression="Generator.generate_traffic(${request_count})"
fi

data_expression="Process.sleep(3000); Generator.add_nodes(${worker_nodes_elixir}); ${traffic_expression} |> IO.inspect(label: \"generated requests\")"
if [[ -n "$generator_eval" ]]; then
    data_expression="Process.sleep(3000); Generator.add_nodes(${worker_nodes_elixir}); ${generator_eval}"
fi

printf -v generator_command 'bash -lc %q _ %q %q %q %q %q' \
    "$dg_cmd" "$project_root" "$cookie" "$script_dir" "$data_expression" "$generator_node"
service_args+=(--command="$generator_command")

gnome-terminal "${service_args[@]}" 2>/dev/null