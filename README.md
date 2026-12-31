# agent-token-optimizer

**A drop-in skill that cuts token usage in AI coding agents — without weakening the output.**

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Agent Skill](https://img.shields.io/badge/Agent%20Skill-SKILL.md-111827)](SKILL.md)

`agent-token-optimizer` is a single, tool-agnostic `SKILL.md` plus two small practical
examples. It gives an agent (or the person driving it) a concrete rule set for spending
far fewer tokens on the same work: targeted reads, diff-first edits, batched tool calls,
deterministic gates before waking a model, script/GPU offloading, output compression,
subagent hygiene, smart polling, and context/model tiering.

Works with any agent that can read instructions: **Claude Code, Codex, Cursor, Windsurf,
Cline, Aider, OpenClaw, custom agents**.

---

## Why it works

Every model turn re-sends the whole conversation prefix, so:

```
cost ≈ (average context per turn) × (number of turns) + output tokens
```

A 40k-token context kept alive for 30 turns is **~1.2M input tokens**, even if every reply
is one line. The rules in this skill attack that product from both sides:

- **smaller context** — read ranges, not files; filter command output; offload bulk work to scripts;
- **fewer turns** — batch independent tool calls; gate watchers so idle ticks never reach the model;
- **cheaper work** — small models for triage, stable prompt prefixes for caching.

Each rule in [`SKILL.md`](SKILL.md) is phrased as a behavior an agent can follow and
includes the command patterns to do it.

---

## What's inside

| File | What it is |
|---|---|
| [`SKILL.md`](SKILL.md) | The skill: 9 rules with concrete commands, a pre-task checklist, and the top 10 token-burning anti-patterns |
| [`examples/check-gate.sh`](examples/check-gate.sh) | Ready-to-use deterministic gate: SHA-256 state hash over URLs / files / command output. Exits `0` only when something changed |
| [`examples/lean-commands.md`](examples/lean-commands.md) | Low-token equivalents of common `git`, `gh`, `rg`, `curl`, `pytest`, `npm`, log and file commands |
| [`README.fa.md`](README.fa.md) | Full Persian version of this README |
| [`LICENSE`](LICENSE) | MIT |

### The nine rules at a glance

| # | Rule | Core idea |
|---|---|---|
| 1 | Targeted Reads & Searches | `rg -n` + line range instead of reading whole files |
| 2 | Diff-First Editing | exact-match patches instead of full-file rewrites |
| 3 | Parallel Tool Batching | all independent calls in one turn (linear, not quadratic, growth) |
| 4 | Deterministic Gates Before LLM Wakeups | hash/HTTP/exit-code check runs first; idle tick = 0 model tokens |
| 5 | Script & GPU Offloading | deterministic work goes to scripts / external workers |
| 6 | Output Compression & Truncation | `--jq`, `-q`, `--stat`, `head`, `-x --tb=line`, save-to-disk |
| 7 | Subagent & Delegation Hygiene | compact self-contained brief, bounded result, no transcript pasting |
| 8 | Smart Polling & Backoff | no busy loops; one-shot checks, exponential backoff, stop conditions |
| 9 | Context Hygiene & Model Tiering | stable prefixes for prompt caching, cheap models for triage, reset when done |

---

## Illustrative before/after (estimates, **not** a benchmark)

These are **arithmetic illustrations** based on the cost formula above, not measured
benchmark results. Real numbers depend on your agent, model, repository and task. The
assumptions are stated so you can redo the math for your own workload, and the last
section tells you how to measure it for real.

| Workload | Naive pattern (assumed) | Lean pattern (assumed) | Input-token ratio |
|---|---|---|---|
| Bug fix in a 2,000-line module | 40k ctx × 25 turns = 1.0M | 12k ctx × 8 turns = 96k | ~10× fewer |
| Multi-file feature | 60k ctx × 40 turns = 2.4M | 20k ctx × 14 turns = 280k | ~8× fewer |
| Repo-wide rename / refactor | 50k ctx × 60 turns = 3.0M | 18k ctx × 25 turns = 450k | ~6× fewer |
| Log triage from a 50 MB file | log lines pasted in: 150k+ | script summary + 20 lines: <5k | >30× fewer |
| Idle watcher / cron, 288 ticks/day | 288 model calls | 1 gate script × 288 + 2–6 model calls | >95% fewer calls |
| Subagent research | whole transcript pasted (30k) × 10 turns = 300k | 2k brief × 10 turns = 20k | ~15× fewer |

**Read it as:** "these are the orders of magnitude the rules target when the stated
assumptions hold." Treat them as a pattern to reason from — then measure your own.

---

## Install

Pick your agent. All commands pull the single `SKILL.md` (or clone the repo) — no build
step, no dependencies.

### Claude Code (skill)

```bash
git clone --depth 1 https://github.com/HELBOYCODER/agent-token-optimizer.git \
  ~/.claude/skills/agent-token-optimizer
```

Claude Code discovers `~/.claude/skills/<name>/SKILL.md` automatically. For a per-project
install, clone into `.claude/skills/agent-token-optimizer` instead.

### Codex (`AGENTS.md`)

```bash
mkdir -p ~/.codex
curl -fsSL https://raw.githubusercontent.com/HELBOYCODER/agent-token-optimizer/main/SKILL.md \
  | awk 'BEGIN{n=0} /^---$/ && n<2 {n++; next} n>=2' >> ~/.codex/AGENTS.md
```

Or place the same block in a project-level `AGENTS.md` that Codex reads on every task.

### Cursor (project rule)

```bash
mkdir -p .cursor/rules
{
  printf -- '---\ndescription: Cut token usage and cost in AI coding agents\nalwaysApply: true\n---\n\n'
  curl -fsSL https://raw.githubusercontent.com/HELBOYCODER/agent-token-optimizer/main/SKILL.md \
    | awk 'BEGIN{n=0} /^---$/ && n<2 {n++; next} n>=2'
} > .cursor/rules/agent-token-optimizer.mdc
```

### Windsurf / Cline / Aider / generic agents

```bash
# Windsurf
mkdir -p .windsurf/rules
curl -fsSL https://raw.githubusercontent.com/HELBOYCODER/agent-token-optimizer/main/SKILL.md \
  | awk 'BEGIN{n=0} /^---$/ && n<2 {n++; next} n>=2' > .windsurf/rules/agent-token-optimizer.md

# Cline
mkdir -p .clinerules
curl -fsSL https://raw.githubusercontent.com/HELBOYCODER/agent-token-optimizer/main/SKILL.md \
  | awk 'BEGIN{n=0} /^---$/ && n<2 {n++; next} n>=2' > .clinerules/agent-token-optimizer.md

# Aider: add to CONVENTIONS.md and run `aider --read CONVENTIONS.md`
# OpenClaw / custom agent: put the body of SKILL.md in the system prompt or rules file,
# or expose the folder as a skill directory.
```

**Any other agent:** paste the body of `SKILL.md` into its system prompt / rules / custom
instructions field. It is plain Markdown with no tool-specific syntax.

---

## Using the gate example

```bash
chmod +x examples/check-gate.sh

# 1) Watch a URL + a git tag; exit 0 only when one of them changed
examples/check-gate.sh --name release-watch \
  --url "https://api.example.com/releases/latest" \
  --cmd "git -C /srv/app rev-parse HEAD"

# 2) Use it in front of any agent call
if examples/check-gate.sh --name release-watch --quiet --url "$URL"; then
  your-agent "Summarize what changed since the last fingerprint"
fi
```

Exit codes: `0` changed (wake the model) · `1` unchanged (skip) · `2` error · `64` usage.
State lives in `${XDG_STATE_HOME:-~/.local/state}/check-gate/<name>.sha256`.
See the header of [`examples/check-gate.sh`](examples/check-gate.sh) for every option.

---

## Measuring your own savings

1. Pick one representative task and run it as usual; note **input tokens** and **number of
   model calls** from your agent's usage readout or provider dashboard.
2. Reset, install this skill, and run the same task.
3. Compare: the target is fewer input tokens per task and/or fewer calls per task.
4. Keep what moved a number; drop anything that only added ceremony.

---

## خلاصهٔ فارسی

**agent-token-optimizer** یک اسکیل تک‌فایلی (`SKILL.md`) و مستقل از ابزار است که مصرف توکن
ایجنت‌های کدنویسی را بدون افت کیفیت خروجی کم می‌کند. منطق اصلی ساده است: هر نوبت گفت‌وگو
کل تاریخچه را دوباره ارسال می‌کند، پس هزینه تقریباً برابر است با «اندازهٔ کانتکست × تعداد
نوبت‌ها + خروجی». همهٔ قواعد این اسکیل یکی از سه کار را می‌کنند: کوچک‌کردن کانتکست،
کم‌کردن تعداد نوبت‌ها، یا واگذاری کار به اسکریپت/مدل ارزان‌تر.

۹ قاعدهٔ اسکیل:

1. **خواندن و جست‌وجوی هدفمند** — اول `rg -n`، بعد فقط همان چند خط؛ نه خواندن کل فایل.
2. **ویرایش مبتنی بر دیف** — پچ دقیق به‌جای بازنویسی کل فایل.
3. **دسته‌ای‌کردن ابزارهای موازی** — همهٔ فراخوانی‌های مستقل در یک نوبت.
4. **گیت قطعی قبل از بیدارکردن LLM** — هش وضعیت/HTTP/کد خروج قبل از هر اجرای زمان‌بندی‌شده.
5. **واگذاری به اسکریپت و GPU** — پردازش داده و رندر سنگین بیرون از کانتکست مدل.
6. **فشرده‌سازی و برش خروجی** — `--jq`، `-q`، `--stat`، `head`، `-x --tb=line`، ذخیره روی دیسک.
7. **بهداشت ساب‌ایجنت** — بریف فشرده و خودکفا، بدون ارسال تاریخچهٔ کامل.
8. **پولینگ هوشمند با backoff** — بدون حلقهٔ بی‌دلیل؛ بررسی یک‌باره و شرط توقف.
9. **بهداشت کانتکست و لایه‌بندی مدل** — پرامپت پایدار برای prompt caching، مدل ارزان برای کارهای روتین، ریست پس از پایان کار.

فایل‌ها: [`SKILL.md`](SKILL.md) · [`examples/check-gate.sh`](examples/check-gate.sh) ·
[`examples/lean-commands.md`](examples/lean-commands.md) · [`README.fa.md`](README.fa.md) (نسخهٔ کامل فارسی).

نصب سریع برای Claude Code:

```bash
git clone --depth 1 https://github.com/HELBOYCODER/agent-token-optimizer.git \
  ~/.claude/skills/agent-token-optimizer
```

---

## Author & license

Made by [HELBOYCODER](https://github.com/HELBOYCODER) · MIT License · see [`LICENSE`](LICENSE).
