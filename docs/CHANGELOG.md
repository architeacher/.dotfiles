# Changelog

All notable changes to this repository. Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- **Antigravity CLI & App integration** (`stow/.config/gemini/`, `stow/.gemini/`, `harness/agents/src/`,
  `harness/scripts/status_line.sh`, `harness/antigravity/settings.json.dist`, `scripts/agents.sh`,
  `scripts/agy-settings.sh`): Stow-managed global configuration with `AGENTS.md`, shared `skills`,
  per-harness generated `agents` (`make agents`), lifecycle hooks (`PreInvocation`/`Stop` alerts in
  `hooks/notify.sh` pointing at `assets/sound/`, `PreToolUse` command/file guard in `hooks/guard.sh`),
  `make agy-settings` for atomic mode-`0600` merging of `settings.json.dist` while preserving
  machine-local keys, and a shared dual-compatible status line at `harness/scripts/status_line.sh`
  exposed via `scripts` directory symlinks under `stow/.config/claude/scripts`,
  `stow/.config/gemini/scripts`, and `stow/.gemini/config/scripts` (removing the leftover empty
  `stow/.config/claude/recipes` file). Covered by `tests/agy_config.bats` and `tests/status_line.bats`.

- **REST API design skill** (`harness/skills/rest-api-openapi/`): spec-first design of REST endpoints with a
  modular OpenAPI 3.0.3 layout under `docs/contracts/openapi`. The skill is generic: a project supplies its own
  values (API name, version, base path, problem-type base URL, realm, ADR pointers, additions to the baseline
  tables) in `docs/contracts/openapi/profile.yaml`, created from `assets/profile.yaml`, and an API that does not
  follow the layout keeps its own conventions. `references/` holds the directory layout and rule map, the
  endpoint template, the status-code matrix, header sets, the RFC 9457 error catalogue, media-type decisions,
  pagination and the toolchain snippets. `assets/rest-api-ruleset.yaml` is the redocly ruleset a project
  installs verbatim; `assets/redocly.yaml` is the project config that extends it with two apis, so one
  `redocly bundle` call writes the public bundle (everything marked `x-internal` removed) and the full internal
  one. The ruleset rejects `Authorization`, `Accept` and `Content-Type` header parameters (OpenAPI 3.0.3
  ignores them), a version segment in a path, an operation without its own `security`, an undeclared tag and a
  `POST`, `PUT` or `PATCH` that misses a status of the matrix; a duplicate example key fails the bundle.
  Contract rules worth knowing: `503` with `Retry-After` on every operation and `500` for defects only; `504`
  without `Retry-After` on every resource operation, for an upstream call that ran past its deadline; `403`
  opt-in for an operation restricted by scope, role or ownership; only a successful outcome is stored under an
  idempotency key; cursor mode omits the totals; the URL selects the version, `API-Version` only asserts it, and
  a breaking change starts a new `v<N+1>` tree. `tests/rest_api_openapi.bats` (15 tests) builds a contract from
  the endpoint template's own YAML blocks over the scaffold in `tests/fixtures/rest-api-openapi/`: ten
  structural tests need only `rg`, among them one that holds the template to the status matrix; five run the
  ruleset with `@redocly/cli` (checked with 2.78.0: lint clean, both bundles written, eight seeded violations
  fail) and are skipped when no `redocly` binary is on `PATH` or in `REDOCLY_BIN`.

- **Delegation harness** (`harness/skills/delegation/`): the `delegate` skill keeps the orchestrator session
  (Claude Code, Antigravity `agy`, or a terminal) in charge of spec, validation and decision while one or more
  headless executors run the task. `scripts/delegate.sh` drives `pi` (default, `zai/glm-5.3`), `opencode`
  (automatic fallback, `zai-coding-plan/glm-5.3`), `codex`, `claude` (`haiku`, `sonnet`, `opus`), or `agy`
  (`--mode auto`, `--mode plan` for `--read-only`, `AGY_QUIET=true`, `--resume`) with one interface:
  `--executor`, `--model`, repeatable `--target <executor[:model]>` (split on the first `:`) paired with
  `--mode <auto|parallel|fallback>` (`auto` runs parallel fan-out for `--read-only` and ordered fallback for
  edits; `--mode parallel` without `--read-only` exits 2), `--read-only`, `--effort` / `--thinking` mapped
  across `pi`, `agy` and `claude`, `--session <id>` for feedback rounds (the printed command preserves
  `--model`, `--read-only` and explicit `--effort`), and `--timeout <dur>`. `pi` (`--mode json`, hermetic
  state dir under `${TMPDIR}/delegate`), `claude` (`--output-format json`) and `agy` (`--output-format json`)
  each parse their output in a single `jq` pass to extract session/conversation id, actual model, token usage
  and structured errors even when the CLI exits 0 (`stopReason error`, `no assistant message`, `is_error`, or
  non-`SUCCESS` status). The executor contract goes in through the system prompt or ahead of the task; the
  report (`Executor`, `Model`, `Actual model`, `Usage`, `Session`, `Read-only check`, `Status`, `Result`,
  `Changes`) is what the orchestrator validates with its own diff, tests and linters. `SKILL.md` stays concise
  and harness-agnostic, with detailed executor/sandbox/`tuios` and queue/multi-target notes in
  `references/{executors,queues}.md`. A watchdog (`DELEGATE_TIMEOUT`, default `30m`) stops a direct executor's
  process group, SIGTERM then SIGKILL after `DELEGATE_KILL_GRACE` seconds (default 10), and exits 4; a signal
  to the script stops the group (or all multi-target children) the same way (exit 129, 130 or 143), and the
  watchdog still fires after a `kill -9` of the script. A failed run keeps its run directory with the
  executor's full stdout and stderr, and the report names it. The task reaches `pi`, `codex` and `claude` on
  stdin. The state directory is made private (mode 700) and refused when it is a symbolic link or another
  user's; a codex feedback round keeps its sandbox through `-c sandbox_mode`. `--read-only` fingerprints the
  tree before and after the run (`git status`, both diffs without the user's diff drivers, the untracked
  files' content) and reports `unchanged`, `CHANGED` or `unknown`. `--via tuios` runs any executor
  interactively in a tuios pane (`tuios start-agent` with `--grants none`, safe array args, and `--env` quiet
  flags for `claude` and `agy`; `tuios ask-agent` for the reply), exits 3 with the blocking prompt in the
  report when the agent needs input, and is the auto chain's last fallback when neither pi nor opencode is
  installed. `tests/delegate.bats` (57 tests) with stubbed `pi`, `opencode`, `codex`, `claude`, `agy` and
  `tuios` in `tests/mocks/`. Inside the Claude Code sandbox pi needs `api.z.ai` allowed, per Bash call through
  `allowed_domains` or in `sandbox.network.allowedDomains`; `stow/.config/claude/settings.json` does not add
  it.

- **Code review harness** (`harness/`): the `code-review` skill orchestrates five parallel, read-only `code-reviewer`
  agents (one SHA, Focus per review step), verifies each blocking finding with a second
  agent, and reports the Spec and Standards axes separately. Every check, including a Fowler smell
  baseline, lives in `harness/recipes/code-review.standards.md`, which the agent loads from
  `${CLAUDE_CONFIG_DIR}/recipes/`; a missing file turns the review into COMMENT. Repository standards
  (`CODING_STANDARDS.md`, `CONTRIBUTING.md`) override it.
  `stow/.config/claude/{agents,recipes,skills}` are relative symlinks into `harness/`.

- **Key backups** (`make backup`, `make test-restore`, `make restore`, `make docker-extract`, `make verify`):
  passphrase-protected backups of the gpg key, the plain age identity, the YubiKey identity stub
  and the sops ssh key, plus `pack`/`unpack` into a single encrypted archive.

- `age-yubikey-test-restore`: decrypts the YubiKey stub, checks it against the saved recipient
  and round-trips a probe through the device.

- `BACKUP_ROOT` and `BACKUP_DATE` settings, and a `latest` command. Read commands use the newest
  `BACKUP_ROOT/YYYYMMDD` (folder or archive) unless `BACKUP_DIR` is set, and say which one.

- sops recipient check: `ssh-restore` refuses a key that is not a recipient in `.sops.yaml`
  (stale backup) before touching `~/.ssh`. `FORCE=1` overrides.

- `scripts/secrets.sh` with `make encrypt`, `make decrypt`, `make hooks`: secrets in `private/`
  are tracked only sops-encrypted under `X.dist/` dirs and decrypted to `X/` (git-ignored).
  Unchanged files are not re-encrypted, newer local edits are never overwritten.

- `private/.githooks/pre-commit`: refuses commits of anything outside `*.dist/` or of plaintext.
  Enabled once per clone with `make hooks`.

- `tests/backup.bats` (25 tests) with test doubles in `tests/mocks/backup/`. `make test` now runs
  every suite under `tests/`, including `sel-install.bats`, which it skipped before.

- `docs/architecture.md` with the secrets and backup flows. The ssh-restore chart is reduced
  to two questions (right key? safe to install?), uses the default file names (`id_ed25519_sops.age`, `.pub`) and has a
  terminology table.

### Security

- **Antigravity permission hardening** (`harness/antigravity/settings.json.dist`,
  `stow/.config/gemini/hooks/guard.sh`, `stow/.config/gemini/hooks.json`): token-based POSIX
  `command(regex:...)` rules, workspace-relative file deny rules, and a `PreToolUse` guard hook
  blocking force pushes, sensitive `.env*`/credential paths (including `..` traversals), and writes to
  `.git/config`, `.git/hooks`, or `status_line.sh` (canonical `harness/scripts/status_line.sh` and its
  symlinked paths).

- `scripts/secrets.sh` no longer decides by mtime alone. A decrypted copy that differs from its
  encrypted file and is not newer (a pull, checkout or reset rewrote that file) stops the run:
  `make decrypt` no longer overwrites it and `make encrypt` no longer skips it. Both name the file
  and exit 1 after the other files are done. `touch` the copy and `make encrypt` keeps it,
  `FORCE=1 make decrypt` replaces it. `make encrypt` still needs no private key otherwise.
  Covered by `tests/secrets.bats` (10 tests) with a sops test double in `tests/mocks/secrets/`.

- The plaintext check in `scripts/secrets.sh` and in the pre-commit guard accepts only the marker
  sops writes in front of an encrypted value. A plaintext file that contained `"sops"` passed before
