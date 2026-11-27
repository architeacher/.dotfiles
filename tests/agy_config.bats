#!/usr/bin/env bats
# Run: bats tests/agy_config.bats
# Needs: bats-core >= 1.4, jq, python3 on PATH.

setup() {
    TEST_DIR="${BATS_TEST_TMPDIR}"
    REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
    HOOK_SCRIPT="${REPO_ROOT}/stow/.config/gemini/hooks/notify.sh"

    mkdir -p "${TEST_DIR}/bin" "${TEST_DIR}/sounds"
    touch "${TEST_DIR}/sounds/super-mario-bros-underground-sound effect.mp3"
    touch "${TEST_DIR}/sounds/super-mario-stage-win-sound-effect.mp3"

    export AGY_HOOK_SOUNDS_DIR="${TEST_DIR}/sounds"
    unset AGY_QUIET CLAUDE_QUIET
}

stub_command() {
    local name="${1}" \
          extra="${2:-}"

    cat > "${TEST_DIR}/bin/${name}" <<EOF
#!/usr/bin/env bash
printf '%s %s\n' "${name}" "\$*" >> "${TEST_DIR}/calls"
${extra}
EOF
    chmod +x "${TEST_DIR}/bin/${name}"
}

wait_for_calls() {
    local expected="${1}" \
          tries=0

    while (( tries < 40 )); do
        [[ -f "${TEST_DIR}/calls" ]] && [[ "$(wc -l < "${TEST_DIR}/calls")" -ge "${expected}" ]] && return 0
        sleep 0.05
        tries=$((tries + 1))
    done

    return 1
}

# --- notify.sh hook handler -------------------------------------------------

@test "notify.sh pre-invocation: plays underground sound only on invocationNum 0 and emits {}" {
    stub_command afplay

    PATH="${TEST_DIR}/bin:${PATH}" run bash -c "printf '%s' '{\"invocationNum\":0,\"cwd\":\"/tmp/demo\"}' | '${HOOK_SCRIPT}' pre-invocation"
    [ "${status}" -eq 0 ]
    [ "${output}" == "{}" ]

    wait_for_calls 1
    grep -q 'afplay .*super-mario-bros-underground-sound effect.mp3' "${TEST_DIR}/calls"

    rm -f "${TEST_DIR}/calls"

    local cases=(
        '{"invocationNum":1,"cwd":"/tmp/demo"}'
        '{"invocationNum":3,"cwd":"/tmp/demo"}'
        '{}'
    ) \
        payload

    for payload in "${cases[@]}"; do
        PATH="${TEST_DIR}/bin:${PATH}" run bash -c "printf '%s' '${payload}' | '${HOOK_SCRIPT}' pre-invocation"
        [ "${status}" -eq 0 ]
        [ "${output}" == "{}" ]
    done

    sleep 0.1
    [ ! -f "${TEST_DIR}/calls" ]
}

@test "notify.sh stop: celebrates with project name from cwd and emits {}" {
    stub_command afplay
    stub_command open
    stub_command say

    PATH="${TEST_DIR}/bin:${PATH}" run bash -c "printf '%s' '{\"cwd\":\"/Users/me/projects/awesome-app\",\"terminationReason\":\"NO_TOOL_CALL\"}' | '${HOOK_SCRIPT}' stop"
    [ "${status}" -eq 0 ]
    [ "${output}" == "{}" ]

    wait_for_calls 3
    grep -q 'afplay .*super-mario-stage-win-sound-effect.mp3' "${TEST_DIR}/calls"
    grep -q 'open raycast://confetti' "${TEST_DIR}/calls"
    grep -q 'say -v .* Mission accomplished on awesome-app project' "${TEST_DIR}/calls"
}

@test "notify.sh stop: skips celebration on USER_CANCELED and ERROR" {
    stub_command afplay
    stub_command open
    stub_command say

    local cases=("USER_CANCELED" "ERROR") \
          reason

    for reason in "${cases[@]}"; do
        PATH="${TEST_DIR}/bin:${PATH}" run bash -c "printf '%s' '{\"cwd\":\"/tmp/demo\",\"terminationReason\":\"${reason}\"}' | '${HOOK_SCRIPT}' stop"
        [ "${status}" -eq 0 ]
        [ "${output}" == "{}" ]
    done

    sleep 0.1
    [ ! -f "${TEST_DIR}/calls" ]
}

@test "notify.sh: honors AGY_QUIET and CLAUDE_QUIET while still emitting {}" {
    stub_command afplay
    stub_command open
    stub_command say

    local cases=("AGY_QUIET=true" "CLAUDE_QUIET=true") \
          flag

    for flag in "${cases[@]}"; do
        PATH="${TEST_DIR}/bin:${PATH}" run bash -c "export ${flag}; printf '%s' '{\"invocationNum\":0,\"cwd\":\"/tmp/demo\"}' | '${HOOK_SCRIPT}' pre-invocation"
        [ "${status}" -eq 0 ]
        [ "${output}" == "{}" ]

        PATH="${TEST_DIR}/bin:${PATH}" run bash -c "export ${flag}; printf '%s' '{\"cwd\":\"/tmp/demo\"}' | '${HOOK_SCRIPT}' stop"
        [ "${status}" -eq 0 ]
        [ "${output}" == "{}" ]
    done

    sleep 0.1
    [ ! -f "${TEST_DIR}/calls" ]
}

@test "notify.sh: detaches background children so stdout pipe closes immediately" {
    stub_command afplay "sleep 5"

    local start \
          end \
          result

    start="$(date +%s)"
    result="$(PATH="${TEST_DIR}/bin:${PATH}" "${HOOK_SCRIPT}" pre-invocation <<< '{"invocationNum":0}')"
    end="$(date +%s)"

    [ "${result}" == "{}" ]
    [ "$((end - start))" -lt 3 ]
}

# --- Stow-managed Antigravity config validation -----------------------------

@test "stow symlinks: claude, gemini and ~/.gemini indirection resolve into harness and XDG config" {
    local cases=(
        "stow/.config/claude/agents|../../../harness/agents/claude/|code-reviewer.md"
        "stow/.config/claude/skills|../../../harness/skills/|code-review/SKILL.md"
        "stow/.config/gemini/agents|../../../harness/agents/antigravity/|code-reviewer.md"
        "stow/.config/gemini/skills|../../../harness/skills/|code-review/SKILL.md"
        "stow/.gemini/config/agents|../../.config/gemini/agents|code-reviewer.md"
        "stow/.gemini/config/hooks|../../.config/gemini/hooks|notify.sh"
        "stow/.gemini/config/skills|../../.config/gemini/skills|code-review/SKILL.md"
    ) \
        entry \
        link_path \
        rest \
        expected_target \
        probe

    for entry in "${cases[@]}"; do
        link_path="${entry%%|*}"
        rest="${entry#*|}"
        expected_target="${rest%%|*}"
        probe="${rest#*|}"

        [ -L "${REPO_ROOT}/${link_path}" ]
        [ "$(readlink "${REPO_ROOT}/${link_path}")" == "${expected_target}" ]
        [ -f "${REPO_ROOT}/${link_path}/${probe}" ]
    done

    [ -d "${REPO_ROOT}/stow/.gemini/config" ]
    [ ! -L "${REPO_ROOT}/stow/.gemini/config" ]
    [ -L "${REPO_ROOT}/stow/.gemini/config/hooks.json" ]
    [ "$(readlink "${REPO_ROOT}/stow/.gemini/config/hooks.json")" == "../../.config/gemini/hooks.json" ]
    [ -f "${REPO_ROOT}/stow/.gemini/config/hooks.json" ]

    [ -L "${REPO_ROOT}/stow/.gemini/AGENTS.md" ]
    [ "$(readlink "${REPO_ROOT}/stow/.gemini/AGENTS.md")" == "../.config/gemini/AGENTS.md" ]
    [ -f "${REPO_ROOT}/stow/.gemini/AGENTS.md" ]
}

@test "make stow: succeeds when ~/.gemini/config already exists as a real directory" {
    local fake_home="${TEST_DIR}/home"

    mkdir -p "${fake_home}/.gemini/antigravity-cli" "${fake_home}/.gemini/config" "${fake_home}/.config"
    printf '{}\n' > "${fake_home}/.gemini/config/mcp_config.json"

    run env HOME="${fake_home}" make -C "${REPO_ROOT}" stow
    [ "${status}" -eq 0 ]
    [ -f "${fake_home}/.gemini/config/mcp_config.json" ]
    [ -f "${fake_home}/.gemini/AGENTS.md" ]
    [ -f "${fake_home}/.gemini/config/hooks.json" ]
    [ -x "${fake_home}/.gemini/config/hooks/notify.sh" ]
    [ -f "${fake_home}/.gemini/config/agents/code-reviewer.md" ]
    [ -f "${fake_home}/.gemini/config/skills/code-review/SKILL.md" ]
}

@test "stow/.config/gemini/hooks.json: uses flat arrays for PreInvocation and Stop" {
    local file="${REPO_ROOT}/stow/.config/gemini/hooks.json"

    run jq -e '
        (."sound-alerts".PreInvocation | type == "array" and .[0].type == "command" and (.[0] | has("matcher") | not))
        and (."sound-alerts".Stop | type == "array" and .[0].type == "command" and (.[0] | has("matcher") | not))
    ' "${file}"
    [ "${status}" -eq 0 ]
}

@test "harness/agents/src/code-reviewer/antigravity.yaml: uses Antigravity frontmatter and renders cleanly" {
    local agy_yaml="${REPO_ROOT}/harness/agents/src/code-reviewer/antigravity.yaml"

    grep -qx 'name: code-reviewer' "${agy_yaml}"
    grep -qx '  - read_file' "${agy_yaml}"
    grep -qx '  - run_command' "${agy_yaml}"
    grep -qx '  - manage_task' "${agy_yaml}"
    grep -qx '  - send_message' "${agy_yaml}"
    grep -qx 'subagent: true' "${agy_yaml}"
    grep -qx 'mainAgent: false' "${agy_yaml}"
    grep -qx 'model: pro' "${agy_yaml}"
    grep -qx 'commandExecutionPolicy: sandbox' "${agy_yaml}"

    ! grep -Eq '^(disallowedTools:|effort:|tools: Read)' "${agy_yaml}"

    run bash "${REPO_ROOT}/scripts/agents.sh" build
    [ "${status}" -eq 0 ]

    run bash "${REPO_ROOT}/scripts/agents.sh" check
    [ "${status}" -eq 0 ]
}

@test "harness shared content: has no hardcoded Claude config directory references" {
    run grep -rnE 'CLAUDE_CONFIG_DIR|\.config/claude' \
        "${REPO_ROOT}/harness/agents/src" \
        "${REPO_ROOT}/harness/recipes" \
        "${REPO_ROOT}/harness/skills"

    [ "${status}" -eq 1 ]
}

@test "scripts/agents.sh: builds per-harness files from shared body and detects drift" {
    local agents_dir="${TEST_DIR}/agents"

    mkdir -p "${agents_dir}/src/reviewer"
    printf 'name: reviewer\ntools: Read\n' > "${agents_dir}/src/reviewer/claude.yaml"
    printf 'name: reviewer\ntools:\n  - read_file\n' > "${agents_dir}/src/reviewer/antigravity.yaml"
    printf '# Reviewer\n\n---\n\nShared body.\n' > "${agents_dir}/src/reviewer/body.md"

    # Missing output fails check.
    run bash "${REPO_ROOT}/scripts/agents.sh" check "${agents_dir}"
    [ "${status}" -ne 0 ]

    # Build generates both files and check succeeds.
    run bash "${REPO_ROOT}/scripts/agents.sh" build "${agents_dir}"
    [ "${status}" -eq 0 ]
    [ -f "${agents_dir}/claude/reviewer.md" ]
    [ -f "${agents_dir}/antigravity/reviewer.md" ]
    [ "$(grep -c '^---$' "${agents_dir}/claude/reviewer.md")" -eq 3 ]
    grep -qx 'Shared body.' "${agents_dir}/antigravity/reviewer.md"

    run bash "${REPO_ROOT}/scripts/agents.sh" check "${agents_dir}"
    [ "${status}" -eq 0 ]

    # Second build is a no-op (prints no "Generated" line).
    run bash "${REPO_ROOT}/scripts/agents.sh" build "${agents_dir}"
    [ "${status}" -eq 0 ]
    [[ "${output}" != *"Generated"* ]]

    # Editing the shared body causes check to fail until rebuilt.
    printf '# Reviewer\n\nUpdated body.\n' > "${agents_dir}/src/reviewer/body.md"
    run bash "${REPO_ROOT}/scripts/agents.sh" check "${agents_dir}"
    [ "${status}" -ne 0 ]

    run bash "${REPO_ROOT}/scripts/agents.sh" build "${agents_dir}"
    [ "${status}" -eq 0 ]
    grep -qx 'Updated body.' "${agents_dir}/claude/reviewer.md"
    grep -qx 'Updated body.' "${agents_dir}/antigravity/reviewer.md"
}

@test "stow/.config/gemini/AGENTS.md: stays under 24 KB and replaces Claude-specific references" {
    local file="${REPO_ROOT}/stow/.config/gemini/AGENTS.md" \
          size

    size="$(wc -c < "${file}")"
    [ "${size}" -lt 24000 ]

    grep -q 'ask_question' "${file}"
    grep -q '.agents/plans/feature-{name}.md' "${file}"
    ! grep -q 'AskUserQuestion' "${file}"
    ! grep -q '\.claude/plans/' "${file}"
}

@test "harness/antigravity/settings.json.dist: valid JSON with working regex rules and safe force-with-lease" {
    local file="${REPO_ROOT}/harness/antigravity/settings.json.dist"

    run jq -e '
        .agentMode == "auto"
        and .enableTerminalSandbox == true
        and (.permissions.allow | length > 0)
        and (.permissions.deny | length > 0)
        and (.permissions.ask | length > 0)
    ' "${file}"
    [ "${status}" -eq 0 ]

    python3 - "${file}" <<'PY'
import json, re, sys

with open(sys.argv[1], "r", encoding="utf-8") as handle:
    cfg = json.load(handle)

def regex_rules(bucket):
    out = []
    for rule in cfg["permissions"][bucket]:
        if rule.startswith("command(regex:") and rule.endswith(")"):
            out.append(re.compile(rule[len("command(regex:"):-1]))
    return out

deny_re = regex_rules("deny")
ask_re = regex_rules("ask")

# Force pushes must be denied, while --force-with-lease must NOT be denied.
for cmd in [
    "git push --force",
    "git push origin main --force",
    "git push --force origin main",
    "git push -f",
    "git push origin main -f",
    "git push origin +main",
]:
    assert any(p.search(cmd) for p in deny_re), f"expected deny match for: {cmd}"

for cmd in [
    "git push --force-with-lease",
    "git push origin main --force-with-lease",
    "git push origin main",
]:
    assert not any(p.search(cmd) for p in deny_re), f"unexpected deny match for: {cmd}"

for cmd in [
    "cargo build --config foo=bar",
    "fd -x rm",
    "git branch -D old",
    "git branch --delete old",
    "git switch --discard-changes main",
    "make -f other.mk",
    "rg --pre cat foo",
    "tree -o out.txt",
]:
    assert any(p.search(cmd) for p in ask_re), f"expected ask match for: {cmd}"

for cmd in [
    "fd -tx .",
    "git branch --list",
    "git switch main",
    "make test",
    "rg pattern src/",
    "tree -L 2",
]:
    assert not any(p.search(cmd) for p in ask_re), f"unexpected ask match for: {cmd}"
PY
}
