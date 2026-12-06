#!/usr/bin/env bash

set -euo pipefail

cookie="${DISTLB_COOKIE:-distlb}"
stopper_name="distlb_stopper_$$"
host_name="$(hostname -s)"
node_prefix=""
beam_pids=()
node_names=()

while getopts "p:h" opt; do
    case "$opt" in
        p) node_prefix="$OPTARG" ;;
        h)
            printf 'Usage: %s [-p NODE_PREFIX]\n' "$(basename "$0")"
            exit 0
            ;;
        *) exit 64 ;;
    esac
done

while read -r pid args; do
    [[ -n "$pid" ]] || continue

    node_name=""
    long_name=""
    read -r -a command_args <<< "$args"

    for ((index = 0; index < ${#command_args[@]}; index++)); do
        case "${command_args[index]}" in
            -sname|--sname|-name|--name)
                node_name="${command_args[index + 1]:-}"
                if [[ "${command_args[index]}" == "-name" ||
                    "${command_args[index]}" == "--name" ]]; then
                    long_name="true"
                fi
                ;;
        esac
    done

    [[ -n "$node_name" ]] || continue
    if [[ -n "$node_prefix" && "$node_name" != "$node_prefix"* ]]; then
        continue
    fi
    beam_pids+=("$pid")

    if [[ "$long_name" == "true" ]]; then
        node_names+=("$node_name")
    else
        node_names+=("${node_name}@${host_name}")
    fi
done < <(
    ps -eo pid=,args= |
        awk '$2 ~ /(^|\/)beam(\.smp)?$/ && $0 ~ /[[:space:]]--?(sname|name)[[:space:]]/ {print}'
)

if ((${#node_names[@]} == 0)); then
    printf 'Nincs futó BEAM node.\n'
    exit 0
fi

printf 'Szabályos leállítás %s node-on...\n' "${#node_names[@]}"

nodes_csv="$(IFS=,; printf '%s' "${node_names[*]}")"
if ! DISTLB_STOP_NODES="$nodes_csv" elixir --sname "$stopper_name" --cookie "$cookie" -e '
  nodes =
    System.get_env("DISTLB_STOP_NODES")
    |> String.split(",", trim: true)
    |> Enum.map(&String.to_atom/1)

  results = Enum.map(nodes, fn node ->
    apps_result =
      Enum.reduce([:generator, :server_node], :ok, fn app, :ok ->
        process_name = if app == :generator, do: Generator, else: ServerNode

        case :rpc.call(node, Process, :whereis, [process_name]) do
          pid when is_pid(pid) ->
            case :rpc.call(node, GenServer, :stop, [pid, :normal, 5_000]) do
              :ok -> :ok
              reason ->
                IO.puts(:stderr, "Process leállítása sikertelen #{node}/#{app}: #{inspect(reason)}")
                :error
            end

          nil ->
            :ok

          {:badrpc, reason} ->
            IO.puts(:stderr, "Process keresése sikertelen #{node}/#{app}: #{inspect(reason)}")
            :error
        end
      end)

    case {apps_result, :rpc.call(node, :init, :stop, [])} do
      {:ok, :ok} ->
        IO.puts("Leállítás elküldve: #{node}")
        :ok

      result ->
        IO.puts(:stderr, "Node leállítása sikertelen #{node}: #{inspect(result)}")
        :error
    end
  end)

  if :error in results, do: System.halt(1)
'; then
    printf 'Az RPC-leállítás sikertelen, SIGTERM fallback következik.\n' >&2
    for pid in "${beam_pids[@]}"; do
        kill "$pid" 2>/dev/null || true
    done
fi

deadline=$((SECONDS + ${DISTLB_STOP_TIMEOUT:-10}))
while ((SECONDS < deadline)); do
    running=0
    for pid in "${beam_pids[@]}"; do
        process_state="$(ps -p "$pid" -o stat= 2>/dev/null | tr -d '[:space:]' || true)"
        if [[ -n "$process_state" && "$process_state" != Z* ]]; then
            running=1
            break
        fi
    done

    ((running == 0)) && exit 0
    sleep 0.2
done

printf 'Néhány BEAM node nem állt le időben; SIGTERM küldése.\n' >&2
for pid in "${beam_pids[@]}"; do
    kill "$pid" 2>/dev/null || true
done
