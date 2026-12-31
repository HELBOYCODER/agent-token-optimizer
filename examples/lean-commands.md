# Lean Commands — low-token equivalents for everyday CLI calls

Every command an agent runs dumps its output into the context window, and that output is
re-sent on every later turn. These are drop-in, quieter replacements for the commands that
most often bloat agent sessions. Use the middle column instead of the left one.

> Rule of thumb: if you cannot predict the output size before running a command, cap it
> (`head`, `-m`, `--jq`, `--stat`, `-q`).

---

## git

| Verbose (avoid) | Lean (use) | Notes |
|---|---|---|
| `git status` | `git status --short --branch` | one line per file instead of a paragraph |
| `git diff` | `git diff --stat` first, then `git diff -- path/to/file -U2` | see *what* changed before reading *how* |
| `git diff` (huge) | `git diff --numstat` | added/removed counts per file |
| `git log` | `git log --oneline --no-decorate -10` | 10 lines total |
| `git log -p` | `git show --stat HEAD` then `git show HEAD -- path` | only the file you care about |
| `git show <sha>` | `git show --stat <sha>` / `git show <sha> -- path` | skip the full patch until needed |
| `git branch -a` | `git branch --format='%(refname:short)'` | no decorations |
| `git stash list` | `git stash list --oneline -5` | |
| `git blame file` | `git log -L 40,80:file --oneline` | blame only the range |
| `git fetch && git log` | `git fetch -q && git log --oneline HEAD..@{u}` | only what is new upstream |
| `git add -A && git diff` | `git add -A && git diff --cached --stat` | confirm the staged set cheaply |

## gh (GitHub CLI)

| Verbose (avoid) | Lean (use) | Notes |
|---|---|---|
| `gh pr list` | `gh pr list --json number,title,headRefName --jq '.[] \| "\(.number) \(.title)"'` | pick only the fields you use |
| `gh issue list` | `gh issue list --json number,title,labels --limit 20 --jq '.[]'` | |
| `gh pr view 12` | `gh pr view 12 --json title,state,mergeable,statusCheckRollup --jq '{title,state,mergeable}'` | |
| `gh pr diff 12` | `gh pr diff 12 --name-only` then `-- path` | stat/name list first |
| `gh run view <id>` | `gh run view <id> --json status,conclusion --jq '.status+" "+.conclusion'` | |
| `gh run view <id> --log` | `gh run view <id> --log-failed` (or `--job <id> --log`) | failing steps only |
| `gh api repos/o/r/commits` | `gh api repos/o/r/commits --jq '.[0:5][] \| .sha[0:7]+" "+.commit.message'` | |
| `gh api ... --paginate` | add `--jq` filter *before* paginating large data | |
| `gh repo view` | `gh repo view -R o/r --json name,url,defaultBranchRef` | |

## grep / ripgrep

| Verbose (avoid) | Lean (use) | Notes |
|---|---|---|
| `grep -r "x" .` | `rg -n --no-heading -m 5 "x" src/ -g '!node_modules' -g '!.git'` | files+lines, capped |
| `rg "x"` | `rg -l "x"` | just the file list first |
| `rg "x"` | `rg -c "x"` | counts per file |
| unlimited matches | `rg -n "x" \| head -40` | hard cap on context |
| reading a file | `rg -n "^def \|^class " file.py` | outline before content |

## curl / HTTP

| Verbose (avoid) | Lean (use) | Notes |
|---|---|---|
| `curl URL` | `curl -fsSL -o /tmp/out.json URL && jq -c 'keys' /tmp/out.json` | save to disk, inspect the shape |
| `curl URL \| jq .` | `curl -fsSL URL \| jq -c '{id,status}'` | project only needed fields |
| fetch headers | `curl -fsSI URL` / `-w '%{http_code}' -o /dev/null -s URL` | status only |
| big HTML page | `curl -fsSL URL \| sed -e 's/<[^>]*>//g' \| tr -s '\n' \| head -80` | stripped text, capped |
| chained curls | `xargs -P 4 curl -fsS -o … < urls.txt` | one process, not N agent turns |

## pytest

| Verbose (avoid) | Lean (use) | Notes |
|---|---|---|
| `pytest` | `pytest -q` | dots + summary |
| `pytest` on failure | `pytest -q -x --tb=line` | stop at first failure, one line |
| full traceback | `--tb=short` / `--tb=line` | |
| rerun everything | `pytest -q --lf` | last failed only |
| slow suite | `pytest -q -k "test_name"` | target the test you touched |
| unknown slowness | `pytest -q --durations=5` | top 5 slowest |

## npm / pnpm / yarn

| Verbose (avoid) | Lean (use) | Notes |
|---|---|---|
| `npm install` | `npm ci --silent` (or `npm install --no-audit --no-fund --loglevel=error`) | warnings off |
| `npm test` | `npm test --silent -- --run` | silent script banner |
| `npm run build` | `npm run build --silent 2>&1 \| tail -n 30` | tail of the build log |
| `npm ls` | `npm ls --depth=0 --parseable` | top-level only |
| lockfile churn | `pnpm -s` / `yarn --silent` | |

## General file & directory triage

```bash
# Look before you read
wc -l path/to/file                 # size first
ls -lh dir/                        # sizes, one level
tree -L 2 -I 'node_modules|.git|dist|build|__pycache__'
git ls-files | head -100           # tracked files only
du -sh dir/* | sort -h | tail -10  # what is big

# Slice instead of dumping
sed -n '120,180p' file             # a known range
head -n 40 file                    # top
tail -n 50 app.log                 # bottom
head -c 4000 file                  # hard byte cap

# Summarize instead of printing
sort access.log | uniq -c | sort -rn | head -20     # top repeated lines
wc -l app.log                                       # count first
awk '/ERROR/ {c++} END {print c+0}' app.log         # count errors only
grep -n "Traceback" app.log | tail -3               # the last traceback line
```

## Logs & services

| Verbose (avoid) | Lean (use) |
|---|---|
| `journalctl -u svc` | `journalctl -u svc -n 50 --no-pager` |
| `docker logs container` | `docker logs --tail 100 container` |
| `docker compose logs` | `docker compose logs --tail 50 svc` |
| `systemctl status svc` | `systemctl is-active svc` (exit code only) |
| `kubectl logs pod` | `kubectl logs --tail=100 pod` / `--since=5m` |

---

## Saved output pattern (for anything unavoidably large)

```bash
./heavy-tool > /tmp/out.txt 2>&1; echo "exit=$? lines=$(wc -l < /tmp/out.txt)"
grep -n -m 10 -iE "error|fail|exception" /tmp/out.txt   # read only what matters
sed -n '1,30p' /tmp/out.txt                              # then a small head
```

The model reads the summary line and the handful of matching lines — not the 50,000-line
file. The file stays on disk if a later step needs a specific slice.
