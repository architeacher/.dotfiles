# Queues and Multi-Target Workflows

Reference for [SKILL.md](../SKILL.md) and [delegate.sh](../scripts/delegate.sh).

## Multi-Target Runs (`--target` and `--mode`)

Pass `--target <executor[:model]>` two or more times to dispatch across models or harnesses. Target
parsing splits on the **first** `:`, so model IDs containing colons (e.g. `opencode:ollama/qwen:32b`)
stay intact. A single `--target` behaves identically to `--executor` + `--model` (and supports
`--session`).

### Parallel `--read-only` fan-out (second opinions, reviews, investigations)

When `--read-only` is set and `--mode` is omitted (`auto`), multiple targets run concurrently:

```bash
bash "${HARNESS_DIR:-$HOME/.dotfiles/harness}/skills/delegation/scripts/delegate.sh" \
  --read-only \
  --target agy \
  --target claude:opus \
  --target codex \
  - < review-spec.md
```

- Each target runs in its own isolated `delegate.sh` subprocess with its own watchdog and report.
- Output is a single `# Delegate multi-target report` with a summary table (`Target`, `Status`,
  `Actual model`, `Usage`, `Session`), one combined `Read-only check`, and each target's full report.
- Exit code: `0` if every target succeeded, `3` if none hard-failed and at least one blocked in `tuios`,
  `4` if every target timed out, otherwise `1`.
- For second opinions on a contested decision, frame the spec with `## Agreed`, `## Contested`, and
  `## Deliverable` ("defend or concede each point with evidence").

### Ordered fallback chains (resilience across providers/quotas)

Without `--read-only`, `--mode auto` defaults to `fallback` (or pass `--mode fallback` explicitly for
`--read-only` fallback):

```bash
bash "${HARNESS_DIR:-$HOME/.dotfiles/harness}/skills/delegation/scripts/delegate.sh" \
  --mode fallback \
  --target pi:zai/glm-5.3 \
  --target agy \
  --target claude:sonnet \
  - < spec.md
```

- Targets run sequentially until one exits `0` (or `3` blocked in `tuios`).
- Missing binaries, credential errors, provider errors (exit `1`), and timeouts (exit `4`) advance to
  the next target.
- The winning target's full report is printed, followed by `## Fallback attempts` listing any earlier
  failures. If all targets fail, a multi-target failure report is printed.

### Parallel edits (why `--mode parallel` refuses writes)

`delegate.sh` rejects `--mode parallel` without `--read-only` (exit `2`) because concurrent editors in
one checkout race on files and produce an unreviewable `git diff`. When you want multiple models to
attempt the same edit task in parallel:

- Use `tuios fan` (e.g. `tuios fan 3 --agent 'claude,codex,agy' '...'`), which creates isolated
  worktrees, diffs attempts, and lets you verify and keep a winner; or
- Create separate `git worktree` checkouts and dispatch one single-target `delegate.sh` per worktree.

## Multi-Task Queues

A sweep across layers or files is a queue of bounded specs, not one monolithic spec:

1. **One task at a time in dependency order**: validate and commit each task before dispatching the
   next so `## Changes` stays honest. Parallelize only independent tasks in separate worktrees or on
   strictly disjoint file sets.
2. **Fresh session per task**: executors do not remember earlier tasks. Put any helper name, fixture
   path, or interface decided in task 2 into task 5's spec. Reuse `--session` only for feedback rounds
   on the same task.
3. **Track queues of 4+ tasks**: keep a small progress file beside the work recording status per task
   (`queued`, `at executor`, `landed <sha>`), what you verified, and items needing human review.
4. **Close with a coherence pass**: re-run full tests, linters, and builds; grep repo-wide for the
   changed pattern; inspect `git diff <base>..HEAD` as one diff for duplicated helpers, dead code, or
   old/new idioms side by side.
5. **Stop and ask the user** when a task cannot fit its spec, review challenges the plan, a gate breaks
   an already-landed task, or two consecutive tasks need rework for the same reason (then the spec's
   constraints are wrong, not the executor).
