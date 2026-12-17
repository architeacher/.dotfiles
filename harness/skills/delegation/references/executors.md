# Executors, Sandboxes, `tuios` Transport, and Safety

Reference for [SKILL.md](../SKILL.md) and [delegate.sh](../scripts/delegate.sh).

## Executor Matrix

| Executor | Default model | Env override | Direct headless command | Effort / thinking | Quiet hook env | Contract delivery |
|---|---|---|---|---|---|---|
| `pi` | `zai/glm-5.3` | `DELEGATE_PI_MODEL` | `pi -p --mode json --no-approve --no-mcp --no-extensions --no-skills --no-prompt-templates` | `--thinking <lvl>` (default `medium`) | n/a | `--append-system-prompt <file>`, task on stdin |
| `opencode` | `zai-coding-plan/glm-5.3` | `DELEGATE_OPENCODE_MODEL` | `opencode run --standalone --auto --session <id>` | n/a | n/a | prefixed on argv |
| `codex` | codex's own | `DELEGATE_CODEX_MODEL` | `codex exec -s <sandbox> --json --output-last-message <file> -` | n/a | n/a | prefixed on stdin |
| `claude` | `sonnet` | `DELEGATE_CLAUDE_MODEL` | `claude -p --permission-mode acceptEdits --output-format json` | `--effort <lvl>` (when set) | `CLAUDE_QUIET=true` | `--append-system-prompt <text>`, task on stdin |
| `agy` | agy's own | `DELEGATE_AGY_MODEL` | `agy --output-format json --disable-slash-commands --mode <mode> -p <prompt>` | `--effort <lvl>` (when set) | `AGY_QUIET=true` | prefixed on `-p` argv |

### Effort mapping (`-e, --effort` / `-t, --thinking`)

- `pi`: uses the given value verbatim, or `medium` when unset.
- `agy`: only passed when explicitly set (`--effort`/`--thinking` or `DELEGATE_EFFORT`/`DELEGATE_THINKING`); maps `off` -> `none` and `minimal` -> `low`.
- `claude`: only passed when explicitly set; skips `off`/`none`, maps `minimal` -> `low` and `xhigh` -> `max`.

### `agy` mode and session behavior

- Edits default to `--mode auto` (`DELEGATE_AGY_MODE=auto`); set `DELEGATE_AGY_MODE=accept-edits` if you want `agy` to restrict shell commands to its allowlist.
- `--read-only` always switches `agy` to `--mode plan`.
- Like `codex`, `agy` assigns its own `conversation_id`, captured from `--output-format json` and reused via `--resume <id>` on feedback rounds.
- Non-`SUCCESS` JSON `status` values fail the round even if `agy` exited 0.

## Sandbox Constraints (Claude Code and Antigravity)

The script runs wherever the orchestrator's shell runs it:

- **Inside Claude Code's sandbox**: only `pi` can run directly, using `DELEGATE_STATE_DIR` (never `~/.pi`) and `ZAI_API_KEY`, provided `api.z.ai` is allowed (per call via `allowed_domains: ["api.z.ai"]` or in `sandbox.network.allowedDomains`). When blocked, `pi` retries and exits 0 with `stopReason: "error"`, which `delegate.sh` catches and fails.
  - `opencode` binds a localhost server port (needs `sandbox.network.allowLocalBinding: true`).
  - `codex` applies its own Seatbelt profile and writes `~/.codex`.
  - `claude` reads AWS/auth files denied by the sandbox.
  - `agy` needs Google OAuth/network endpoints and `~/.gemini/antigravity-cli`, which Claude's sandbox blocks.
- **Inside Antigravity's terminal sandbox**: outbound network and paths outside the workspace are blocked by default, so direct executors need either `BypassSandbox: true` (with user approval) or `--via tuios` (which talks to a local `tuios` daemon if reachable, or runs from your own terminal).

For cross-harness runs (Claude -> `agy`, `agy` -> `claude`/`codex`), prefer `--via tuios` or an unsandboxed shell rather than adding `delegate.sh` to `sandbox.excludedCommands` (which strips the outer boundary from every executor, including `pi`).

## `tuios` Transport (`--via tuios`)

`--via tuios` launches the executor interactively in a `tuios` pane in your terminal session, outside the
orchestrator's sandbox, so every executor works and you can watch or answer prompts.

- Inside a `tuios` pane, the agent opens in your current session (`TUIOS_SESSION`); outside, in
  `delegate` (`DELEGATE_TUIOS_SESSION`), created on demand (`tuios attach delegate`).
- `tuios start-agent` opens `dlg-<id>` with `--grants none` (so the executor cannot drive `tuios`),
  forwards `--env CLAUDE_QUIET=true` for `claude` and `--env AGY_QUIET=true` for `agy`, and passes
  model/effort/read-only flags safely as argv elements.
- `tuios ask-agent` sends the prompt and waits up to `DELEGATE_TUIOS_TIMEOUT_MS` (default `1800000` /
  30m), returning up to `DELEGATE_TUIOS_LINES` lines (default `400`). For very long specs, write the spec
  to a file and tell the agent to read it.
- Approval or question prompts put the pane in `needs_input`: `delegate.sh` exits `3` and prints the
  blocking prompt under `## Prompt` (`tuios peek-prompt`). Only the human answers another agent's
  prompt; afterwards resume with `--via tuios --session dlg-<id>`.
- Close the pane when done: `tuios close-window dlg-<id> -s <session>`.

## Safety, Watchdog, and Read-Only Verification

- **No per-command approval**: `pi` (`--no-approve`), `opencode` (`--auto`), `codex` (`-s workspace-write`), `claude` (`--permission-mode acceptEdits`), and `agy` (`--mode auto`) run non-interactively. Never include secrets in a spec (`opencode` and `agy` also pass the prompt on argv).
- **Private state dir**: `DELEGATE_STATE_DIR` (default `${TMPDIR}/delegate`) is created `0700` and refused if it is a symlink or owned by another user. Failed runs keep `${DELEGATE_STATE_DIR}/run.*` and name it under `Run files`.
- **Watchdog**: Direct runs execute in their own process group (`set -m`). At `DELEGATE_TIMEOUT` (default `30m`), the watchdog sends `SIGTERM` to the group and `SIGKILL` after `DELEGATE_KILL_GRACE` seconds (default `10`), exiting `4`. `SIGHUP`/`SIGINT`/`SIGTERM` to `delegate.sh` stop the group (or all multi-target children) and exit `129`/`130`/`143`. Even after `kill -9` of `delegate.sh`, the watchdog enforces the limit. One gap: `pi` runs each tool command in its own process group and cleans it up on `SIGTERM`, so a tool can outlive the run only if `pi` ignores `SIGTERM` and requires `SIGKILL`.
- **Read-only check**: `--read-only` fingerprints `git status --porcelain`, unstaged/staged diffs (`--no-ext-diff --no-textconv`), and untracked file hashes before and after. It cannot see ignored files, further changes inside an already-dirty submodule, untracked nested repos, or writes outside the repository.
