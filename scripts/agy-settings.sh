#!/usr/bin/env bash

# Merges harness/antigravity/settings.json.dist into ~/.gemini/antigravity-cli/settings.json
# while preserving machine-local keys (trustedWorkspaces, model, gcp, etc.).
# Writes atomically at mode 0600 and refuses symlink destinations.

set -Eeuo pipefail

# shellcheck source=scripts/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

default_src() {
    local repo_root
    repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

    printf '%s\n' "${repo_root}/harness/antigravity/settings.json.dist"
}

default_dest() {
    printf '%s\n' "${HOME}/.gemini/antigravity-cli/settings.json"
}

validate_json_object() {
    local file="${1}" \
          label="${2}"

    jq -e 'type == "object"' "${file}" > /dev/null 2>&1 \
        || abort "${label} is not a valid JSON object: ${file}"
}

merge_settings() {
    local mode="${1}" \
          src="${2}" \
          dest="${3}" \
          dest_dir \
          tmp

    is_command jq || abort "Required command not found: ${LOG_CODE}jq${LOG_CODE}"
    [[ -f "${src}" ]] || abort "Settings template not found: ${src}"
    validate_json_object "${src}" "Settings template"

    [[ ! -L "${dest}" ]] || abort "Refusing to write through symlink: ${dest}"

    if [[ -f "${dest}" ]]; then
        validate_json_object "${dest}" "Existing settings file"
    fi

    dest_dir="$(dirname "${dest}")"

    if [[ "${mode}" == "check" ]]; then
        [[ -f "${dest}" ]] || {
            log_error "Missing settings file: ${dest} (run ${LOG_CODE}make agy-settings${LOG_CODE})"
            return 1
        }

        if jq -e -s '(.[0] * .[1]) == .[0]' "${dest}" "${src}" > /dev/null 2>&1; then
            return 0
        fi
        log_error "Out of date: ${dest} (run ${LOG_CODE}make agy-settings${LOG_CODE})"
        return 1
    fi

    if [[ -f "${dest}" ]] && jq -e -s '(.[0] * .[1]) == .[0]' "${dest}" "${src}" > /dev/null 2>&1; then
        chmod 600 "${dest}"
        log_info "Already up to date: ${dest}"
        return 0
    fi

    mkdir -p "${dest_dir}"
    tmp="$(mktemp "${dest_dir}/.settings.json.XXXXXX")"
    chmod 600 "${tmp}"

    if [[ -f "${dest}" ]]; then
        if ! jq -s '.[0] * .[1]' "${dest}" "${src}" > "${tmp}"; then
            rm -f "${tmp}"
            abort "Failed to merge ${src} into ${dest}"
        fi
    else
        if ! jq '.' "${src}" > "${tmp}"; then
            rm -f "${tmp}"
            abort "Failed to format ${src}"
        fi
    fi

    mv "${tmp}" "${dest}"
    log_info "Updated ${dest}"
}

usage() {
    cat <<HELP
Usage: ${0} [apply|check] [src] [dest]
  apply  Merge template into target settings.json at mode 0600 (default).
  check  Exit non-zero if target is missing or differs from the merged result.
HELP
}

main() {
    local action="${1:-apply}" \
          src="${2:-${AGY_SETTINGS_SRC:-$(default_src)}}" \
          dest="${3:-${AGY_SETTINGS_DEST:-$(default_dest)}}"

    case "${action}" in
        apply | check) merge_settings "${action}" "${src}" "${dest}" ;;
        help | -h | --help) usage ;;
        *) abort "Unknown command: ${action} (expected apply or check)" ;;
    esac
}

is_bash_sourced || main "$@"
