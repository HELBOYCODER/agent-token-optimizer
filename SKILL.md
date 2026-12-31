---
name: agent-token-optimizer
description: Cut token usage and cost in AI coding agents without losing quality. Use when starting or running any task in an agent (Claude Code, Codex, Cursor, Windsurf, Cline, Aider, OpenClaw, or a custom agent), when writing prompts, tools, loops, cron jobs or watchers for an agent, or when token bills, context limits or slow sessions are a concern. Covers targeted reads, diff-first editing, parallel tool batching, deterministic gates before LLM wakeups, script/GPU offloading, output compression, subagent hygiene, smart polling, and model tiering.
---

# Agent Token Optimizer

A practical rule set for spending fewer tokens per task **without lowering output quality**.
It is tool-agnostic: every rule maps to a behavior any agent (or the human prompting it) can follow.

## The one mental model

Almost all token spend comes from two numbers:

```
cost ≈ (average context size per turn) × (number of turns) + (output tokens)
```

Every turn re-sends the whole conversation prefix to the model. So a 40k-token context
kept alive for 30 turns costs **1.2M input tokens** even if each reply is one line.
Every rule below does one of three things:

1. **Shrinks context** (fewer / smaller things in the window),
2. **Shrinks turn count** (fewer round-trips), or
3. **Moves the token work off the LLM** (to a script, a cheap model, or the GPU).

If a habit does none of these three, it is not an optimization.

---

## Rule 1 — Targeted Reads & Searches

**Never load a whole file or directory to find one thing.**

- Search first, read second: run a line-numbered search, then read only the matching
  range (or a small window around it).
- Before reading an unknown file, get its size: if it is longer than ~200 lines, do not
  read it top-to-bottom on the first pass.
- List directories one level at a time and exclude generated/noisy folders
  (`node_modules`, `.git`, `dist`, `build`, `__pycache__`, `vendor`).
- Prefer a short structural view (symbols, function names, headings) over raw content.

```bash
# 1) Locate
rg -n --no-heading -m 5 "handlePayment" src/ -g '!node_modules'
# 2) Read only the range you found
sed -n '140,182p' src/billing/payments.ts
# 3) Size check before any full read
wc -l src/billing/payments.ts
```

**Avoid:** `cat bigfile`, reading a 3,000-line log, "just in case" reads of 10 files.
Each 1,000-line file is roughly 10–15k tokens sitting in context for every later turn.

---

## Rule 2 — Diff-First Editing

**Send a patch, not a rewrite.**

- For an existing file, change only the lines that must change (exact-match edit/patch
  tool, `git apply`, `apply_patch`, or an `edit` operation).
- Only rewrite a file whole when it is new, tiny (< ~150 lines), or more than ~60% of it
  actually changes.
- Keep edits minimal: do not reformat, re-indent, or "clean up" unrelated code in the
  same patch — it multiplies output tokens and hides the real change in review.
- For big generated files, edit the generator, not the output.

**Why it saves:** a whole-file rewrite pays input (the old file) + output (the new file)
every time; a 20-line patch pays for 20 lines. On a 1,500-line file that is typically a
10–30× reduction for that edit.

---

## Rule 3 — Parallel Tool Batching

**Independent calls go in the same turn — one turn, many calls.**

- Before acting, list the calls you need; anything that does not consume another call's
  result is batched together in a single turn.
- Typical batch: search + list dir + check git status + read a config = 1 turn instead of 4.
- Only serialize when call B genuinely needs output from call A.
- When writing scripts or agents, prefer one process that emits a structured JSON summary
  over N sequential tool invocations.

**Why it saves:** every sequential turn re-ingests the growing prefix. Five small
round-trips at ~15k context = ~75k input tokens; the same five calls in one turn = ~15k.
Chained turns grow **quadratically**, batched turns grow **linearly**.

---

## Rule 4 — Deterministic Gates Before LLM Wakeups

**A watcher/cron job must prove something changed before it costs a single model token.**

- Put a cheap, deterministic check in front of any scheduled or event-driven agent run:
  a state hash, an HTTP status/ETag, a file mtime/hash, or a command's exit code.
- If nothing changed → exit non-zero (skip) and never wake the model.
- If changed → run the agent once with *only the delta* as input.
- This is the single highest-leverage rule for recurring agents: an idle watcher that
  wakes every 5 minutes burns 288 model calls a day to say "nothing new".

A ready-to-use gate script lives at [`examples/check-gate.sh`](examples/check-gate.sh):

```bash
# Exit 0 only when the watched state changed; exit 1 (skip) otherwise.
./examples/check-gate.sh --name deploy-status \
  --url "https://api.example.com/status" \
  --cmd "git -C /srv/app rev-parse HEAD"

# cron / scheduler wrapper
examples/check-gate.sh --name feeds --url "$FEED_URL" && your-agent "summarize new items"
```

Gate on the **narrowest signal** that answers "is there anything to do?" — not the full
page body when an ETag or a single field would do.

---

## Rule 5 — Script & GPU Offloading

**If a deterministic program can do it, the model should not.**

- **Transform / parse / filter:** write a small script (Python, jq, awk, sed) instead of
  asking the model to read raw data and reformat it.
- **Download / extract / convert:** `curl -o`, `jq`, `unzip`, `ffmpeg`, `pandoc`,
  `pdftotext` — the model reads the 5-line summary, not the 50MB payload.
- **Heavy compute / rendering:** images, video, transcription, embeddings, bulk scraping,
  model training → run on an external GPU/worker/queue; the agent only submits a job and
  reads a short status line.
- **Log analysis:** have the script print counts, the top 20 lines, and the first error,
  not the log.
- **Verification:** a test/exit code is cheaper than a model re-reading code to "check".

Pattern: *the model writes the script once (~300 tokens), the script processes 100MB,
the model reads 5 lines of output.* The alternative is the model reading 100MB of context.

---

## Rule 6 — Output Compression & Truncation

**Every command in an agent is a token faucet. Turn it down.**

- Request only the fields you need (`--json field1,field2`, `--jq`, `-c` compact JSON).
- Use quiet/narrow modes for tools (`-q`, `--silent`, `--oneline`, `--stat`, `-x`, `--tb=line`).
- Cap output: `head`, `tail -n 50`, `head -c 4000`, `grep -m 20`, `rg -c`.
- Save long output to a file and read only the slice you need later.
- Prefer summaries (counts, diffs, error lines) over full listings.

See [`examples/lean-commands.md`](examples/lean-commands.md) for drop-in low-token
equivalents of common `git`, `gh`, `rg`, `curl`, `pytest`, and `npm` commands.

```bash
git log --oneline -10                         # ~80 tokens   (not the full multi-line log)
gh pr list --json number,title --jq '.[]'     # 2 fields      (not 20 fields)
curl -fsSL "$URL" -o /tmp/r.json && jq -c '{ok,count:.items|length}' /tmp/r.json
pytest -q -x --tb=line                        # first failure, one line
```

**Rule of thumb:** if a tool result is longer than ~2,000 tokens and you did not ask for
it, treat it as a bug to fix with a flag, pipe, or script.

---

## Rule 7 — Subagent & Delegation Hygiene

**A subagent should receive a brief, not a transcript.**

- Write a **self-contained, compact brief**: goal, exact paths/IDs, constraints, output
  format, and what *not* to do. Never forward the whole parent history.
- Ask for a **bounded result**: "return ≤ 20 lines of structured findings, file paths, and
  the evidence" — not a full essay or raw tool dump.
- Put long-running command output in a file the subagent writes and you read selectively.
- One subagent per independent workstream; do not have two read the same files.
- Close or pause subagents/watchers whose job is finished — an idle agent still costs if
  something keeps waking it.

**Why it saves:** a subagent re-ingests its brief on every turn. A 2k-token brief × 10
turns is cheap; a pasted 30k-token transcript × 10 turns is 300k tokens before any work.

---

## Rule 8 — Smart Polling & Backoff

**No busy loops. No "check again in 5 seconds" by re-prompting the model.**

- Poll with **one-shot** checks (Rule 4 gate) driven by a scheduler, not a model loop.
- Use **exponential backoff** (e.g. 30s → 1m → 5m → 15m) and a hard timeout.
- Sleep inside the script/worker, not by having the model wait and retry.
- Stop polling as soon as the condition is met — or when it can never be met (terminal
  state, error, expired deadline).
- Prefer webhooks/events over polling when the source supports them.
- Never keep a recurring timer alive after its goal is reached; disable it.

```bash
# Good: shell sleeps, model only runs on success or final failure.
for delay in 5 15 60 300; do
  if curl -fsS -o /dev/null "$JOB_STATUS_URL?job=$ID"; then succeed; break; fi
  sleep "$delay"
done
```

---

## Rule 9 — Context Hygiene & Model Tiering

**Keep the window small, stable, and matched to the job.**

- **Stable prefix = prompt-cache hits.** Put the system prompt and rarely-changing
  instructions first, identically word-for-word across turns; append changing data at the
  end. A cached prefix can be billed at a fraction of fresh input tokens on providers that
  support prompt caching.
- **Do not re-read unchanged files.** Track what you already loaded (a short working memo
  or a hash list) and reuse it; only re-read after a change.
- **Tier your models.** Use the cheapest capable model for routing, classification,
  extraction, formatting, summarization, and title/log triage; reserve the large model for
  reasoning, planning, and hard debugging.
- **Compact or reset.** When a task is done or the context is bloated with old results,
  write a short handoff summary (goal, decisions, paths, next step) and start a fresh
  session instead of dragging the full history forward.
- **Keep scratch state on disk.** Notes, plans, and intermediate results belong in files
  the agent reads on demand, not in the conversation window.
- **Don't re-paste.** Reference a file path instead of quoting its content again.

---

## Quick checklist before any heavy task

- [ ] Did I search first and scope reads to the matching lines? (Rule 1)
- [ ] Is my edit a minimal patch rather than a full-file rewrite? (Rule 2)
- [ ] Are independent lookups batched into one turn? (Rule 3)
- [ ] Does a watcher/cron have a cheap gate before calling the model? (Rule 4)
- [ ] Can a script, CLI, or GPU do the heavy part instead of the model? (Rule 5)
- [ ] Will each command's output be small and filtered? (Rule 6)
- [ ] Is any subagent getting a compact brief instead of history? (Rule 7)
- [ ] Am I polling only with backoff and a stop condition? (Rule 8)
- [ ] Is the stable part of my prompt unchanged (cache-friendly), and is this task on the
      cheapest model that can do it? (Rule 9)

If you can tick every box, you are typically spending a small fraction of the tokens a
default "read everything, rewrite everything, retry in a loop" workflow costs.

---

## Common mistakes that burn ~80% of tokens

| # | Anti-pattern | What it costs | Fix |
|---|--------------|---------------|-----|
| 1 | `cat`-ing whole files / dumping directories | 10–15k tokens per file, re-sent every turn | `rg -n` + range read (Rule 1) |
| 2 | Rewriting entire files for a 5-line change | old + new file in tokens, every edit | exact-match patch (Rule 2) |
| 3 | One tool call per turn, many turns in a row | context re-ingested per call, quadratic growth | batch independent calls (Rule 3) |
| 4 | Cron/watcher waking the model on every tick | hundreds of no-op calls per day | state-hash gate (Rule 4) |
| 5 | Model reading/formatting large data inline | raw payload fills the window | script/jq/GPU offload (Rule 5) |
| 6 | Unbounded command output (full logs, full JSON) | thousands of tokens per command | flags, pipes, `head`, `--jq` (Rule 6) |
| 7 | Pasting whole history into a subagent | brief re-read on every subagent turn | compact self-contained brief (Rule 7) |
| 8 | "Check again in 5s" loops | repeated calls until timeout | backoff + stop condition (Rule 8) |
| 9 | Re-reading unchanged files; big model for trivia | wasted input + wrong price tier | memo/hash + model tiering (Rule 9) |
| 10 | Never resetting a long session | every turn pays for the whole bloated history | summary + fresh session |

---

## Measuring (do this once, then trust the rules)

- Use your agent's token/usage readout (or provider dashboard) before and after applying
  the rules to one representative task.
- Track two numbers: **input tokens per task** and **number of model calls per task**.
- If a change does not move at least one of them, revert it — complexity is not the goal.

For an illustrative before/after comparison (estimates, not a benchmark), see
[`README.md`](README.md).
