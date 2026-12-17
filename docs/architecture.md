# Architecture

How secrets, key backups and model delegation work.

## Secrets in `private/`

Secrets are tracked only sops-encrypted. Every top-level dir ending in `.dist`
holds the encrypted files; the same path without `.dist` holds the decrypted
copies, which are git-ignored. Tools never read the encrypted files: their
configs point at the decrypted copies.

```mermaid
flowchart LR
    subgraph repo["private/ (git submodule)"]
        dist["X.dist/…<br/>encrypted, committed"]
        plain["X/…<br/>decrypted, git-ignored, mode 600"]
    end

    plain -- "make encrypt<br/>sops encrypt" --> dist
    dist -- "make decrypt<br/>sops decrypt" --> plain

    plain --> tools["tool configs<br/>(stow symlinks, includes)"]

    hook{{"pre-commit guard<br/>(make hooks, once per clone)"}}
    dist -. "git commit" .-> hook
    hook -- "only encrypted *.dist/** allowed" --> git[(private repo)]
```

| Piece | Role |
|---|---|
| `.sops.yaml` | creation rules and key groups for the encrypted files |
| `scripts/secrets.sh` | `encrypt` / `decrypt` / `hooks`; skips files in sync, keeps newer local edits, stops when only you can decide |
| `private/.gitignore` | allowlist: only `*.dist/**`, `.gitignore`, `.githooks/` |
| `private/.githooks/pre-commit` | refuses staged files outside `*.dist/` and plaintext inside it |

### How `encrypt` and `decrypt` decide

Every secret exists twice: the encrypted version, which git tracks, and the readable decrypted version,
which git ignores. Neither command may silently overwrite a change in the other version, so
the script has to know which version changed.

Reading an encrypted file needs your keys (YubiKey touch + ssh key). To avoid that on every
run, the script gives both files the same file time when it finishes. On the next run the
times show what happened in between:

| Decrypted version | What happened | `make encrypt` | `make decrypt` |
|---|---|---|---|
| has the same time | nothing | skips the file | nothing to do |
| is newer | the decrypted version was edited| writes it into the encrypted version | keeps the edit |
| is older, same content | git rewrote the encrypted file (pull, checkout, reset), the secret is the same | nothing: both get the same time again | nothing: both get the same time again |
| is older, other content | git rewrote the encrypted file and the two versions disagree | stops on that file | stops on that file |
| is missing | new machine, or a new secret from git | - | writes the decrypted version |

The two "is older" rows are the one case where `make encrypt` needs the keys: the times
cannot tell whether the decrypted version is only outdated or holds an edit that was never
encrypted, so the script reads the encrypted file and compares.

A stop changes no file. The script names the file, finishes the other files and exits 1,
because only you know which version is right:

- to keep the decrypted version: `touch` it, then `make encrypt`
- to take the version from git: `FORCE=1 make decrypt`

## Key backups

The keys sops needs, each backed up passphrase-protected into
`BACKUP_ROOT/YYYYMMDD/`, optionally packed into one archive.

```mermaid
flowchart TB
    subgraph keys["Keys on the machine"]
        gpg["gpg secret key"]
        age["age identity"]
        yk["YubiKey identity stub"]
        sshk["sops ssh key"]
    end

    subgraph dir["BACKUP_ROOT/YYYYMMDD/"]
        gpgb["gpg backup"]
        ageb["age backup + .pub"]
        ykb["YubiKey stub backup + .pub"]
        sshb["ssh key backup + .pub"]
    end

    gpg -- gpg-backup --> gpgb
    age -- age-backup --> ageb
    yk -- age-yubikey-backup --> ykb
    sshk -- ssh-backup --> sshb

    dir -- pack --> archive["encrypted archive"]
    archive -- unpack --> dir

    dir -- "test-restore<br/>(temp dir, nothing touched)" --> check["checks pass"]
    dir -- "restore" --> keys
    dir -- "docker-extract<br/>(clean bash: container + verify)" --> check
```

Every check compares the restored key with the `.pub` / fingerprints saved in
the same backup. Passing `PUB=` / `FPR=` adds the independent check against a
value you noted elsewhere; `ssh-restore` also checks `.sops.yaml`.

### ssh-restore decisions

`ssh-restore` answers two questions: is the backup the right key, and how to put
it in `~/.ssh` without destroying anything. `ssh-test-restore` runs the same flow
into a temp dir instead of `~/.ssh`.

#### Terminology

The chart uses the default names. They follow `SSH_KEY`, and `DEST=` picks
another target.

| Term | Meaning |
|---|---|
| `id_ed25519_sops.age` | the backup: the private key, encrypted with your passphrase |
| `id_ed25519_sops.pub` | stored next to the `.age` file at backup time: its public key |
| `PUB` | optional `make` variable: the public key you noted elsewhere, e.g. `PUB="ssh-ed25519 AAAA…"` |
| `FORCE=1` | restore even if `.sops.yaml` does not list the key |
| `STAMP` | restore time, `YYYYMMDD-HHMMSS` |

#### Flow

`PUB` comes from outside the backup, so it also catches a swapped backup; the
backup `.pub` only catches a mismatch inside the backup. Hence `PUB` wins when passed.

The public key is computed from the temp private key (`ssh-keygen -y`), in
memory only.

Every abort happens before anything in `~/.ssh` is touched. Renamed files are kept,
never deleted. The key and its `.pub` are checked one by one: an identical key
(byte compare, so no passphrase prompt) is left as it is.

```mermaid
flowchart TD
    start([make ssh-restore]) --> dec["decrypt id_ed25519_sops.age<br/>into a temp private key file"]
    dec --> given{"PUB=… passed?"}
    given -- yes --> vspub{"public key computed from<br/>the temp private key = PUB?"}
    given -- no --> haspub{"backup has<br/>id_ed25519_sops.pub?"}
    haspub -- no --> refuse0[["abort: nothing to compare with"]]
    haspub -- yes --> vsfile{"public key computed from<br/>the temp private key<br/>= backup id_ed25519_sops.pub?"}
    vspub -- no --> refusepub[["abort: MISMATCH"]]
    vspub -- yes --> hassops{".sops.yaml exists?"}
    vsfile -- yes --> hassops
    vsfile -- no --> refusefile[["abort: MISMATCH"]]
    hassops -- "no (check skipped)" --> old
    hassops -- yes --> sops{"that public key listed<br/>in .sops.yaml?"}
    sops -- yes --> old
    sops -- no --> force{"FORCE=1?"}
    force -- no --> refuse2[["abort: stale backup?"]]
    force -- "yes (restore anyway)" --> old{"~/.ssh/id_ed25519_sops or its .pub<br/>holds another key?"}
    old -- yes --> aside["rename it to<br/>id_ed25519_sops.replaced-STAMP(.pub)"]
    old -- no --> write
    aside --> write["move the temp private key to<br/>~/.ssh/id_ed25519_sops, mode 600;<br/>write its .pub if missing"]
```

### Code layout

`scripts/backup.sh` is the only entry point: settings, `parse_args`, `prepare`,
and dispatch of `<command>` to a `cmd_*` function. The work lives in modules:

| Module | Commands |
|---|---|
| `scripts/backup/common.sh` | helpers: argument checks, backup paths, `latest`, temp dir |
| `scripts/backup/gpg.sh` | `gpg-fingerprint`, `gpg-backup`, `gpg-test-restore`, `gpg-restore` |
| `scripts/backup/age.sh` | `age-backup`, `age-test-restore`, `age-restore` |
| `scripts/backup/yubikey.sh` | `age-yubikey-backup`, `age-yubikey-test-restore` |
| `scripts/backup/ssh.sh` | `ssh-backup`, `ssh-test-restore`, `ssh-restore` |
| `scripts/backup/verify.sh` | `verify` |
| `scripts/backup/pack.sh` | `pack`, `unpack`, `run`, `summary` |

`run` starts each command as a new process of `backup.sh` (`BACKUP_SCRIPT`), so
one failing command stops the run and every command gets a clean temp dir.

## Delegation: orchestrator and executor

The `delegate` skill (`harness/skills/delegation/`) splits a coding task across
models or harnesses. The orchestrator session (Claude Code, Antigravity `agy`, or
a terminal) writes the spec, validates the result and decides. One or more
executors edit or analyze and return structured reports. The orchestrator and
executors never share a context window: the only channel is the spec going down
and a report coming up.

```mermaid
sequenceDiagram
    participant O as Orchestrator (Claude Code / agy)
    participant D as delegate.sh
    participant P as executor (pi, opencode, codex, claude or agy)
    participant G as model (GLM-5.3, Haiku, Sonnet, Gemini, ...)
    O->>O: write spec: goal, files, constraints, acceptance
    O->>D: delegate.sh [-x exec | --target ...] - < spec.md
    D->>D: resolve executor(s): --target (parallel read-only / fallback) or --executor / auto
    D->>P: headless run with the executor contract and a session id
    loop until the task is done
        P->>G: messages and tool results
        G-->>P: tool calls (read, edit, bash)
    end
    P-->>D: final message ending with ## Report
    D->>D: single-pass JSON status/usage, read-only check, watchdog
    D-->>O: report: Executor, Model, Actual model, Usage, Session, Read-only check, Status, Result, Changes
    O->>O: git diff, run tests and linters, check acceptance
    alt findings
        O->>D: delegate.sh --via v --executor x --session id [--model m] [--read-only] "findings"
    else accepted
        O->>O: commit per project rules
    end
```

One interface, five executors:

| Executor | Headless run | Feedback round | Read-only | Contract |
|---|---|---|---|---|
| `pi` (default) | `pi -p --mode json --no-approve --session-id <id>` in a hermetic `PI_CODING_AGENT_DIR`, task on stdin | same id | `--tools read,grep,find,ls` | `--append-system-prompt <file>` |
| `opencode` (auto fallback) | `opencode run --standalone --auto --session <id>` | same id | `--agent plan` | ahead of the task |
| `codex` | `codex exec --json --output-last-message`; thread id from `thread.started` | `codex exec resume <thread> -c sandbox_mode=<mode>` | `-s read-only` | ahead of the task, on stdin |
| `claude` | `claude -p --session-id <uuid> --permission-mode acceptEdits --output-format json`, `CLAUDE_QUIET=true` | `claude -p --resume <uuid>` | `--tools Read,Grep,Glob` | `--append-system-prompt <text>` |
| `agy` | `agy --output-format json --disable-slash-commands --mode auto -p <prompt>`, `AGY_QUIET=true` | `agy --resume <conversation_id>` | `--mode plan` | ahead of the task, on `-p` |

Inside Claude Code's sandbox only `pi` runs directly: `opencode` needs a local
port, `codex` nests its own Seatbelt profile and writes `~/.codex`, `claude`
reads AWS auth files, and `agy` needs Google auth and `~/.gemini/antigravity-cli`.
The other four run from an unsandboxed shell or through the `tuios` transport.

`--via tuios` swaps the headless subprocess for an interactive agent in a
tuios pane: `tuios start-agent <executor> --name dlg-<id> --grants none`
opens it at its prompt, `tuios ask-agent -w dlg-<id>` types the task and
returns the reply once the agent is back at rest, and `tuios get-agent-state`
plus `tuios peek-prompt` turn a `needs_input` agent into exit status 3 with
the blocking prompt in the report. The pane lives in the user's terminal
session, outside the sandbox, so every executor works there and approval
dialogs are answered by the user. The auto chain ends here when neither `pi`
nor `opencode` is installed and a tuios daemon is running. tuios was chosen
over herdr because its `ask-agent` returns the reply as data instead of a
scrollback read, and tuios answers herdr's CLI anyway for tools built on it.

### ADR: a script and a skill, not a subagent

Context. Claude Code subagents can run on another Anthropic model, but not on
another vendor: one process has one endpoint and one credential. GLM has to run
as a separate process.

Decision. A self-contained Bash 3.2 script inside the skill directory drives
one of four headless executors behind one interface, `pi` first. The skill
tells the orchestrator how to spec, validate and iterate; the executor prompt
tells the model what to report. The orchestrator calls the script through
Bash, so dispatches can run in the background and in parallel on disjoint
file sets.

Alternatives considered:

| Option | Why not |
|---|---|
| Headless Claude Code on Z.ai's Anthropic-compatible endpoint | a second config dir and key wiring; Anthropic documents non-Claude routing as unsupported; the user chose Pi |
| OpenCode as executor | binds a local port even in standalone mode, which the sandbox refuses |
| A Haiku subagent wrapping the executor | an extra, lossy model hop; the script already bounds the output |
| An LLM gateway mapping an alias to GLM | the orchestrator's own traffic would cross the gateway, which would have to speak the AWS auth path |

Consequences. Pi runs with a relocated config dir (`DELEGATE_STATE_DIR/agent`),
offline startup, no extensions, MCP servers or skills, and the `ask_question`
tool excluded: a headless run cannot answer. Feedback rounds reuse the Pi
session by id, so the executor keeps its context. Credentials stay in the
environment (`ZAI_API_KEY`); the sandbox needs `api.z.ai` allowed, per Bash call
through `allowed_domains` or in `sandbox.network.allowedDomains`. The executor
acts without approval prompts, so the sandbox is the boundary, and the
orchestrator re-runs every check itself.

### ADR: the outcome is measured, not reported

Context. pi exits 0 after a provider failure: observed inside the sandbox with
`api.z.ai` denied, pi retried three times, emitted an assistant message with
`stopReason: "error"` and exited 0 with an empty stderr; in text mode it printed
nothing and did not exit for over an hour. An exit code is transport, not
content, and a tool allowlist is a promise, not proof that nothing was written.

Decision. Every signal the report carries is measured by the script:

```mermaid
stateDiagram-v2
    [*] --> Running: dispatch (own process group)
    Running --> Finished: executor exits
    Running --> Timeout: DELEGATE_TIMEOUT, SIGTERM, SIGKILL after the grace
    Running --> Interrupted: SIGHUP, SIGINT or SIGTERM to the script
    Running --> Blocked: tuios agent needs_input
    Finished --> Ok: exit 0 and stopReason not error or aborted
    Finished --> FailedStop: exit 0 but last assistant stopReason error or aborted
    Finished --> FailedSilent: exit 0 but no assistant message
    Finished --> FailedExit: exit code not 0
    Ok --> [*]: exit 0, Read-only check unchanged or CHANGED
    FailedStop --> [*]: exit 1, run files kept
    FailedSilent --> [*]: exit 1, run files kept
    FailedExit --> [*]: exit 1, run files kept
    Timeout --> [*]: exit 4, run files kept
    Interrupted --> [*]: executor stopped, exit 129, 130 or 143
    Blocked --> [*]: exit 3
```

pi runs in `--mode json`; `jq` reads the session id, the assistant text parts,
the last `stopReason` and `errorMessage`, and sums `usage` over the run. Lines
that are not JSON objects are skipped, and a stream without an assistant message
fails the round. The executor runs in its own process group (`set -m` around the
spawn), so a stuck tool command dies with it. The watchdog is a second job that
polls that group: at the limit it writes a marker, sends SIGTERM, and SIGKILL to
what is left after `DELEGATE_KILL_GRACE` seconds. A signal to the script stops
the group the same way; after a `kill -9` of the script the watchdog still
fires. `--read-only` hashes `git status --porcelain`, both diffs without the
user's diff drivers and the content of untracked files before and after the run;
a difference is `CHANGED`, a missing repository is `unknown`.

Alternatives considered:

| Option | Why not |
|---|---|
| Trust the exit code and the executor's `## Report` | the observed exit 0 after a failed run; the report is the executor's claim |
| A Node relay writing `result.json`, as in amElnagdy/delegate-skills | a second language in a Bash harness; the orchestrator reads Markdown as easily as JSON |
| GNU `timeout` or `setsid` for the watchdog | Homebrew-only on macOS; `set -m` is Bash 3.2 |
| Kill the executor PID only | leaves a hung tool command running after the report |
| A watchdog that sleeps through the whole limit | it cannot see that the group is gone and could signal a recycled group id later; a polling watchdog leaves with the group |

Consequences. `jq` is required for pi as it already was for codex. A read-only
`CHANGED` verdict is reported, not turned into an exit code: the skill tells the
orchestrator it fails the round. The event log lives in the run directory: a
successful run removes it, a failed run keeps it and names it in the report.
pi's own session file keeps the conversation for a feedback round. pi runs each
tool command in a process group of its own and stops it on SIGTERM, so a tool
command can outlive the run only when pi itself has to be killed with SIGKILL.

### ADR: multi-target fan-out and fallback via self-invocation

Context. Cross-harness workflows (e.g. Claude Code invoking `agy` and `codex` for
a second opinion, or failing over across models on quota/auth errors) need multiple
targets from one command without racing two writers on the same working tree or
compromising per-executor watchdog process groups.

Decision. Repeatable `--target <executor[:model]>` (split on the first `:`) pairs
with `--mode <auto|parallel|fallback>`. With `>1` targets, `auto` resolves to
`parallel` under `--read-only` and `fallback` for edits; `--mode parallel` without
`--read-only` exits `2` (directing parallel edits to `tuios fan` or separate git
worktrees). Multi-target runs self-invoke `delegate.sh` per target so every child
keeps its own `set -m` process group, watchdog, JSON collector, and failed-run
directory; the parent manages signal teardown, combined read-only fingerprinting,
and a summary table.

Alternatives considered:

| Option | Why not |
|---|---|
| Run multiple executors in-process in one shell | global run state and `set -m` watchdog traps collide across concurrent targets |
| Auto-create git worktrees for parallel edits in `delegate.sh` | duplicates `tuios fan` and leaves orphan worktrees/branches to clean up |
| Keep `delegate.sh` strictly single-target | forces manual shell orchestration for common read-only second opinions and provider fallback chains |

Consequences. Parallel `--read-only` comparisons and ordered fallback chains share
one CLI and report format, while single-target watchdog/signal guarantees stay
unchanged. `pi`, `claude`, and `agy` each parse their JSON output in a single `jq`
pass to capture session id, model, token usage, and structured errors even on exit 0.

### Code layout

| File | Role |
|---|---|
| `harness/skills/delegation/SKILL.md` | concise harness-agnostic loop: spec, dispatch, validate, decide |
| `harness/skills/delegation/references/{executors,queues}.md` | executor matrix, sandbox/tuios/safety details, queues and multi-target workflows |
| `harness/skills/delegation/executor-prompt.md` | contract appended to the executor's system prompt or prefixed on task |
| `harness/skills/delegation/scripts/delegate.sh` | executor resolution (`pi`, `opencode`, `codex`, `claude`, `agy`), multi-target parallel/fallback, direct and tuios transports, watchdog, read-only check, report, exit codes (0 ok, 1 failure, 2 usage, 3 blocked, 4 timeout, 129/130/143 after a signal) |
| `tests/delegate.bats`, `tests/mocks/{pi,opencode,codex,claude,agy,tuios}` | coverage with stubbed executors and tuios on a PATH that hides the real ones |

## Logger: theme, colors, highlighting

`scripts/logger.sh` prints syslog-style lines to stderr: a prefix, a level tag
and the message. A theme table gives each of the three a palette role per
level; a palette maps roles to RGB values.

```mermaid
flowchart TD
    load["source logger.sh<br/>or log_set_palette NAME"] --> known{"palette known?"}
    known -- no --> badpalette["abort: Unknown palette"]
    known -- yes --> mode{"LOG_COLOR"}
    mode -- "always" --> compiled
    mode -- "never" --> plain
    mode -- "auto (default)" --> detect{"NO_COLOR empty,<br/>TERM not dumb,<br/>stderr a terminal?"}
    mode -- "anything else" --> badmode["abort: Invalid LOG_COLOR"]
    detect -- yes --> compiled["compile each style to an escape string<br/>truecolor, else nearest 256-color"]
    detect -- no --> plain["every style is the empty string"]

    compiled --> logfn["log_info, log_error, …"]
    plain --> logfn
    logfn --> colored{"colors on?"}
    colored -- yes --> tokens["log_highlight: strings, variables,<br/>assignments, comments,<br/>commands and flags of a marked command line"]
    colored -- no --> line["one printf to stderr"]
    tokens --> line
```

| Piece | Role |
|---|---|
| `LOG_THEME_LEVELS` | one row per level: palette roles of the prefix, the tag (bold) and the message |
| `LOG_THEME_SYNTAX` | one palette role per token kind: string, variable, assignment, comment, command, flag |
| `LOG_SYNTAX_TOKENS` | one ERE alternative per token kind, each `(<boundary>)(<token>)` |
| `LOG_CODE` | the marker a caller puts around a command line; a control character, never printed |
| `LOG_SYNTAX_PATTERN` | a message, which is prose: the tokens, plus the text between two `LOG_CODE` markers |
| `LOG_COMMAND_PATTERN` | that text, which is a command line: the tokens, plus command words and flags |
| `RGB_<palette>_<role>` | palettes; `default` holds every role, a scheme (`LOG_PALETTE`) overrides the roles it names |
| `LOG_SGR_*` | the compiled styles, empty when colors are off |

## Animation: the banner logo

`scripts/animation/` plays the logo of the installer's banner like a game of falling blocks. A
scene file (`assets/logo/logo-animation.txt`) cuts the art (`assets/logo/logo-blocks.txt`) into pieces: each
piece shows up at its start time, makes its moves at the top, one or several in a frame, may start
bigger and shrink as it comes down, falls faster and faster, may bounce and roll along the floor,
and rests. The framework needs nothing from the scripts around it: `scripts/progress.sh` is its
client and hands it the colors, and the trail of the progress line falls and bounces by the same
physics. Run on its own, `animation.sh` plays a scene without colors.

```mermaid
flowchart LR
    subgraph client["scripts/progress.sh, the client"]
        styles["progress_set_styles<br/>colors from log_style"]
        banner["progress_banner"]
        line["progress_loop, progress_path<br/>the trail of the progress line"]
    end

    subgraph framework["scripts/animation/, sourced by animation.sh"]
        scene["scene.sh<br/>animation_load, _animation_parse"]
        timeline["timeline.sh<br/>paths, fall, bounces, rolls, scale, poses, pace"]
        sprite["sprite.sh<br/>turns, half rows, scale"]
        render["render.sh<br/>frames, fade, synchronized output"]
        clock["clock.sh<br/>animation_play, animation_wait"]
    end

    files[("logo-blocks.txt<br/>logo-animation.txt")] --> scene
    banner --> scene
    banner --> clock
    line -- "animation_fall, animation_bounce" --> timeline
    styles -- "ANIMATION_COLORS, styles, reset" --> render
    scene --> timeline
    timeline --> sprite
    clock --> render
    render -- "frames on stderr" --> terminal[["terminal"]]
```

Each piece has the frame it starts from, the frame it rests from, and a pose for every frame it is
in the air: its eighth turns, the columns beside its place and the half rows above it. A frame
writes what rests as text and sets the pieces in the air over it, each at its column.

### ADR: a framework of five modules, built for the logo

Context. The user asked
for gravity, a bounce and a start time per piece, a scene file written in icons, and to treat it
as a framework that other scripts could use, also outside this repository.

Decision. A directory of modules with one entry point and no dependency on the logger: a client
passes the styles. Built only for what the logo needs. Heights are counted in half rows, as the
block characters give two steps per cell, with integer physics: speed grows by a constant each
frame, and a bounce is the fall played backwards. Each step of the move kept the banner byte for
byte the same until a step was meant to change it.

Alternatives considered:

| Option | Why not |
|---|---|
| Frames rendered once into a file and played back | colors and palette fixed in the file, and a build step to keep it current |
| awk for the math | a second language; the awk of macOS may count bytes instead of characters |
| A framebuffer of squares, to join the halves of two pieces in one cell | 1.7 ms a frame on Bash 3.2 before colors; in a valid scene two pieces never share a cell |

Consequences. Start times are explicit, and nothing spaces the pieces on its own: `make test`
plays every frame and fails when a piece hides another one or leaves the canvas. A piece with a
shade (`░`) or with letters cannot be split in halves and moves in whole rows. Each frame sits
between the marks of synchronized output (`ESC[?2026h` and `ESC[?2026l`), so a terminal that knows
them shows only complete frames; any other ignores them. Bash 3.2 has no fractions in `read -t`
and no clock, so a frame waits with `sleep`.

### ADR: several moves in one frame, in brackets and as diagonals

Context. A piece faded in and shrank while it moved and fell, but each move, a column, a row or a
quarter turn, took a frame of its own, and the fall was straight down. The user asked for the upper
part of the t to slide down a hill: to fade in, shrink, turn and move sideways and down all at once.

Decision. Moves in brackets happen in the same frame, `[↙⟲]`, and a number repeats a bracket.
`↖ ↗ ↘ ↙` are a column and a row in one frame. The parser hands such a frame on in parentheses,
`(<vll)`, and the path takes a pose for each frame, not for each step: a pose already holds the
turns, the columns and the half rows. A piece that starts bigger shrinks with its height in its
moves as in its fall, so a slide shrinks it too.

Alternatives considered:

| Option | Why not |
|---|---|
| A mark that spreads the moves after it over the fall, with gravity | one icon, but the frames of the slide follow from the fall, not from the scene file |
| Diagonal arrows alone | a piece could not turn while it slides |
| A pose per frame written as numbers | not the icons the scene file is written in |

Consequences. A slide goes a cell a frame, without gravity, and ends where the moves lead: in its
place when they go down all its rows. The scene played byte for byte the same before the t used it:
no piece that starts bigger moved up or down.

### ADR: pinned installer header via VT100 DECSTBM with scrollback replay

Context. After confirming `install.sh`, the user wants the settled logo + live `.` eyes fixed at the
top while install logs scroll underneath, and full scrollable history of every log line once the
installer exits or fails.

Decision. `progress_pin_start` draws the settled banner once at the top of the screen and sets a
VT100 `DECSTBM` scroll region (`ESC[top;bottom r`) below it; `progress_start`/`progress_stop`
preserve `top`, and `_progress_draw_bar` updates the bottom progress bar and the 2 pinned eye cells
in one atomic DEC 2026 write. While pinned, `progress_pin_start` points `LOG_TEE_FILE` (a generic
mirror path in `logger.sh`, also honored by `install.sh`'s `run_cmd` when `[[ -t 1 ]]`) at a temp
file in `${TMPDIR}`. On exit or signal, `progress_pin_stop` restores `LOG_TEE_FILE`, resets `ESC[r`,
replays the banner and captured log into native terminal scrollback, and removes the temp file. Warp
(`TERM_PROGRAM=WarpTerminal`), short terminals, and non-TTYs auto-skip pinning.

Alternatives considered:

| Option | Why not |
|---|---|
| Per-terminal split-pane adapters (`tmux`, `wezterm`, `kitty`, `rex`, Ghostty AppleScript) | fragmented behavior: Rex lacks a pane-split CLI/AppleScript payload, WezTerm scrambles text on pane teardown, and Ghostty requires AppleScript automation |
| `DECSTBM` without temp-log capture | VT100 terminals discard lines scrolling off `top > 1`, so older install output and failure details are lost from scrollback |
| Redirecting FD 2 through `>(tee ...)` | breaks `[[ -t 2 ]]` and `stty size <&2`, and pollutes the captured log with progress-bar cursor sequences |

Consequences. One uniform VT100 mechanism works identically across Ghostty, Rex, WezTerm, Kitty,
Alacritty, and macOS Terminal.app with zero external dependencies and no files left on disk after
exit. During the run only the visible scroll region is shown; full native scrollbar history appears
automatically upon completion or interruption.

### Code layout

The modules hold only functions, as `install.sh` does: the constants and the state of each one
are set by its init function, which `animation_setup` calls. Each long function is a short list of
steps, as `install.sh`'s `install()` is. The steps share the lists of the function that calls them,
as Bash lets a function see the locals of its caller. The steps of a frame stay few: a call for
each piece in the air, none for each run, so a frame costs as much as before the split.

| File | Role |
|---|---|
| `scripts/animation/animation.sh` | entry point: `animation_setup` (the modules and their init functions), `_animation_define` (shared constants, the styles a client sets), `animation_main` when run |
| `scripts/animation/scene.sh` | `animation_load` (read art and scene, name the pieces, cut the runs, schedule), `_animation_parse` (effects, landings, moves) |
| `scripts/animation/sprite.sh` | `_animation_sprite` (squares, bounds, grid, cells): a piece turned, half a row lower, scaled; `_animation_scaled` for a frame |
| `scripts/animation/timeline.sh` | `_animation_path` (back-track, moves, drop), `_animation_land` (bounces and rolls), `animation_fall`, `animation_bounce`, `_animation_scale`, `_animation_pace` |
| `scripts/animation/render.sh` | `animation_frame` (what rests, the pieces in the air, `final`/`wink` eyes), `animation_canvas_height`, `animation_set_fades`, `animation_eye_glyph`, `animation_eye_paint`, `animation_pointer_push`, `animation_pointer_pop`, `_animation_draw`, `_animation_dim` |
| `scripts/animation/clock.sh` | `animation_play` (the pieces, two flickers, slide to top, Beat 1 eye expressions), `animation_wait` |
| `assets/logo/logo-animation.txt` | the logo's scene: the map, then a line of icons per piece |
| `tests/animation.bats`, `tests/progress.bats` | the framework, and the banner and the progress line that use it |
