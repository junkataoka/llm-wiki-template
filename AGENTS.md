---
title: "AGENTS"
description: "Schema and loops for the LLM Wiki — read first, every session."
author: your-name
tags:
  - meta
  - schema
created: "2026-07-01T00:00"
updated: "2026-12-18T16:00"
---

> Read this file first. It is the whole schema (v2, 2026-10-27).
> Pattern: [Karpathy's LLM Wiki](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f).

## Purpose

This repo is the **single source of truth for notes** — human notes and
agent-distilled knowledge — and it **evolves itself**: agents write as they
work, a weekly job reports what needs attention, a monthly job proposes
improvements as a PR that the human merges or closes.

## Layout

| dir | layer | who writes |
|---|---|---|
| `meetings/ worknotes/ papers/ journal/ daily/ attachments/ data/` | raw | human (+ `fetch_meetings_workiq.sh`) |
| `sessions/` | wiki | agents — one curated note per substantive session |
| `projects/<repo>.md` | wiki | `refresh_project_page.sh` (auto) + agents |
| `concepts/<topic>.md` | wiki | agents — patterns promoted from ≥3 sessions |
| `retro/YYYY/MM.md` | wiki | monthly Evolve PR |
| `.inbox/report.md` | generated | `wiki_maintain.sh` (overwritten weekly) |
| `templates/` `.scripts/` `.githooks/` `.github/` | machinery | human-reviewed commits only |

## Conventions

- **Frontmatter** on every note: `title`, `description`, `author`, `tags` (first
  tag = type: `session|project|concept|retro|…`), `created`, `updated`
  (`"YYYY-MM-DDTHH:MM"`). Optional: `repo`, `agent`, `session_id`, `related`,
  `status: draft|active|archived`. Double-quote string scalars; enums unquoted.
- **Links**: Obsidian wikilinks `[[sessions/2026-10-27-foo]]`. Every wiki note
  links to ≥1 other note.
- **Names**: `sessions/YYYY-MM-DD-<kebab>.md`, `concepts/<kebab>.md`,
  `projects/<repo-basename>.md`.
- `sessions/` is a **curated** log (Decisions, Learnings, Gotchas) — not a
  transcript. Autosaves carry the marker `Curate or delete as needed`.

## Loops

Each loop has a Trigger and a Stop. Add none without both.

| # | loop | trigger | does | stop |
|---|---|---|---|---|
| 1 | Retrieve | Copilot `sessionStart` hook | inject this pointer, matching `projects/<repo>.md`, related notes, prior sessions, alarms, report summary | one pass per session |
| 2 | Distill | `sessionEnd` hook (autosave) · agent at `preCompact` / user "save this session as `<slug>`" | `autosave_copilot_session.sh`; `save_session.sh <slug>` for the curated note | match by `session_id`; skip identical content, update uncurated notes, link changed content to a curated parent with `continues:` |
| 3 | Project refresh | git `post-commit` in any repo · `sessionEnd` | `refresh_project_page.sh` regenerates Stack/Log of `projects/<repo>.md` | one page per commit |
| 4 | Nightly sync | launchd `wiki-nightly` 23:30 (runs on wake if missed) | `daily_digest.sh` → `sessions/<date>-daily-digest.md`; `wiki_autocommit.sh` recovers missing notes before committing and pushing content dirs | one pass over pending IDs, one commit/push per night |
| 5 | Weekly maintain | launchd `wiki-weekly` Sun 03:00 · user "wiki report" | `wiki_curate.sh --limit 15` (LLM-curate newest autosaves, archive uncurated >30d, harvest Corrections → project-page Standing rules), `wiki_autofix.sh` (fix report items unattended: re-run failed jobs, add frontmatter, retarget/unlink broken links, drop duplicate autosaves, index orphan concepts, LLM-promote ≤2 concept candidates; one `[autofix]` commit — revert to undo), then `wiki_maintain.sh` → `.inbox/report.md`: loop alarms, lint, concept candidates, orphans, curation backlog, agent reach diff, raw intake, autofix trust. Every curate/autofix action is gated by `.scripts/autofix_policy.yml` (see **Governance**) | ≤15+2 LLM calls; ≤3 fix passes; one report per run (overwritten) |
| 6 | Monthly evolve | GitHub Actions `wiki-evolve` 2nd 04:00 UTC (gh-aw) | one **draft PR**: `retro/YYYY/MM.md`, 0–2 concept promotions, optional small AGENTS.md edit | `max: 1` PR; noop if <3 new notes; human merges = GO |

All local jobs run through `wiki_heartbeat.sh`; a failed or stale job shows up
in the sessionStart context and in the report (§1 Loop alarms).

## Governance (the wiki's SRE layer)

The scripts are agents operating a production system (this vault); they follow
[[concepts/authority-tiers]] and [[concepts/action-contract]].

- **Contracts** — `.scripts/autofix_policy.yml`: every unattended action has a tier
  (T0 off · T1 propose · T2 act+notify · T3 act, audit), scope, `max_per_run`,
  optional `min_confidence`; plus `deny_paths` (raw folders, machinery) and
  headroom-block protection. Promote a tier only by a reviewed commit to that file.
- **Why Trace** — `.inbox/decisions.jsonl`: one line per decision (action, target,
  tier, mode, outcome applied|proposed|blocked|skipped, why, confidence).
  Kept out of `[autofix]` commits so `git revert` stays clean; synced nightly.
- **Hands-off** — the only human signal is `git revert` of an `[autofix]` commit.
  Actions reverted more than `demotion.max_revert_rate` drop one tier automatically
  (`.inbox/tier_overrides.json`) and restore after `cooloff_days`. Report §8 is
  informational (mode, revert rate, demotions, held-back proposals) — no action needed.
- **Optional levers** — `.inbox/MODE` = `act` (default) · `suggest` · `off`;
  `wiki_autofix.sh --approve <action>` applies held-back proposals once.
- **Test** — agents run `.scripts/test_autofix.sh` (fixture wiki, stub LLM) before
  committing any change to `.scripts/`; CI `autofix-test` re-runs it on push.

## Agent rules

- Before non-trivial work: read the injected context; `grep -rli <kw> sessions concepts projects`.
- When you find or verify a build / run / test command for a repo, add it to
  `## Run / verify` in `projects/<repo>.md` (exact command + what it checks + date).
- After substantive work: `save_session.sh <slug>`, fill Decisions/Learnings/Corrections,
  link related notes. Promote a theme to `concepts/` (`create_concept.sh <slug>`)
  when it recurs in ≥3 sessions.
- Report items are fixed unattended by `wiki_autofix.sh`; fix the rest **at the source** (note frontmatter, links); never edit
  `.inbox/report.md` — it is regenerated.
- Schema changes (this file, scripts, hooks, workflows) are proposed, not
  silently applied: a human-reviewed commit or the Evolve PR.
- Never commit secrets. Never delete raw folders. Never edit inside
  `<!-- headroom:* -->` markers.

## Scripts (`.scripts/`)

| script | role |
|---|---|
| `hook_session_start.sh` / `hook_session_end.sh` / `hook_pre_compact.sh` | Copilot hooks (`~/.copilot/hooks/llm-wiki.json`) |
| `autosave_copilot_session.sh` / `save_session.sh` | Loop 2 |
| `refresh_project_page.sh` | Loop 3 (via `.githooks/post-commit`, `install_hooks.sh [--global]`) |
| `daily_digest.sh` / `wiki_autocommit.sh [--dry-run]` | Loop 4 |
| `catchup_sessions.py` | Loop 4: retry missing notes for hook-registered sessions idle for at least one hour; keep failures for the next sync |
| `wiki_curate.sh [--limit N] [--dry-run] [--only <note>]` | Loop 5 — LLM curation + archive (`status: archived`), confidence-gated |
| `wiki_maintain.sh [--print]` | Loop 5 |
| `wiki_autofix.sh [--dry-run] [--no-llm] [--no-commit] [--approve a,b]` | Loop 5 — unattended fixes for report items, tier-gated |
| `autofix_gov.py` + `autofix_policy.yml` | Governance: gate/log (`decide`), `demote`, `telemetry` (report §8) |
| `test_autofix.sh [--keep]` | fixture test for governance (CI `autofix-test`) |
| `create_concept.sh <slug>` | concept scaffold |
| `wiki_heartbeat.sh check` | job health |
| `install_schedules.sh --install\|--status` | the only local scheduler (launchd) |
| `fetch_meetings_workiq.sh` | pull meeting notes via WorkIQ (manual) |
| `setup.sh [--global-git-hooks]` | one-shot install on a new Mac (hooks, git hooks, schedules, template author) |
| `install_global_hooks.sh [--uninstall]` | writes `~/.copilot/hooks/llm-wiki.json` |
| `export_template.sh <dest>` | shareable copy: machinery only, no notes, owner name scrubbed, + `SETUP.md` |

Per-user values default to `$(id -un)`; override with `WIKI_AUTHOR` (frontmatter
author), `WIKI_GH_USER` (push account), `WIKI_LABEL_USER` (launchd label).
