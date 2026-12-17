#!/usr/bin/env bash

# Generates tool-specific agent Markdown files from a single shared body and
# per-harness YAML frontmatter under harness/agents/src/<agent>/.
#
# Layout:
#   harness/agents/src/<agent>/body.md
#   harness/agents/src/<agent>/<harness>.yaml
#   -> harness/agents/<harness>/<agent>.md

set -Eeuo pipefail

# shellcheck source=scripts/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

default_agents_dir() {
    local repo_root
    repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

    printf '%s\n' "${repo_root}/harness/agents"
}

render_agent() {
    local frontmatter="${1}" \
          body="${2}"

    printf -- '---\n'
    cat "${frontmatter}"
    printf -- '---\n\n'
    cat "${body}"
}

sync_target() {
    local mode="${1}" \
          yaml="${2}" \
          body="${3}" \
          out_file="${4}" \
          tmp="${5}"

    render_agent "${yaml}" "${body}" > "${tmp}"

    [[ -f "${out_file}" ]] && cmp -s "${tmp}" "${out_file}" && return 0

    [[ "${mode}" == "check" ]] && {
        log_error "Out of date: ${out_file} (run ${LOG_CODE}make agents${LOG_CODE})"
        return 1
    }

    mkdir -p "$(dirname "${out_file}")"
    cp "${tmp}" "${out_file}"
    log_info "Generated ${out_file}"
}

sync_agents() {
    local mode="${1}" \
          agents_dir="${2}" \
          src_dir="${2}/src" \
          yaml \
          agent_dir \
          agent_name \
          body \
          target_file \
          target \
          out_file \
          tmp \
          found=0 \
          stale=0

    [[ -d "${src_dir}" ]] || abort "Agent source directory not found: ${src_dir}"

    tmp="$(mktemp)"

    for yaml in "${src_dir}"/*/*.yaml; do
        [[ -f "${yaml}" ]] || continue

        agent_dir="$(dirname "${yaml}")"
        body="${agent_dir}/body.md"
        [[ -f "${body}" ]] || continue

        found=1
        agent_name="${agent_dir##*/}"
        target_file="${yaml##*/}"
        target="${target_file%.yaml}"
        out_file="${agents_dir}/${target}/${agent_name}.md"

        sync_target "${mode}" "${yaml}" "${body}" "${out_file}" "${tmp}" || stale=1
    done

    rm -f "${tmp}"

    [[ "${found}" -eq 1 ]] || abort "No agent sources found under ${src_dir}"
    [[ "${stale}" -eq 0 ]]
}

usage() {
    cat <<HELP
Usage: ${0} [build|check] [agents_dir]
  build  Generate harness/agents/<harness>/<agent>.md from src/ (default).
  check  Exit non-zero if any generated agent file is missing or out of date.
HELP
}

main() {
    local action="${1:-build}" \
          agents_dir="${2:-${AGENTS_DIR:-$(default_agents_dir)}}"

    case "${action}" in
        build | check) sync_agents "${action}" "${agents_dir}" ;;
        help | -h | --help) usage ;;
        *) abort "Unknown command: ${action} (expected build or check)" ;;
    esac
}

is_bash_sourced || main "$@"
