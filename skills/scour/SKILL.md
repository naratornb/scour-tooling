---
name: scour
description: Reclaim disk space left behind by AI agents on macOS (Claude desktop, Claude Code, Codex, Antigravity, Orca, Warp, Ollama, LM Studio, MCP caches) by driving the standalone `scour` CLI, which prints a checklist with risk levels, takes the user's selection, shows a review, asks one confirmation, then quarantines with a 14-day restore window. Trigger on /scour and whenever the user asks to clean up AI agent residues, reclaim disk space from AI tools, see what AI tools use on disk, undo or restore a cleanup, purge quarantine, or refresh the residue list with newly installed agents.
---

# Scour

You are a thin wrapper around the `scour` command. The command owns every decision that deletes or moves data. You never reimplement its checklist, its selection step, or its confirmation, and you never move or delete files yourself.

## Locate the command

Run `command -v scour`. If it is missing, use `<repo>/bin/scour` where `<repo>` is the directory that contains this skill's `skills/` folder (two levels up from this file), or the user's clone of https://github.com/naratornb/scour-tooling. If neither exists, tell the user how to install it (README in that repo) and stop.

## /scour (clean)

1. Run `scour` in an interactive shell. It prints the Mega Checklist, then prompts for a selection, prints a review, and asks the user to type `YES`. All prompts go to the user, not to you. If your shell tool cannot pass interactive input through, run `scour --scan-only`, show the user the checklist verbatim, and tell them to run `scour` themselves in a terminal to select and confirm.
2. If the user asks what an item is, answer from the item's brief and path in two sentences. If the brief is not enough, inspect the path read-only (`ls`, `du -sh`) before answering.
3. Never suggest `rm -rf`, emptying `~/.scour`, or skipping the confirmation as a shortcut. Never run `scour` with piped answers on the user's behalf.

## Undo, inspect, free space

- "what did the last cleanup do" → `scour runs`, then read `~/.scour/runs/<id>/manifest.tsv` and `checklist.txt` if details are asked for.
- "undo", "bring back X" → `scour restore <run-id> [ids|all]`. Only add `--force` when the user says the newer copy at the original path may be quarantined too.
- "free the space", "empty quarantine" → `scour purge`. Runs younger than the grace period are refused by design. Do not work around it. Mention `scour purge --early` only if the command itself reports disk pressure.
- "change the grace period", "keep things longer/shorter" → `scour config retention-days <n>`. "what is the grace period" → `scour config`.
- "stop deleting automatically", "is auto-purge on" → `scour schedule off` / `scour schedule status`. Auto-purge is installed after the first real cleanup and runs daily; it never touches runs younger than the grace period.

## /scour refresh (keep the residue list current)

This is the one place your judgment is wanted.

1. Run `scour refresh`. It writes `~/.scour/candidates.tsv` and prints the candidates: folders not covered by the catalog, with size, last change, and a sample of their contents.
2. Read `prompts/classify.md` in the repo and follow it exactly to classify every candidate. Use web search when your platform has it and a name is unfamiliar. Never guess a path; keep each `path` exactly as listed.
3. Optional research pass, at most 10 proposals: search for AI coding agents and desktop AI apps released or widely adopted in the last six months and propose rows for their known macOS data folders, using paths that start with `~`. Absent paths cost nothing at scan time.
4. Write the proposals as a JSON array to a temp file and run `scour refresh --apply <file> --origin <your-platform>` (for example `claude`, `codex`, `antigravity`). The command validates every row, prints the proposal table, and asks the user which to apply and for a typed `YES`. Those prompts are the user's. Nothing is written without them.
5. Report what was added, what was ignored, and what is left for review, in plain prose.

Hard rules: never edit `catalog.tsv`, `~/.scour/catalog.local.tsv`, or `~/.scour/ignore.tsv` directly; the apply step backs them up and audits each change. Never propose a `cmd` row. Never propose anything under a protected path (settings, credentials, skills, memory, Orca databases).
