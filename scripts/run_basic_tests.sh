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

usage() {
    printf 'Használat: %s [-m|--mode dist|classic] [-r|--repeats COUNT] [-R ROUTE_BY] [-b CLASSIC_STRATEGY] [-t|--tests LISTA | -i|--interactive] LOAD_BALANCER\n' "$(basename "$0")"
    printf 'A tesztek sorszámai: 1=small-3-workers, 2=mixed-90, 3=mixed-100, 4=mixed-120.\n'
    printf 'A LISTA vesszővel elválasztott sorszámokból vagy tartományokból állhat (például 1,3-4).\n'
    printf 'Az -i/--interactive kilistázza a teszteket, majd bekéri a futtatandó sorszámokat.\n'
    printf 'Példa: %s --tests 1,3-4 LoadBalancer.DynamicPollPull\n' "$(basename "$0")"
}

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
            usage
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
    usage >&2
    exit 64
fi

if ((interactive && test_selection_set)); then
    printf 'Hiba: a --tests és a --interactive egyszerre nem használható.\n' >&2
    exit 64
fi

scenarios=(small-3-workers mixed-90 mixed-100 mixed-120)
if ((interactive)); then
    printf 'Elérhető alapszett-tesztek:\n'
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

suite_init "$mode" "$load_balancer" "$repeats" "$route_by" "$classic_load_balancer"

for test_index in "${selected_test_indices[@]}"; do
    scenario="${scenarios[$((test_index - 1))]}"
    post_measurement_wait=15000
    case "$scenario" in
        small-3-workers)
            workers=3
            capacities=1,1,1
            tps=27
            warmup_tps=24
            warmup_requests=90
            measured_requests=405
            ;;
        mixed-90)
            workers=10
            capacities=1,1,1,1,1,1,2,2,3,3
            tps=144
            warmup_tps=128
            warmup_requests=480
            measured_requests=2160
            ;;
        mixed-100)
            workers=10
            capacities=1,1,1,1,1,1,2,2,3,3
            tps=160
            warmup_tps=128
            warmup_requests=480
            measured_requests=2400
            ;;
        mixed-120)
            workers=10
            capacities=1,1,1,1,1,1,2,2,3,3
            tps=192
            warmup_tps=128
            warmup_requests=480
            measured_requests=2880
            post_measurement_wait=25000
            ;;
    esac

    expression="$normal_tasks; Generator.generate_traffic_tps($warmup_requests, $warmup_tps); Process.sleep(2000); Generator.generate_traffic_tps($measured_requests, $tps) |> length() |> IO.inspect(label: \"measured requests\"); Process.sleep($post_measurement_wait)"
    run_case "$scenario" "$workers" "$capacities" 42 "$expression"
done

finish_suite
