# Loop Engineering — single-repo starter kit

A drop-in, minimal port of the [LLM Wiki Loop Engineering
pattern](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
for a single working repository. **60 lines beats 600 lines.**

## What this kit is

Five files that give any repo:

1. **`AGENTS.md`** — schema telling AI agents (Copilot, Claude, Cursor,
   etc.) how to interact with this codebase: 3 loops (session start /
   session end / decision capture), each with a Stop clause, plus a
   will-NEVER list.
2. **`docs/decisions/`** — Architecture Decision Records (Michael
   Nygard format) with template, README, and a meta-ADR bootstrapping
   the practice.
3. **`.githooks/post-commit`** — mechanical session-log hook: files a
   note per notable commit into `.wiki/sessions/` (gitignored).
4. **`.github/workflows/adr-evaluator.yml.example`** — optional
   different-model second-opinion evaluator that posts advisory
   comments on ADR pull requests.
5. **`install.sh`** — idempotent installer that wires all of the above
   into your repo. Refuses to overwrite existing files.

## Why it exists

If you've felt any of these pains, this kit is for you:

- New engineers keep asking "why did we choose X?" and getting different
  answers.
- Architectural decisions live in Slack threads or nobody's memory.
- AI agents (Copilot, Claude Code, etc.) re-derive the same wrong
  approach across sessions because they have no cross-session memory.
- Every "important" doc grows into a 40-page design doc that nobody
  reads.

## What it isn't

- **Not a full LLM wiki.** No cron-heavy hygiene loops, no adversarial
  auditor, no monthly retro pipeline. See [[porting-loop-engineering-to-teams]]
  for the full-vault reference; this kit ships the minimum viable slice.
- **Not opinionated about your CI or your model provider.** The
  evaluator is a `.example` file until you edit and rename it.
- **Not load-bearing.** Every file has a retract path. Delete it and
  your repo still works.

## Prerequisites

- `git` (any recent version)
- `bash` (macOS / Linux / WSL)
- GitHub / GitHub Actions **only** if you want the ADR evaluator

## Install

From the root of the repo you want to instrument:

```bash
# Option A: clone or vendor this starter kit, then run installer
git clone https://github.com/<you>/notes-md.git /tmp/notes-md
bash /tmp/notes-md/templates/starter-kit-single-repo/install.sh

# Option B: copy the starter-kit dir into your repo and run install.sh
```

The installer:

- copies `AGENTS.md` **only if** you don't already have one
- copies `docs/decisions/` (README, template, meta-ADR)
- installs `.githooks/post-commit` and wires `git config core.hooksPath .githooks`
- creates `.wiki/sessions/` and appends `.wiki/` to `.gitignore`
- copies the evaluator workflow as `.example` (does NOT auto-activate)

## What gets added to your repo

```
your-repo/
├── AGENTS.md                                         ← agent schema
├── .gitignore                                        ← .wiki/ appended
├── .githooks/
│   └── post-commit                                   ← Loop 2 mechanical
├── .github/
│   └── workflows/
│       └── adr-evaluator.yml.example                 ← Loop 4 (optional)
├── docs/
│   └── decisions/
│       ├── README.md                                 ← ADR workflow
│       ├── _template.md                              ← copy for new ADRs
│       └── 0000-we-will-use-adrs.md                  ← bootstrap ADR
└── .wiki/                                            ← gitignored
    └── sessions/                                     ← auto-populated
```

## Next steps after install

1. Open `AGENTS.md` and fill in every `<TODO>` (project name, stack,
   forbidden files, etc.). This takes ~10 minutes and matters — agents
   read this file first every session.
2. Read `docs/decisions/README.md`. Decide with your team when an ADR
   is warranted.
3. Make a real commit. Watch `.wiki/sessions/YYYY-MM-DD-<sha>-<slug>.md`
   appear. That's Loop 2's mechanical half.
4. Fill in the `## Notes` section of that session log **before you
   context-switch**. That's Loop 2's judgment half. See `AGENTS.md`.
5. (Optional) Activate the evaluator:
   - `mv .github/workflows/adr-evaluator.yml.example .github/workflows/adr-evaluator.yml`
   - Edit the "Call evaluator" step for your model provider (Anthropic,
     OpenAI, local Ollama…).
   - Add `EVALUATOR_API_KEY` as a repository secret.

## The three loops (summary)

Full spec is in the installed `AGENTS.md`. One-liner form:

| Loop | Trigger | Action | Stop |
|---|---|---|---|
| 1 · Session start | Agent starts work | Read `AGENTS.md` + last 3 files in `.wiki/sessions/` + relevant ADRs | Once agent restates the current architectural constraints |
| 2 · Session end | `post-commit` hook (mechanical) + before context switch (judgment) | Auto-file a session note; human/agent fills in "why this mattered" | When a session note has a filled-in `## Notes` section or is >30d old (harvest) |
| 3 · Decision capture | About to make a hard-to-reverse choice | Draft an ADR from `docs/decisions/_template.md`, PR it | On merge with `Status: Accepted` |
| 4 · Evaluator (opt.) | ADR PR opened OR weekly cron | Different-model reviewer posts advisory comment | Always advisory — humans decide |

## Retract path

If this experiment doesn't earn its keep:

```bash
rm -rf docs/decisions .githooks/post-commit \
       .github/workflows/adr-evaluator.yml* \
       .wiki
git config --unset core.hooksPath
# Optionally: remove ".wiki/" line from .gitignore
# If AGENTS.md was added by installer (not merged with an existing one):
rm AGENTS.md
git add -A && git commit -m "revert: remove Loop Engineering starter kit"
```

That's it. No lingering state.

## References

- [Karpathy's LLM Wiki gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- [Michael Nygard on ADRs (2011)](https://cognitect.com/blog/2011/11/15/documenting-architecture-decisions)
- [Anthropic — Getting started with loops (blog)](https://claude.com/blog/getting-started-with-loops)
- `../../concepts/porting-loop-engineering-to-teams.md` — the design
  doc this kit implements
- `../../concepts/loop-engineering.md` — the full framework distilled
  from the IEEE paper
