#!/usr/bin/env bash

# Antigravity PreToolUse security guard for shell commands and sensitive files.
# Reads camelCase hook payload JSON on stdin and emits protojson on stdout:
#   - {"decision":"deny","reason":"..."}      for hard-blocked commands or files
#   - {"decision":"force_ask","reason":"..."} for dangerous flags on allowed commands
#   - {}                                      to defer to normal permission rules
# Standalone on purpose: runs from ~/.gemini/config/hooks/ and must keep stdout pure JSON.

set -Euo pipefail

field_separator=$'\x1f'

emit_decision() {
    local decision="${1}" \
          reason="${2}"

    jq -cn --arg decision "${decision}" --arg reason "${reason}" \
        '{decision: $decision, reason: $reason}'
}

normalize_path() {
    local raw="${1}" \
          is_abs=0 \
          part \
          out="" \
          IFS='/'
    local -a parts=() \
             stack=()

    case "${raw}" in
        \~) raw="${HOME}" ;;
        \~/*) raw="${HOME}/${raw#\~/}" ;;
    esac

    [[ "${raw}" == /* ]] && is_abs=1

    read -r -a parts <<< "${raw}"
    for part in "${parts[@]}"; do
        case "${part}" in
            "" | ".")
                continue
                ;;
            "..")
                if (( ${#stack[@]} > 0 )) && [[ "${stack[${#stack[@]}-1]}" != ".." ]]; then
                    unset 'stack[${#stack[@]}-1]'
                    stack=("${stack[@]+"${stack[@]}"}")
                elif [[ "${is_abs}" -eq 0 ]]; then
                    stack+=("..")
                fi
                ;;
            *)
                stack+=("${part}")
                ;;
        esac
    done

    for part in "${stack[@]+"${stack[@]}"}"; do
        out+="${out:+/}${part}"
    done

    if [[ "${is_abs}" -eq 1 ]]; then
        printf '/%s' "${out}"
    else
        printf '%s' "${out:-.}"
    fi
}

path_is_under() {
    local target="${1}" \
          prefix="${2}"

    [[ "${target}" == "${prefix}" || "${target}" == "${prefix}/"* ]]
}

check_sensitive_read_path() {
    local path="${1}" \
          base

    base="${path##*/}"
    case "${base}" in
        .env | .env.local | .env.*.local)
            printf 'Blocked access to environment secret file (%s).' "${base}"
            return 0
            ;;
    esac

    local home_denied=(
        "${HOME}/.aws"
        "${HOME}/.config/aws"
        "${HOME}/.cargo/credentials"
        "${HOME}/.cargo/credentials.toml"
        "${HOME}/.config/gh"
        "${HOME}/.config/sops"
        "${HOME}/.docker/config.json"
        "${HOME}/.git-credentials"
        "${HOME}/.gnupg"
        "${HOME}/.kube"
        "${HOME}/.local/share/gnupg"
        "${HOME}/.netrc"
        "${HOME}/.npmrc"
        "${HOME}/.ssh"
    ) \
        prefix

    for prefix in "${home_denied[@]}"; do
        if path_is_under "${path}" "${prefix}"; then
            printf 'Blocked access to protected credential path (%s).' "${prefix}"
            return 0
        fi
    done

    return 1
}

check_protected_write_path() {
    local path="${1}"

    case "${path}" in
        .git/config | */.git/config)
            printf 'Blocked write to git configuration (%s).' "${path}"
            return 0
            ;;
        .git/hooks | .git/hooks/* | */.git/hooks | */.git/hooks/*)
            printf 'Blocked write to git hooks (%s).' "${path}"
            return 0
            ;;
    esac

    local protected_files=(
        "${HOME}/.dotfiles/harness/scripts/status_line.sh"
        "${HOME}/.config/claude/scripts/status_line.sh"
        "${HOME}/.config/gemini/scripts/status_line.sh"
        "${HOME}/.gemini/config/scripts/status_line.sh"
        "${HOME}/.dotfiles/stow/.config/claude/scripts/status_line.sh"
        "${HOME}/.dotfiles/stow/.config/gemini/scripts/status_line.sh"
        "${HOME}/.dotfiles/stow/.gemini/config/scripts/status_line.sh"
    ) \
        file

    for file in "${protected_files[@]}"; do
        if [[ "${path}" == "${file}" ]]; then
            printf 'Blocked write to protected file (%s).' "${file}"
            return 0
        fi
    done

    return 1
}

check_file_tool() {
    local tool="${1}" \
          raw_path="${2}" \
          path \
          reason=""

    [[ -n "${raw_path}" ]] || return 1
    path="$(normalize_path "${raw_path}")"

    if reason="$(check_sensitive_read_path "${path}")"; then
        emit_decision "deny" "${reason}"
        return 0
    fi

    case "${tool}" in
        write_file | edit_file | write_to_file | replace_file_content | multi_replace_file_content)
            if reason="$(check_protected_write_path "${path}")"; then
                emit_decision "deny" "${reason}"
                return 0
            fi
            ;;
    esac

    return 1
}

# Splits a shell command line into quote-aware command segments (one per line,
# tokens separated by ASCII unit separator) so chained/piped/substituted commands
# are each inspected independently without false positives inside quoted strings.
tokenize_segments() {
    local cmd="${1}"
    local length="${#cmd}" \
          index=0 \
          ch \
          next \
          quote="" \
          token="" \
          segment=""

    while (( index < length )); do
        ch="${cmd:index:1}"
        next="${cmd:index+1:1}"

        if [[ -z "${quote}" ]]; then
            case "${ch}" in
                "\\")
                    if (( index + 1 < length )); then
                        token+="${next}"
                        index=$((index + 2))
                        continue
                    fi
                    ;;
                "'" | '"')
                    quote="${ch}"
                    index=$((index + 1))
                    continue
                    ;;
                ";"| $'\n' | "|")
                    [[ -n "${token}" ]] && { segment+="${segment:+${field_separator}}${token}"; token=""; }
                    [[ -n "${segment}" ]] && { printf '%s\n' "${segment}"; segment=""; }
                    [[ "${ch}" == "|" && "${next}" == "|" ]] && index=$((index + 1))
                    index=$((index + 1))
                    continue
                    ;;
                "&")
                    [[ -n "${token}" ]] && { segment+="${segment:+${field_separator}}${token}"; token=""; }
                    [[ -n "${segment}" ]] && { printf '%s\n' "${segment}"; segment=""; }
                    [[ "${next}" == "&" ]] && index=$((index + 1))
                    index=$((index + 1))
                    continue
                    ;;
                "(" | ")" | '`')
                    [[ -n "${token}" ]] && { segment+="${segment:+${field_separator}}${token}"; token=""; }
                    [[ -n "${segment}" ]] && { printf '%s\n' "${segment}"; segment=""; }
                    index=$((index + 1))
                    continue
                    ;;
                "$" )
                    if [[ "${next}" == "(" ]]; then
                        [[ -n "${token}" ]] && { segment+="${segment:+${field_separator}}${token}"; token=""; }
                        [[ -n "${segment}" ]] && { printf '%s\n' "${segment}"; segment=""; }
                        index=$((index + 2))
                        continue
                    fi
                    token+="${ch}"
                    index=$((index + 1))
                    continue
                    ;;
                " " | $'\t')
                    [[ -n "${token}" ]] && { segment+="${segment:+${field_separator}}${token}"; token=""; }
                    index=$((index + 1))
                    continue
                    ;;
                *)
                    token+="${ch}"
                    index=$((index + 1))
                    continue
                    ;;
            esac
        elif [[ "${quote}" == "'" ]]; then
            if [[ "${ch}" == "'" ]]; then
                quote=""
            else
                token+="${ch}"
            fi
            index=$((index + 1))
            continue
        else
            if [[ "${ch}" == "\\" && ( "${next}" == '"' || "${next}" == "\\" || "${next}" == '$' || "${next}" == '`' ) ]]; then
                token+="${next}"
                index=$((index + 2))
                continue
            elif [[ "${ch}" == '"' ]]; then
                quote=""
            else
                token+="${ch}"
            fi
            index=$((index + 1))
            continue
        fi

        index=$((index + 1))
    done

    [[ -n "${token}" ]] && segment+="${segment:+${field_separator}}${token}"
    [[ -n "${segment}" ]] && printf '%s\n' "${segment}"
}

check_git_segment() {
    local -a tokens=("$@")
    local count="${#tokens[@]}" \
          index=1 \
          subcmd="" \
          tok \
          prev=""

    # Skip git global options before the subcommand (e.g., git -C /repo push --force).
    while (( index < count )); do
        tok="${tokens[index]}"
        case "${tok}" in
            -C | -c | --git-dir | --work-tree | --namespace | --config-env)
                index=$((index + 2))
                ;;
            -*)
                index=$((index + 1))
                ;;
            *)
                subcmd="${tok}"
                index=$((index + 1))
                break
                ;;
        esac
    done

    [[ -n "${subcmd}" ]] || return 1

    case "${subcmd}" in
        push)
            while (( index < count )); do
                tok="${tokens[index]}"
                case "${tok}" in
                    --force | -f)
                        printf 'deny|Blocked force push (use --force-with-lease instead).'
                        return 0
                        ;;
                    -[a-zA-Z]*f*)
                        # Short flag cluster containing -f (e.g., -uf), excluding long flags.
                        printf 'deny|Blocked force push flag (%s).' "${tok}"
                        return 0
                        ;;
                    +*)
                        if [[ "${#tok}" -gt 1 && "${prev}" != "-o" && "${prev}" != "--push-option" ]]; then
                            printf 'deny|Blocked force push refspec (%s).' "${tok}"
                            return 0
                        fi
                        ;;
                esac
                prev="${tok}"
                index=$((index + 1))
            done
            ;;
        branch)
            while (( index < count )); do
                tok="${tokens[index]}"
                case "${tok}" in
                    -D | -M | -f | --delete | --force)
                        printf 'force_ask|Confirm destructive git branch operation (%s).' "${tok}"
                        return 0
                        ;;
                esac
                index=$((index + 1))
            done
            ;;
        config)
            while (( index < count )); do
                tok="${tokens[index]}"
                case "${tok}" in
                    --add | --edit | -e | --global | --system | --replace-all | --unset | --unset-all)
                        printf 'force_ask|Confirm git config modification (%s).' "${tok}"
                        return 0
                        ;;
                esac
                index=$((index + 1))
            done
            ;;
        switch)
            while (( index < count )); do
                tok="${tokens[index]}"
                case "${tok}" in
                    -f | -C | --force | --discard-changes)
                        printf 'force_ask|Confirm destructive git switch flag (%s).' "${tok}"
                        return 0
                        ;;
                esac
                index=$((index + 1))
            done
            ;;
    esac

    return 1
}

check_segment() {
    local -a tokens=("$@")
    local count="${#tokens[@]}" \
          start=0 \
          cmd \
          subcmd="" \
          index \
          tok

    # Skip leading VAR=val assignments and transparent wrappers.
    while (( start < count )); do
        tok="${tokens[start]}"
        case "${tok}" in
            *=*)
                start=$((start + 1))
                ;;
            command | nohup | nice)
                start=$((start + 1))
                ;;
            env)
                start=$((start + 1))
                while (( start < count )) && [[ "${tokens[start]}" == -* || "${tokens[start]}" == *=* ]]; do
                    start=$((start + 1))
                done
                ;;
            *)
                break
                ;;
        esac
    done

    (( start < count )) || return 1

    # Slice from the resolved command onwards.
    tokens=("${tokens[@]:start}")
    count="${#tokens[@]}"
    cmd="${tokens[0]##*/}"
    (( count > 1 )) && subcmd="${tokens[1]}"

    case "${cmd}" in
        git)
            check_git_segment "${tokens[@]}"
            return $?
            ;;
        cargo)
            for (( index = 1; index < count; index++ )); do
                case "${tokens[index]}" in
                    --config | --config=*)
                        printf 'force_ask|Confirm cargo --config override.'
                        return 0
                        ;;
                esac
            done
            ;;
        fd)
            for (( index = 1; index < count; index++ )); do
                case "${tokens[index]}" in
                    -x | -X | --exec | --exec-batch | --exec=*)
                        printf 'force_ask|Confirm fd command execution flag (%s).' "${tokens[index]}"
                        return 0
                        ;;
                esac
            done
            ;;
        go)
            for (( index = 1; index < count; index++ )); do
                tok="${tokens[index]}"
                case "${tok}" in
                    -exec | -exec=* | -toolexec | -toolexec=*)
                        printf 'force_ask|Confirm go exec flag (%s).' "${tok}"
                        return 0
                        ;;
                    -vettool | -vettool=*)
                        if [[ "${subcmd}" == "vet" ]]; then
                            printf 'force_ask|Confirm go vet -vettool override.'
                            return 0
                        fi
                        ;;
                esac
            done
            ;;
        make)
            for (( index = 1; index < count; index++ )); do
                case "${tokens[index]}" in
                    -f | -f* | --file | --file=* | -E | -E* | --eval | --eval=*)
                        printf 'force_ask|Confirm make override flag (%s).' "${tokens[index]}"
                        return 0
                        ;;
                esac
            done
            ;;
        rg)
            for (( index = 1; index < count; index++ )); do
                case "${tokens[index]}" in
                    --pre | --pre=*)
                        printf 'force_ask|Confirm rg --pre preprocessor execution.'
                        return 0
                        ;;
                esac
            done
            ;;
        tree)
            for (( index = 1; index < count; index++ )); do
                case "${tokens[index]}" in
                    -o | -o*)
                        printf 'force_ask|Confirm tree file output flag (%s).' "${tokens[index]}"
                        return 0
                        ;;
                esac
            done
            ;;
    esac

    return 1
}

check_command_tool() {
    local cmd="${1}" \
          segment \
          verdict \
          decision \
          reason \
          ask_reason="" \
          IFS

    [[ -n "${cmd}" ]] || return 1

    while IFS= read -r segment; do
        [[ -n "${segment}" ]] || continue

        local -a tokens=()
        IFS="${field_separator}" read -r -a tokens <<< "${segment}"
        (( ${#tokens[@]} > 0 )) || continue

        if verdict="$(check_segment "${tokens[@]}")"; then
            decision="${verdict%%|*}"
            reason="${verdict#*|}"

            # Deny always wins immediately over force_ask across chained segments.
            if [[ "${decision}" == "deny" ]]; then
                emit_decision "deny" "${reason}"
                return 0
            fi

            [[ -z "${ask_reason}" ]] && ask_reason="${reason}"
        fi
    done < <(tokenize_segments "${cmd}")

    if [[ -n "${ask_reason}" ]]; then
        emit_decision "force_ask" "${ask_reason}"
        return 0
    fi

    return 1
}

dispatch_tool_call() {
    local payload="${1}" \
          fields \
          tool="" \
          cmd="" \
          path=""

    fields="$(printf '%s' "${payload}" | jq -r --arg sep "${field_separator}" '
        [
            .toolCall.name // "",
            .toolCall.args.CommandLine // "",
            .toolCall.args.Path // .toolCall.args.AbsolutePath // .toolCall.args.TargetFile // ""
        ] | join($sep)' 2>/dev/null)" || return 1

    IFS="${field_separator}" read -r tool cmd path <<< "${fields}"

    case "${tool}" in
        run_command)
            check_command_tool "${cmd}"
            return $?
            ;;
        read_file | view_file | write_file | edit_file | write_to_file | replace_file_content | multi_replace_file_content)
            check_file_tool "${tool}" "${path}"
            return $?
            ;;
    esac

    return 1
}

main() {
    local payload=""

    [[ -t 0 ]] || payload="$(cat)"

    if ! dispatch_tool_call "${payload}"; then
        # Defer to Antigravity's built-in permission engine with valid protojson.
        printf '{}\n'
    fi
}

[[ "${BASH_SOURCE[0]}" != "${0}" ]] || main "$@"
