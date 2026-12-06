#!/usr/bin/env bash

set -euo pipefail

worker_count=""
worker_capacities=""
load_balancer="round_robin"
request_count="20"
tps=""
duration=""
generator_eval=""
traffic_options_supplied=false
node_prefix="worker"

usage() {
    printf 'Usage: %s -w WORKER_COUNT [-c MAX_LOADS] [-l LOAD_BALANCER] [-r REQUEST_COUNT] [-t TPS] [-d DURATION_SECONDS] [-e GENERATOR_EVAL] [-n NODE_PREFIX]\n' "$(basename "$0")" >&2
    printf 'Load balancers: round_robin, weighted_round_robin, ip_hash, id_hash, classic_dynamic_poll_push, classic_periodic_poll_push\n' >&2
    printf 'Example: %s -w 3 -c 1,1,2 -l weighted_round_robin -e '\''Generator.generate_traffic_tps(100, 10)'\''\n' "$(basename "$0")" >&2
    exit 64
}

while getopts "w:c:l:r:t:d:e:n:h" opt; do
    case "$opt" in
        w) worker_count="$OPTARG" ;;
        c) worker_capacities="$OPTARG" ;;
        l) load_balancer="$OPTARG" ;;
        r) request_count="$OPTARG"; traffic_options_supplied=true ;;
        t) tps="$OPTARG"; traffic_options_supplied=true ;;
        d) duration="$OPTARG"; traffic_options_supplied=true ;;
        e) generator_eval="$OPTARG" ;;
        n) node_prefix="$OPTARG" ;;
        h|*) usage ;;
    esac
done

case "$load_balancer" in
    round_robin|weighted_round_robin|ip_hash|id_hash|classic_dynamic_poll_push|classic_periodic_poll_push) ;;
    *)
        printf 'Error: -l LOAD_BALANCER must be a supported classic load balancer\n' >&2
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

if [[ -n "$tps" ]] &&
    { ! [[ "$tps" =~ ^[0-9]+([.][0-9]+)?$ ]] || ! awk -v value="$tps" 'BEGIN { exit !(value > 0) }'; }; then
    printf 'Error: -t TPS must be a positive number\n' >&2
    usage
fi

if [[ -n "$duration" ]] &&
    { ! [[ "$duration" =~ ^[0-9]+([.][0-9]+)?$ ]] || ! awk -v value="$duration" 'BEGIN { exit !(value > 0) }'; }; then
    printf 'Error: -d DURATION_SECONDS must be a positive number\n' >&2
    usage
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

worker_nodes_elixir="[$(printf ':"%s",' "${worker_nodes[@]}" | sed 's/,$//')]"
worker_args=()

for ((index = 1; index <= worker_count; index++)); do
    node_name="${node_prefix}${index}"
    if [[ $index -eq 1 ]]; then
        worker_args+=(--window)
    else
        worker_args+=(--tab)
    fi

    printf -v worker_command \
        'echo -ne "\\033]0;%s\\007"; cd %q && env DISTLB_COOKIE=%q %q/start.sh -n %q -l no_load_balance -m %q || { echo -e "\\n[Hiba] A futtatás leállt!"; exec bash; }' \
        "$node_name" "$project_root" "$cookie" "$script_dir" "$node_name" "${worker_max_loads[index-1]}"
    printf -v terminal_command 'bash -lc %q' "$worker_command"
    worker_args+=(--command="$terminal_command")
done

gnome-terminal "${worker_args[@]}" 2>/dev/null
sleep "${DISTLB_STARTUP_DELAY:-2}"

service_args=(--window)
load_balancer_node="${node_prefix}lb"
generator_node="${node_prefix}g"
connect_expression="ServerNode.set_mode(:classic); Enum.each(${worker_nodes_elixir}, &ServerNode.connect/1)"

printf -v load_balancer_command \
    'echo -ne "\\033]0;Load Balancer\\007"; cd %q && env DISTLB_COOKIE=%q %q/start.sh -n %q -l %q -e %q || { echo -e "\\n[Hiba] A futtatás leállt!"; exec bash; }' \
    "$project_root" "$cookie" "$script_dir" "$load_balancer_node" "$load_balancer" "$connect_expression"
printf -v terminal_command 'bash -lc %q' "$load_balancer_command"
service_args+=(--command="$terminal_command")
service_args+=(--tab)

if [[ -n "$generator_eval" ]]; then
    traffic_expression="$generator_eval"
elif [[ -n "$tps" ]]; then
    traffic_expression="Generator.generate_traffic_tps(${request_count}, ${tps}) |> IO.inspect(label: \"generated requests\")"
elif [[ -n "$duration" ]]; then
    traffic_expression="Generator.generate_traffic_interval(${request_count}, round(${duration} * 1000)) |> IO.inspect(label: \"generated requests\")"
else
    traffic_expression="Generator.generate_traffic(${request_count}) |> IO.inspect(label: \"generated requests\")"
fi

data_expression="Process.sleep(3000); Generator.add_nodes([:\"${load_balancer_node}@${host_name}\"]); ${traffic_expression}"
printf -v generator_command \
    'echo -ne "\\033]0;Generator\\007"; cd %q && env DISTLB_COOKIE=%q %q/start.sh -n %q -a generator -e %q || { echo -e "\\n[Hiba] A futtatás leállt!"; exec bash; }' \
    "$project_root" "$cookie" "$script_dir" "$generator_node" "$data_expression"
printf -v terminal_command 'bash -lc %q' "$generator_command"
service_args+=(--command="$terminal_command")

gnome-terminal "${service_args[@]}" 2>/dev/null
