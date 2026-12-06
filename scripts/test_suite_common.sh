#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd -- "$script_dir/.." && pwd)"
dist_lb_start="$script_dir/dist_lb_start.sh"
classic_lb_start="$script_dir/classic_lb_start.sh"
stop_nodes="$script_dir/stop_beam_nodes.sh"
active_prefix=""

suite_cleanup() {
    if [[ -n "$active_prefix" ]]; then
        "$stop_nodes" -p "$active_prefix" ||
            printf 'Figyelem: a teszt node-ok automatikus leállítása sikertelen (%s).\n' "$active_prefix" >&2
    fi
}

trap suite_cleanup EXIT

suite_init() {
    mode="$1"
    load_balancer="$2"
    repeats="$3"
    route_by="${4:-queue}"
    classic_load_balancer="${5:-round_robin}"

    case "$mode" in
        dist)
            case "$load_balancer" in
                LoadBalancer.Delegator) load_balancer=delegator ;;
                LoadBalancer.DynamicPollPull) load_balancer=dynamic_poll_pull ;;
                LoadBalancer.DynamicPollPush) load_balancer=dynamic_poll_push ;;
                LoadBalancer.PeriodicPollPull) load_balancer=periodic_poll_pull ;;
                LoadBalancer.PeriodicPollPush) load_balancer=periodic_poll_push ;;
            esac
            case "$load_balancer" in
                delegator|dynamic_poll_pull|dynamic_poll_push|periodic_poll_pull|periodic_poll_push) ;;
                *)
                    printf 'Hiba: nem támogatott dist load balancer: %s\n' "$load_balancer" >&2
                    return 64
                    ;;
            esac
            case "$route_by" in
                queue|last_x_average) ;;
                *)
                    printf 'Hiba: nem támogatott ROUTE_BY: %s\n' "$route_by" >&2
                    return 64
                    ;;
            esac
            case "$classic_load_balancer" in
                round_robin|weighted_round_robin|ip_hash|id_hash) ;;
                *)
                    printf 'Hiba: nem támogatott classic stratégia: %s\n' "$classic_load_balancer" >&2
                    return 64
                    ;;
            esac
            if [[ "$load_balancer" != delegator && "$classic_load_balancer" != round_robin ]]; then
                printf 'Hiba: a classic stratégia csak a delegator load balancernél állítható be.\n' >&2
                return 64
            fi
            suite_start="$dist_lb_start"
            ;;
        classic)
            case "$load_balancer" in
                LoadBalancer.RoundRobin) load_balancer=round_robin ;;
                LoadBalancer.SmoothWeightedRoundRobin) load_balancer=weighted_round_robin ;;
                LoadBalancer.IpHash) load_balancer=ip_hash ;;
                LoadBalancer.IdHash) load_balancer=id_hash ;;
                LoadBalancer.ClassicDynamicPollPush) load_balancer=classic_dynamic_poll_push ;;
                LoadBalancer.ClassicPeriodicPollPush) load_balancer=classic_periodic_poll_push ;;
            esac
            case "$load_balancer" in
                round_robin|weighted_round_robin|ip_hash|id_hash|classic_dynamic_poll_push|classic_periodic_poll_push) ;;
                *)
                    printf 'Hiba: nem támogatott classic load balancer: %s\n' "$load_balancer" >&2
                    return 64
                    ;;
            esac
            if [[ "$load_balancer" == classic_dynamic_poll_push || "$load_balancer" == classic_periodic_poll_push ]]; then
                case "$route_by" in
                    queue|last_x_average) ;;
                    *)
                        printf 'Hiba: nem támogatott ROUTE_BY: %s\n' "$route_by" >&2
                        return 64
                        ;;
                esac
            fi
            suite_start="$classic_lb_start"
            ;;
        *)
            printf 'Hiba: a mód classic vagy dist lehet, ezt kaptam: %s\n' "$mode" >&2
            return 64
            ;;
    esac

    if ! command -v gnome-terminal >/dev/null 2>&1; then
        printf 'Hiba: a gnome-terminal nem található; a tesztek külön terminálokat igényelnek.\n' >&2
        return 69
    fi

    if ! [[ "$repeats" =~ ^[1-9][0-9]*$ ]]; then
        printf 'Hiba: az ismétlésszám pozitív egész legyen.\n' >&2
        return 64
    fi

    measurement_root="${DISTLB_MEASUREMENT_DIR:-$project_root/measurements}"
    mkdir -p "$measurement_root"
    timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
    run_id="$timestamp"
    variant_suffix=""
    if [[ "$mode" == dist && "$load_balancer" == delegator ]]; then
        variant_suffix="_${classic_load_balancer}"
    elif [[ "$mode" == dist ]]; then
        variant_suffix="_${route_by}"
    elif [[ "$load_balancer" == classic_dynamic_poll_push || "$load_balancer" == classic_periodic_poll_push ]]; then
        variant_suffix="_${route_by}"
    fi
    run_dir="$measurement_root/${load_balancer}_${mode}${variant_suffix}_${timestamp}"
    suffix=0
    while ! mkdir "$run_dir" 2>/dev/null; do
        suffix=$((suffix + 1))
        run_id="${timestamp}-${suffix}"
        run_dir="$measurement_root/${load_balancer}_${mode}${variant_suffix}_${run_id}"
    done

    printf 'Mérések könyvtára: %s/\n' "$run_dir"
}

run_case() {
    local test_type="$1"
    local worker_count="$2"
    local capacities="$3"
    local active_seconds="$4"
    local expression="$5"
    local repeat case_dir prefix expected_files actual_files

    for ((repeat = 1; repeat <= repeats; repeat++)); do
        case_dir="$run_dir/$test_type/repeat-$(printf '%02d' "$repeat")"
        mkdir -p "$case_dir"
        prefix="t$(printf '%s' "$run_id" | tr -cd '[:alnum:]')_${test_type:0:5}_${repeat}_"
        prefix="${prefix,,}"
        prefix="${prefix//-/_}"
        active_prefix="$prefix"

        printf '[%s, %s/%s, %s, %s] %s worker, mérések: %s\n' \
            "$load_balancer" "$repeat" "$repeats" "$route_by" "$classic_load_balancer" \
            "$worker_count" "$case_dir"

        local -a start_args=(
            -w "$worker_count"
            -c "$capacities"
            -l "$load_balancer"
            -n "$prefix"
            -e "$expression"
        )
        if [[ "$mode" == dist ]]; then
            start_args+=(-R "$route_by")
            start_args+=(-b "$classic_load_balancer")
        fi

        DISTLB_MEASUREMENT_RUN_DIR="$case_dir" \
            DISTLB_STARTUP_DELAY="${DISTLB_STARTUP_DELAY:-2}" \
            ROUTE_BY="$route_by" \
            "$suite_start" "${start_args[@]}"

        sleep "$((active_seconds + 10))"

        if ! "$stop_nodes" -p "$prefix"; then
            printf 'Hiba: nem sikerült szabályosan leállítani a teszt node-jait (%s).\n' "$prefix" >&2
            return 1
        fi
        active_prefix=""

        if [[ "$mode" == classic ]]; then
            expected_files=$((worker_count + 2))
        else
            expected_files=$((worker_count + 1))
        fi
        actual_files=0
        for ((attempt = 0; attempt < 20; attempt++)); do
            actual_files="$(find "$case_dir" -maxdepth 1 -type f -name '*.json' | wc -l)"
            ((actual_files >= expected_files)) && break
            sleep 0.5
        done

        if ((actual_files < expected_files)); then
            printf 'Hiba: %s mérési fájl helyett csak %s készült itt: %s\n' \
                "$expected_files" "$actual_files" "$case_dir" >&2
            return 1
        fi
    done
}

normal_tasks='Generator.set_request_generator(fn count -> :rand.seed(:exsss, {42, 43, 44}); for _ <- 1..count, do: (:rand.uniform(101) + 49) / 1000 end)'
variable_tasks='Generator.set_request_generator(fn count -> :rand.seed(:exsss, {42, 43, 44}); for _ <- 1..count, do: (case :rand.uniform(10) do 1 -> 0.91; _ -> 0.01 end) end)'

finish_suite() {
    printf 'A tesztfutás befejeződött. Eredmények: %s/\n' "$run_dir"
}
