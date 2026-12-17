---
name: delegate
description: 'Hands a bounded, fully specified task to one or more executor models (pi with GLM by default; opencode, codex, claude, or agy) and validates the result in this session: diff, tests, acceptance criteria. Supports cross-harness dispatch (e.g. Claude -> agy or agy -> Claude), parallel --read-only fan-out, and ordered fallback chains via --target. Use when the user says "delegate", "hand this to GLM", "get a second opinion from agy/codex/claude", or when a task is mechanical enough that this session should only specify and verify.'
license: MIT
metadata:
  tags: "Orchestration, Delegation, Productivity"
  category: "productivity"
---

# delegate

## Roles

- **Orchestrator**: this session (Claude Code, Antigravity `agy`, or your terminal). Thinks, writes the
  spec, validates the result, decides. Never trusts the executor's summary.
- **Executor**: a headless coding agent on another model or harness. Edits files and runs commands
  without approval prompts, then reports. Picked by `--executor` / `--target`, or automatically: `pi`
  when installed with credentials, else `opencode`, else any installed executor via `tuios`.

| Executor | Default model | Model ids | Read-only |
|---|---|---|---|
| `pi` (default) | `zai/glm-5.3` | `provider/model`, e.g. `amazon-bedrock/global.zai.glm-5.3` | `--tools read,grep,find,ls` |
| `opencode` (fallback) | `zai-coding-plan/glm-5.3` | `provider/model` | `--agent plan` |
| `codex` | codex's own | codex model name | `-s read-only` |
| `claude` | `sonnet` | `haiku`, `sonnet`, `opus`, full ids | `--tools Read,Grep,Glob` |
| `agy` | agy's own | Antigravity model id | `--mode plan` |

For sandbox constraints (Claude Code & Antigravity), `--via tuios` details, environment variables, and
safety/watchdog mechanics, read [references/executors.md](references/executors.md). For multi-task
queues and multi-target workflows, read [references/queues.md](references/queues.md).

## When to use

Delegate when the task is bounded and can be specified completely: implement a written spec, mechanical
edits across files, write tests for existing behavior, fix a bug with a reproduction, port a pattern,
or collect independent `--read-only` reviews / second opinions.

Do not delegate: open design questions, anything touching secrets or credentials, git operations, tasks
whose acceptance criteria you cannot write down, or tasks small enough that the spec costs more than
the edit.

Match the executor to the risk. Where correctness rides on security, concurrency, a migration, or
domain knowledge the spec cannot carry, do the work here or pick a stronger executor (`codex`,
`claude` with `opus`, or `agy`). The cheap default is for work that tests and linters can judge.

## The loop

### 1. Spec

Write the task as a spec, not a chat message:

```markdown
# Task: <title>
## Goal
<observable outcome>
## Context
<why; project conventions worth repeating; related files to read first>
## Files
<paths the executor may change; everything else is off limits>
## Constraints
<no new dependencies, Bash 3.2, keep public API, ...>
## Acceptance
<commands that must pass, behavior to verify>
```

For `--read-only` analysis or a multi-model second opinion, replace `## Files` and `## Acceptance` with
`## Deliverable` asking for observed facts with `path:line`, inferences, and open questions separately.
The decision stays here; executor replies are inputs, not verdicts.

### 2. Dispatch

```bash
# Single executor (auto or explicit)
bash "${HARNESS_DIR:-$HOME/.dotfiles/harness}/skills/delegation/scripts/delegate.sh" - < spec.md
bash "${HARNESS_DIR:-$HOME/.dotfiles/harness}/skills/delegation/scripts/delegate.sh" --executor agy --effort high - < spec.md

# Multiple targets: parallel for --read-only, ordered fallback for edits
bash "${HARNESS_DIR:-$HOME/.dotfiles/harness}/skills/delegation/scripts/delegate.sh" \
  --read-only --target agy --target claude:sonnet --target codex - < spec.md
bash "${HARNESS_DIR:-$HOME/.dotfiles/harness}/skills/delegation/scripts/delegate.sh" \
  --mode fallback --target pi:zai/glm-5.3 --target agy --target claude:sonnet - < spec.md
```

Run long dispatches asynchronously (Claude Code: `run_in_background`; Antigravity: `run_command` with
short `WaitMsBeforeAsync`) so the tool timeout does not kill the script before it prints its report.
Dispatch from a clean tree so `## Changes` reflects only executor edits. Never run parallel writers in
the same working tree: `--mode parallel` requires `--read-only`; for parallel edits across models, use
separate git worktrees or `tuios fan`.

| Option | Use |
|---|---|
| `-x, --executor <pi\|opencode\|codex\|claude\|agy>` | pick one executor; default `auto` (`pi` -> `opencode` -> `tuios`) |
| `-m, --model <id>` | model id; or `DELEGATE_<EXECUTOR>_MODEL` |
| `--target <executor[:model]>` | repeatable target spec (splits on first `:`); replaces `--executor`/`--model` |
| `--mode <auto\|parallel\|fallback>` | multi-target mode: `auto` -> `parallel` with `--read-only`, `fallback` for edits |
| `-v, --via <direct\|tuios>` | `direct` headless subprocess, or `tuios` interactive pane outside sandbox |
| `-r, --read-only` | analysis/review only: read tools + git-tree fingerprint before/after |
| `-e, --effort <level>` (`-t, --thinking`) | reasoning effort for `pi` (default `medium`), `agy`, and `claude` |
| `-s, --session <id>` | feedback round in the same single-target session |
| `-T, --timeout <dur>` | direct watchdog limit, default `30m` (or `DELEGATE_TIMEOUT`) |

### 3. Validate

Treat `## Result` and `## Changes` as claims. Header lines (`Status`, `Actual model`, `Usage`,
`Read-only check`, `Run files`) are measurements by `delegate.sh`:

- `Status`: `ok`; `failed (exit N)`; `failed (stopReason ...)` / `failed (status ...)` / `failed (error)`
  when `pi`, `agy`, or `claude` reports an error in JSON despite exit 0; `failed (timeout after ...)`
  (exit 4); `blocked` for a `tuios` prompt (exit 3).
- `Run files` (failed runs only): directory holding raw `stdout`/`stderr`. Inspect if `## Error` is not
  enough, then delete when done.
- `Read-only check`: `unchanged`, `CHANGED`, or `unknown`. `CHANGED` fails the round even if exit was 0.

Validation checklist:
1. `git diff`: read every hunk. Any edit outside `## Files` fails the round.
2. Test edits first: unasked edits to existing tests, skipped tests, or loosened assertions fail.
3. Run the acceptance commands yourself (tests, linters, build). Executor `Verification` is not proof.
4. Sweep for what gates miss: hardcoded fixtures on real paths, catch-all error swallowing, wrong
   version APIs, dead helpers, alien idioms, tests asserting internals.
5. Review `Decisions`, `Not done`, and `Open questions`. Unasked choices become yours once accepted.
6. For risky changes, run the `code-review` skill on the diff.

The uncommitted tree is the only copy of the executor's work: never `git checkout`, `reset`, or `clean`
before inspecting `git status`, `git diff`, `git diff --cached`, and untracked files. If the script was
killed before printing a report, wait for `git status` to settle, read the tree, and resume via the
session id on the first stderr log line (`==> delegating to ... (session <id>)`).

### 4. Decide

- **Accept**: commit per repository rules.
- **Feedback round**: run the exact command from the report's `Session` line (it preserves `--model`,
  `--read-only`, and `--effort`). Send concrete `path:line` findings and failing outputs. One round at
  a time. If `Session` is `unknown`, dispatch fresh.
- **Wrong premise**: stop, inspect the tree, keep or revert partial edits, and dispatch a corrected spec.
- **Take over**: after three rounds without a pass, or when resolution requires redesign, finish here
  and explain why.

### 5. Report to the user

State what was delegated, which executor(s)/model(s) ran (including any fallback attempts), what you
verified yourself and how, rounds used, open questions, and session id(s). Surface unasked executor
decisions and accepted nitpicks instead of absorbing them silently.
