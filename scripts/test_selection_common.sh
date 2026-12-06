#!/usr/bin/env bash

selected_test_indices=()

normalize_test_index() {
    local number="$1"
    local count="$2"

    while [[ ${#number} -gt 1 && "$number" == 0* ]]; do
        number="${number#0}"
    done
    if ((${#number} > ${#count})) || ((10#$number < 1 || 10#$number > count)); then
        printf 'Hiba: a tesztsorszámok 1 és %s között lehetnek.\n' "$count" >&2
        return 64
    fi
    REPLY="$number"
}

parse_test_selection() {
    local selection="$1"
    local count="$2"
    local item first last index
    local -A seen=()

    selected_test_indices=()
    selection="${selection//[[:space:]]/}"
    if [[ ! "$selection" =~ ^[0-9]+(-[0-9]+)?(,[0-9]+(-[0-9]+)?)*$ ]]; then
        printf 'Hiba: a tesztválasztás vesszővel elválasztott sorszámokból vagy tartományokból álljon (például 1,3-5).\n' >&2
        return 64
    fi

    IFS=',' read -r -a items <<< "$selection"
    for item in "${items[@]}"; do
        if [[ "$item" == *-* ]]; then
            first="${item%%-*}"
            last="${item#*-}"
        else
            first="$item"
            last="$item"
        fi

        normalize_test_index "$first" "$count" || return $?
        first="$REPLY"
        normalize_test_index "$last" "$count" || return $?
        last="$REPLY"

        if ((10#$first > 10#$last)); then
            printf 'Hiba: a tartomány kezdete nem lehet nagyobb a végénél: %s-%s.\n' "$first" "$last" >&2
            return 64
        fi

        for ((index = 10#$first; index <= 10#$last; index++)); do
            if [[ -z "${seen[$index]:-}" ]]; then
                selected_test_indices+=("$index")
                seen[$index]=1
            fi
        done
    done
}

prompt_test_selection() {
    local count="$1"
    local prompt_label="${2:-tesztek}"
    local selection

    if ! IFS= read -r -p "Futtatandó ${prompt_label} sorszáma (például 1,3-5): " selection; then
        printf 'Hiba: nem sikerült beolvasni a sorszámválasztást.\n' >&2
        return 64
    fi
    parse_test_selection "$selection" "$count"
}
