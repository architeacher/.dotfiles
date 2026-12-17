#!/usr/bin/env bats
# Run: bats tests/common.bats

setup() {
    # The path is built at run time.
    # shellcheck disable=SC1091
    source "${BATS_TEST_DIRNAME}/../scripts/common.sh"

    SAID="${BATS_TEST_TMPDIR}/said"
    NOTIFIED="${BATS_TEST_TMPDIR}/notified"
}

# Stands in for the say command: keeps what it is given to read.
say() {
    cat > "${SAID}"
}

# Stands in for osascript: keeps its arguments, one per line.
osascript() {
    printf '%s\n' "$@" > "${NOTIFIED}"
}

# --- notify -----------------------------------------------------------------

@test "notify: hands the texts to the script as arguments, never as its source" {
    local message='-3 "quoted" & $(id)' \
          script \
          texts

    notify "${message}" "install.sh" "at_exit callback"

    # After the end of the options: the texts as they are. Before it: the script.
    texts="$(sed '1,/^--$/d' "${NOTIFIED}")"
    script="$(sed '/^--$/,$d' "${NOTIFIED}")"

    [ "${texts}" == "${message}${LOG_NEWLINE}install.sh${LOG_NEWLINE}at_exit callback" ]
    [[ "${script}" == *"item 1 of argv"*"item 2 of argv"*"item 3 of argv"* ]]
    [[ "${script}" != *"quoted"* ]]
    [[ "${script}" != *"install.sh"* ]]
}

@test "notify: title and subtitle can be left out" {
    notify "Done"

    # Three texts follow the end of the options, the last two are empty.
    [ "$(sed '1,/^--$/d' "${NOTIFIED}" | wc -l | tr -d ' ')" -eq 3 ]
    [ "$(sed '1,/^--$/d' "${NOTIFIED}")" == "Done" ]
}

# --- speak ------------------------------------------------------------------

@test "speak: says the words of a log message: escapes are read, emoji are left out" {
    speak "\n✨ Congratulations, you can now chillax!\n😎 May the odds be in your favour."

    [ "$(< "${SAID}")" == "$(printf '\n Congratulations, you can now chillax!\n May the odds be in your favour.')" ]
}

@test "speak: silent where there is no say command" {
    is_command() { return 1; }

    run speak "hello"
    [ "${status}" -eq 0 ]
    [ -z "${output}" ]
    [ ! -e "${SAID}" ]
}

@test "speak: a say that fails does not fail the caller" {
    say() { return 1; }

    run speak "hello"
    [ "${status}" -eq 0 ]
}

# --- play_sound -------------------------------------------------------------

@test "play_sound: plays an existing sound file with afplay" {
    local played="${BATS_TEST_TMPDIR}/played" \
          sound="${BATS_TEST_TMPDIR}/beep.mp3"

    touch "${sound}"
    is_command() { [[ "${1}" == "afplay" ]]; }
    afplay() { printf '%s\n' "${1}" > "${played}"; }

    play_sound "${sound}"
    [ "$(< "${played}")" == "${sound}" ]
}

@test "play_sound: silent when the sound file is missing or afplay is unavailable" {
    local played="${BATS_TEST_TMPDIR}/played" \
          sound="${BATS_TEST_TMPDIR}/beep.mp3"

    afplay() { printf '%s\n' "${1}" > "${played}"; }

    is_command() { return 0; }
    run play_sound "${BATS_TEST_TMPDIR}/missing.mp3"
    [ "${status}" -eq 0 ]
    [ ! -e "${played}" ]

    touch "${sound}"
    is_command() { return 1; }
    run play_sound "${sound}"
    [ "${status}" -eq 0 ]
    [ ! -e "${played}" ]
}

@test "play_sound: a failing afplay does not fail the caller" {
    local sound="${BATS_TEST_TMPDIR}/beep.mp3"

    touch "${sound}"
    is_command() { return 0; }
    afplay() { return 1; }

    run play_sound "${sound}"
    [ "${status}" -eq 0 ]
}

@test "play_sound: forwards SIGTERM to afplay and preserves any prior TERM trap" {
    local bin_dir="${BATS_TEST_TMPDIR}/bin" \
          pid_file="${BATS_TEST_TMPDIR}/afplay.pid" \
          sound="${BATS_TEST_TMPDIR}/long.mp3" \
          runner_pid \
          afplay_pid \
          tries=0

    mkdir -p "${bin_dir}"
    touch "${sound}"
    cat > "${bin_dir}/afplay" <<EOF
#!/bin/sh
printf '%s\n' "\$\$" > "${pid_file}"
exec sleep 30
EOF
    chmod +x "${bin_dir}/afplay"
    PATH="${bin_dir}:${PATH}"

    play_sound "${sound}" &
    runner_pid="$!"

    while (( tries < 40 )); do
        [[ -s "${pid_file}" ]] && break
        sleep 0.05
        tries=$(( tries + 1 ))
    done
    [ -s "${pid_file}" ]
    afplay_pid="$(< "${pid_file}")"
    kill -0 "${afplay_pid}"

    kill "${runner_pid}"
    wait "${runner_pid}" 2> /dev/null || true

    tries=0
    while (( tries < 40 )); do
        kill -0 "${afplay_pid}" 2> /dev/null || break
        sleep 0.05
        tries=$(( tries + 1 ))
    done
    ! kill -0 "${afplay_pid}" 2> /dev/null

    # Synchronous play_sound must restore any pre-existing TERM trap.
    afplay() { return 0; }
    trap 'echo kept' TERM
    play_sound "${sound}"
    [[ "$(trap -p TERM)" == *"echo kept"* ]]
    trap - TERM
}
