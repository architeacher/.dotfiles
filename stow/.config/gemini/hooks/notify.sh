#!/usr/bin/env bash

# Antigravity lifecycle hook handler for sound alerts and desktop celebration.
# Reads camelCase hook payload JSON on stdin and emits protojson `{}` on stdout.
# Standalone on purpose: runs from ~/.gemini/config/hooks/ and must keep stdout pure JSON.

set -Euo pipefail

sound_dir="${AGY_HOOK_SOUNDS_DIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/claude/hooks}"
voices=("Bells" "Boing" "Cellos" "Good" "Organ" "Trinoids" "Zarvox")
field_separator=$'\x1f'

is_quiet() {
    [[ "${AGY_QUIET:-${CLAUDE_QUIET:-}}" == "true" ]]
}

# Backgrounds a command with stdin/stdout/stderr detached so synchronous hooks return immediately.
run_detached() {
    command -v "${1}" > /dev/null 2>&1 || return 0

    "$@" < /dev/null > /dev/null 2>&1 &
}

play_sound() {
    local file="${sound_dir}/${1}"

    [[ -f "${file}" ]] || return 0

    run_detached afplay "${file}"
}

handle_pre_invocation() {
    local payload="${1}"

    printf '%s' "${payload}" | jq -e '.invocationNum == 0' > /dev/null 2>&1 || return 0

    play_sound "super-mario-bros-underground-sound effect.mp3"
}

handle_stop() {
    local payload="${1}" \
          fields \
          cwd="" \
          reason="" \
          project \
          voice

    fields="$(printf '%s' "${payload}" | jq -r --arg sep "${field_separator}" '
        [
            .cwd // "",
            .terminationReason // ""
        ] | join($sep)' 2>/dev/null)" || fields=""

    IFS="${field_separator}" read -r cwd reason <<< "${fields}"

    case "${reason}" in
        USER_CANCELED | ERROR) return 0 ;;
    esac

    project="$(basename "${cwd:-${PWD}}")"
    voice="${voices[RANDOM % ${#voices[@]}]}"

    play_sound "super-mario-stage-win-sound-effect.mp3"
    run_detached open "raycast://confetti"
    run_detached say -v "${voice}" "Mission accomplished on ${project} project"
}

dispatch_event() {
    local event="${1}" \
          payload="${2}"

    is_quiet && return 0

    case "${event}" in
        pre-invocation) handle_pre_invocation "${payload}" ;;
        stop) handle_stop "${payload}" ;;
    esac
}

main() {
    local event="${1:-}" \
          payload=""

    [[ -t 0 ]] || payload="$(cat)"
    dispatch_event "${event}" "${payload}"

    # Always return valid protojson so Antigravity never logs a deserialization error.
    printf '{}\n'
}

[[ "${BASH_SOURCE[0]}" != "${0}" ]] || main "$@"
