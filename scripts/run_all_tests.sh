#!/usr/bin/env bash

set -uo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
basic_runner="$script_dir/run_basic_tests.sh"
detailed_runner="$script_dir/run_detailed_tests.sh"
source "$script_dir/test_selection_common.sh"

mode="all"
repeats="1"
test_selection=""
test_selection_set=0
interactive=0
config_selection=""
config_selection_set=0
interactive_configurations=0

usage() {
    printf 'Használat: %s [-m|--mode all|classic|dist] [-r|--repeats COUNT] [-t|--tests LISTA | -i|--interactive] [-c|--configurations LISTA | -C|--interactive-configurations]\n' "$(basename "$0")"
    printf 'A tesztek: 1=small-3-workers, 2=mixed-90, 3=mixed-100, 4=mixed-120, 5=equal-10-workers-120, 6=burst, 7=variable-task-120.\n'
    printf 'A LISTA vesszővel elválasztott sorszámokból vagy tartományokból állhat (például 1,3-4); a kiválasztás minden konfigurációra érvényes.\n'
    printf 'Az -i/--interactive kilistázza a teszteket, majd bekéri a futtatandó sorszámokat.\n'
    printf 'A -c/--configurations konfiguráció-sorszámokat választ; a -C/--interactive-configurations listázza a konfigurációkat és bekéri a választást.\n'
    printf 'Példa: %s --mode dist --interactive-configurations --tests 1,3-4\n' "$(basename "$0")"
}

while (($#)); do
    case "$1" in
        -m|--mode)
            if (($# < 2)); then
                printf 'Hiba: a --mode értéke hiányzik.\n' >&2
                usage
                exit 64
            fi
            mode="$2"
            shift 2
            ;;
        --mode=*)
            mode="${1#*=}"
            shift
            ;;
        -r|--repeats)
            if (($# < 2)); then
                printf 'Hiba: a --repeats értéke hiányzik.\n' >&2
                usage
                exit 64
            fi
            repeats="$2"
            shift 2
            ;;
        --repeats=*)
            repeats="${1#*=}"
            shift
            ;;
        -t|--tests)
            if (($# < 2)); then
                printf 'Hiba: a --tests értéke hiányzik.\n' >&2
                usage >&2
                exit 64
            fi
            test_selection="$2"
            test_selection_set=1
            shift 2
            ;;
        --tests=*)
            test_selection="${1#*=}"
            test_selection_set=1
            shift
            ;;
        -i|--interactive)
            interactive=1
            shift
            ;;
        -c|--configurations)
            if (($# < 2)); then
                printf 'Hiba: a --configurations értéke hiányzik.\n' >&2
                usage >&2
                exit 64
            fi
            config_selection="$2"
            config_selection_set=1
            shift 2
            ;;
        --configurations=*)
            config_selection="${1#*=}"
            config_selection_set=1
            shift
            ;;
        -C|--interactive-configurations)
            interactive_configurations=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            printf 'Hiba: ismeretlen argumentum: %s\n' "$1" >&2
            usage
            exit 64
            ;;
    esac
done

case "$mode" in
    all|classic|dist) ;;
    *)
        printf 'Hiba: a mód all, classic vagy dist lehet.\n' >&2
        usage
        exit 64
        ;;
esac

if [[ -n "$repeats" ]] && ! [[ "$repeats" =~ ^[1-9][0-9]*$ ]]; then
    printf 'Hiba: az ismétlésszám pozitív egész legyen.\n' >&2
    exit 64
fi

if ((interactive && test_selection_set)); then
    printf 'Hiba: a --tests és a --interactive egyszerre nem használható.\n' >&2
    exit 64
fi
if ((interactive_configurations && config_selection_set)); then
    printf 'Hiba: a --configurations és a --interactive-configurations egyszerre nem használható.\n' >&2
    exit 64
fi

scenarios=(small-3-workers mixed-90 mixed-100 mixed-120 equal-10-workers-120 burst variable-task-120)
if ((interactive)); then
    printf 'Elérhető tesztek:\n'
    for index in "${!scenarios[@]}"; do
        printf '  %s) %s\n' "$((index + 1))" "${scenarios[$index]}"
    done
    prompt_test_selection "${#scenarios[@]}" || exit $?
elif ((test_selection_set)); then
    parse_test_selection "$test_selection" "${#scenarios[@]}" || exit $?
else
    for ((index = 1; index <= ${#scenarios[@]}; index++)); do
        selected_test_indices+=("$index")
    done
fi

basic_test_indices=()
detailed_test_indices=()
for test_index in "${selected_test_indices[@]}"; do
    if ((test_index <= 4)); then
        basic_test_indices+=("$test_index")
    else
        detailed_test_indices+=("$((test_index - 4))")
    fi
done
basic_test_selection_csv="$(IFS=,; printf '%s' "${basic_test_indices[*]}")"
detailed_test_selection_csv="$(IFS=,; printf '%s' "${detailed_test_indices[*]}")"

if [[ "$mode" == all || "$mode" == dist ]]; then
    dist_algorithms=(
        LoadBalancer.Delegator
        LoadBalancer.DynamicPollPull
        LoadBalancer.DynamicPollPush
        LoadBalancer.PeriodicPollPull
        LoadBalancer.PeriodicPollPush
    )
else
    dist_algorithms=()
fi
dist_route_modes=(queue last_x_average)
delegated_classic_algorithms=(
    LoadBalancer.RoundRobin
    LoadBalancer.SmoothWeightedRoundRobin
    LoadBalancer.IpHash
    LoadBalancer.IdHash
)

if [[ "$mode" == all || "$mode" == classic ]]; then
    classic_algorithms=("${delegated_classic_algorithms[@]}")
    classic_routed_algorithms=(
        LoadBalancer.ClassicDynamicPollPush
        LoadBalancer.ClassicPeriodicPollPush
    )
else
    classic_algorithms=()
    classic_routed_algorithms=()
fi

test_algorithms=()
test_modes=()
test_routes=()
test_classic_strategies=()

add_test() {
    local algorithm="$1"
    local algorithm_mode="$2"
    local route_by="${3:-}"
    local classic_strategy="${4:-}"

    test_algorithms+=("$algorithm")
    test_modes+=("$algorithm_mode")
    test_routes+=("$route_by")
    test_classic_strategies+=("$classic_strategy")
}

for algorithm in "${dist_algorithms[@]}"; do
    if [[ "$algorithm" == LoadBalancer.Delegator ]]; then
        for classic_algorithm in "${delegated_classic_algorithms[@]}"; do
            case "$classic_algorithm" in
                LoadBalancer.RoundRobin) classic_strategy=round_robin ;;
                LoadBalancer.SmoothWeightedRoundRobin) classic_strategy=weighted_round_robin ;;
                LoadBalancer.IpHash) classic_strategy=ip_hash ;;
                LoadBalancer.IdHash) classic_strategy=id_hash ;;
            esac
            add_test "$algorithm" dist queue "$classic_strategy"
        done
        continue
    fi

    for route_by in "${dist_route_modes[@]}"; do
        add_test "$algorithm" dist "$route_by"
    done
done

for algorithm in "${classic_algorithms[@]}"; do
    add_test "$algorithm" classic
done

for algorithm in "${classic_routed_algorithms[@]}"; do
    for route_by in "${dist_route_modes[@]}"; do
        add_test "$algorithm" classic "$route_by"
    done
done

config_count="${#test_algorithms[@]}"
config_labels=()
for index in "${!test_algorithms[@]}"; do
    algorithm="${test_algorithms[$index]}"
    algorithm_mode="${test_modes[$index]}"
    route_by="${test_routes[$index]}"
    classic_strategy="${test_classic_strategies[$index]}"
    case "$algorithm" in
        LoadBalancer.Delegator)
            label="dist delegator ${classic_strategy//_/-}"
            ;;
        LoadBalancer.DynamicPollPull)
            label="dist dynamic poll pull $route_by"
            ;;
        LoadBalancer.DynamicPollPush)
            label="dist dynamic poll push $route_by"
            ;;
        LoadBalancer.ClassicDynamicPollPush)
            label="classic dynamic poll push $route_by"
            ;;
        LoadBalancer.PeriodicPollPull)
            label="dist periodic poll pull $route_by"
            ;;
        LoadBalancer.PeriodicPollPush)
            label="dist periodic poll push $route_by"
            ;;
        LoadBalancer.RoundRobin)
            label="classic round-robin"
            ;;
        LoadBalancer.SmoothWeightedRoundRobin)
            label="classic weighted round-robin"
            ;;
        LoadBalancer.IpHash)
            label="classic ip-hash"
            ;;
        LoadBalancer.IdHash)
            label="classic id-hash"
            ;;
        LoadBalancer.ClassicPeriodicPollPush)
            label="classic periodic poll push $route_by"
            ;;
        *)
            printf 'Hiba: nincs megjelenítési név a konfigurációhoz: %s\n' "$algorithm" >&2
            exit 70
            ;;
    esac
    config_labels+=("$label")
done

if ((interactive_configurations)); then
    printf 'Elérhető konfigurációk (%s mód):\n' "$mode"
    for index in "${!config_labels[@]}"; do
        printf '  %s) %s\n' "$((index + 1))" "${config_labels[$index]}"
    done
    prompt_test_selection "$config_count" configurations || exit $?
    selected_config_indices=("${selected_test_indices[@]}")
elif ((config_selection_set)); then
    parse_test_selection "$config_selection" "$config_count" || exit $?
    selected_config_indices=("${selected_test_indices[@]}")
else
    for ((index = 1; index <= config_count; index++)); do
        selected_config_indices+=("$index")
    done
fi

failed=()
current=0
total="${#selected_config_indices[@]}"

run_test() {
    local config_index="$1"
    local algorithm="${test_algorithms[$((config_index - 1))]}"
    local algorithm_mode="${test_modes[$((config_index - 1))]}"
    local route_by="${test_routes[$((config_index - 1))]}"
    local classic_strategy="${test_classic_strategies[$((config_index - 1))]}"
    local -a runner_args=(--mode "$algorithm_mode")

    current=$((current + 1))
    if [[ -n "$repeats" ]]; then
        runner_args+=(--repeats "$repeats")
    fi
    if [[ -n "$route_by" ]]; then
        runner_args+=(--route-by "$route_by")
    fi
    if [[ -n "$classic_strategy" ]]; then
        runner_args+=(--classic-strategy "$classic_strategy")
    fi

    printf '\n[%s/%s] Tesztek %s: %s (%s%s%s)\n' \
        "$current" "$total" "$config_index" "$algorithm" "$algorithm_mode" "${route_by:+, $route_by}" \
        "${classic_strategy:+, $classic_strategy}"

    if [[ -n "$basic_test_selection_csv" ]]; then
        if "$basic_runner" "${runner_args[@]}" --tests "$basic_test_selection_csv" "$algorithm"; then
            printf '[OK] Alapszett: %s (%s%s%s)\n' "$algorithm" "$algorithm_mode" \
                "${route_by:+, $route_by}" "${classic_strategy:+, $classic_strategy}"
        else
            local status=$?
            printf '[HIBA: %s] Alapszett: %s (%s%s%s)\n' "$status" "$algorithm" \
                "$algorithm_mode" "${route_by:+, $route_by}" \
                "${classic_strategy:+, $classic_strategy}" >&2
            failed+=("$algorithm alapszett ($algorithm_mode${route_by:+, $route_by}${classic_strategy:+, $classic_strategy})")
        fi
    fi

    if [[ -n "$detailed_test_selection_csv" ]]; then
        if "$detailed_runner" "${runner_args[@]}" --tests "$detailed_test_selection_csv" "$algorithm"; then
            printf '[OK] Detailed tesztek: %s (%s%s%s)\n' "$algorithm" "$algorithm_mode" \
                "${route_by:+, $route_by}" "${classic_strategy:+, $classic_strategy}"
        else
            local status=$?
            printf '[HIBA: %s] Detailed tesztek: %s (%s%s%s)\n' "$status" "$algorithm" \
                "$algorithm_mode" "${route_by:+, $route_by}" \
                "${classic_strategy:+, $classic_strategy}" >&2
            failed+=("$algorithm detailed ($algorithm_mode${route_by:+, $route_by}${classic_strategy:+, $classic_strategy})")
        fi
    fi
}

for config_index in "${selected_config_indices[@]}"; do
    run_test "$config_index"
done

if ((${#failed[@]} > 0)); then
    printf '\nBefejezve hibákkal: %s/%s konfigurációs futás sikertelen.\n' \
        "${#failed[@]}" "$total" >&2
    printf 'Sikertelen futások:\n' >&2
    printf '  - %s\n' "${failed[@]}" >&2
    exit 1
fi

printf '\nMind a %s kiválasztott konfiguráció sikeresen lefutott.\n' "$total"
