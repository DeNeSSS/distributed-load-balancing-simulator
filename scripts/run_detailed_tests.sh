#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$script_dir/test_suite_common.sh"
source "$script_dir/test_selection_common.sh"

mode=dist
load_balancer=""
repeats="${DISTLB_TEST_REPEATS:-1}"
route_by=queue
classic_load_balancer=round_robin
test_selection=""
test_selection_set=0
interactive=0
while (($#)); do
    case "$1" in
        -m|--mode)
            (($# >= 2)) || { printf 'A -m/--mode opció értéke hiányzik.\n' >&2; exit 64; }
            mode="$2"
            shift 2
            ;;
        --mode=*)
            mode="${1#*=}"
            shift
            ;;
        -r|--repeats)
            (($# >= 2)) || { printf 'A -r/--repeats opció értéke hiányzik.\n' >&2; exit 64; }
            repeats="$2"
            shift 2
            ;;
        --repeats=*)
            repeats="${1#*=}"
            shift
            ;;
        -R|--route-by)
            (($# >= 2)) || { printf 'A --route-by opció értéke hiányzik.\n' >&2; exit 64; }
            route_by="$2"
            shift 2
            ;;
        --route-by=*)
            route_by="${1#*=}"
            shift
            ;;
        -b|--classic-strategy)
            (($# >= 2)) || { printf 'A --classic-strategy opció értéke hiányzik.\n' >&2; exit 64; }
            classic_load_balancer="$2"
            shift 2
            ;;
        --classic-strategy=*)
            classic_load_balancer="${1#*=}"
            shift
            ;;
        -t|--tests)
            (($# >= 2)) || { printf 'A -t/--tests opció értéke hiányzik.\n' >&2; exit 64; }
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
        -h|--help)
            printf 'Használat: %s [-m|--mode dist|classic] [-r|--repeats COUNT] [-R ROUTE_BY] [-b CLASSIC_STRATEGY] [-t|--tests LISTA | -i|--interactive] LOAD_BALANCER\n' "$(basename "$0")" >&2
            printf 'A tesztek: 1=equal-10-workers-120, 2=burst, 3=variable-task-120.\n' >&2
            printf 'Példa: %s --mode classic --repeats 5 LoadBalancer.RoundRobin\n' "$(basename "$0")" >&2
            exit 0
            ;;
        -*)
            printf 'Ismeretlen opció: %s\n' "$1" >&2
            exit 64
            ;;
        *)
            [[ -z "$load_balancer" ]] || { printf 'Csak egy load balancer adható meg.\n' >&2; exit 64; }
            load_balancer="$1"
            shift
            ;;
    esac
done

if [[ -z "$load_balancer" ]]; then
    printf 'Használat: %s [-m|--mode dist|classic] LOAD_BALANCER\n' "$(basename "$0")" >&2
    exit 64
fi

if ((interactive && test_selection_set)); then
    printf 'Hiba: a --tests és a --interactive egyszerre nem használható.\n' >&2
    exit 64
fi

detailed_scenarios=(equal-10-workers-120 burst variable-task-120)
if ((interactive)); then
    printf 'Elérhető detailed tesztek:\n'
    for index in "${!detailed_scenarios[@]}"; do
        printf '  %s) %s\n' "$((index + 1))" "${detailed_scenarios[$index]}"
    done
    prompt_test_selection "${#detailed_scenarios[@]}" || exit $?
elif ((test_selection_set)); then
    parse_test_selection "$test_selection" "${#detailed_scenarios[@]}" || exit $?
else
    for ((index = 1; index <= ${#detailed_scenarios[@]}; index++)); do
        selected_test_indices+=("$index")
    done
fi

suite_init "$mode" "$load_balancer" "$repeats" "$route_by" "$classic_load_balancer"

for test_index in "${selected_test_indices[@]}"; do
    case "${detailed_scenarios[$((test_index - 1))]}" in
        equal-10-workers-120)
            run_case "equal-10-workers-120" 10 "1,1,1,1,1,1,1,1,1,1" 42 \
                "$normal_tasks; Generator.generate_traffic_tps(300, 80); Process.sleep(2000); Generator.generate_traffic_tps(1800, 120) |> length() |> IO.inspect(label: \"measured requests\"); Process.sleep(15000)"
            ;;
        burst)
            run_case "burst" 10 "1,1,1,1,1,1,1,1,1,1" 42 \
                "$normal_tasks; Generator.generate_traffic_tps(300, 80); Process.sleep(2000); Generator.generate_traffic_tps(450, 90); Generator.generate_traffic_tps(250, 200); Generator.generate_traffic_tps(675, 90) |> length() |> IO.inspect(label: \"recovery requests\"); Process.sleep(15000)"
            ;;
        variable-task-120)
            run_case "variable-task-120" 10 "1,1,1,1,1,1,4,4,6,6" 42 \
                "$variable_tasks; Generator.generate_traffic_tps(780, 208); Process.sleep(2000); Generator.generate_traffic_tps(4680, 312) |> length() |> IO.inspect(label: \"measured requests\"); Process.sleep(15000)"
            ;;
    esac
done

finish_suite
