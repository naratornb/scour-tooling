# Scour

Reclaim gigabytes of macOS disk space left behind by AI agents, without losing anything you cannot get back.

Claude desktop, Claude Code, Codex, Antigravity, Orca, Warp, Ollama, LM Studio and the MCP servers they spawn leave caches, staged updates, job scratch, VM images, transcripts and model blobs all over `~`. Scour finds them, tells you what each one is and how risky removing it is, lets you choose, shows you a review, and only then moves your choice into a quarantine folder you can restore from for 14 days.

Scour is a single Python 3 script with no dependencies. No AI agent is needed to run it. A thin skill lets Claude Code, Codex, Antigravity and other agents drive it, and a local Ollama model can help classify new folders.

## Install

```sh
git clone https://github.com/naratornb/scour-tooling ~/scour-tooling
ln -s ~/scour-tooling/bin/scour ~/.local/bin/scour   # or any directory on your PATH
scour --scan-only
```

Needs macOS and `python3` (the system one at `/usr/bin/python3` is enough).

## Every cleanup follows the same five steps

1. **Mega Checklist.** One table per tool. Every residue found, its size, a one-line brief, and a risk level:
   `none` rebuilt automatically · `low` re-download or minor state · `medium` some history, state or logins lost · `high` your work or credentials.
   Items that cannot be acted on are marked `info only`, `blocked: quit Claude first`, or `not restorable`.
2. **Select.** Type a bundle or ids: `none` (all none-risk), `low` (none and low), `all-ok` (everything actionable), `1,4,7-12`, `-3` to drop one, `q` to quit. Nothing is pre-selected.
3. **Review.** Only your selection, grouped by tool, with the quarantine destination, the total, the date it becomes purge-eligible, and a "you will lose" line on every high-risk item.
4. **Confirm.** Type `YES`. Anything else cancels. Items that run a command instead of moving files (Ollama models, Docker prune) need a second typed `IRREVERSIBLE`.
5. **Quarantine.** Each item is renamed into `~/.scour/runs/<run-id>/files/` on the same volume, so it is instant and nothing is copied. The run folder keeps the checklist you saw, your selection, a manifest, and every action lands in `~/.scour/audit.log`.

```
scour                 # the five steps
scour --dry-run       # print the moves, change nothing
scour --scan-only     # checklist only
scour --web           # also open the checklist as an HTML page with checkboxes
```

## Space comes back on its own after the grace period, and you can undo until then

The grace period defaults to 14 days. After your first real cleanup, Scour installs a launchd user agent that runs once a day and at login, deletes runs older than the grace period, writes the same audit lines, and posts a macOS notification saying how much it freed. Nothing younger than the grace period is ever touched by it.

```
scour runs                         # every run, age, size held, item statuses
scour restore <run-id> [ids|all]   # move items back to where they were
scour config                       # show the grace period and where it comes from
scour config retention-days 21     # change the grace period (minimum 1 day)
scour schedule status|on|off       # inspect, install or remove the daily auto-purge
scour purge                        # purge eligible runs now, after you type PURGE
scour purge --early                # offer younger runs too; refused unless the disk is under pressure (<10% or <20 GB free)
```

Set `SCOUR_NO_SCHEDULE=1` if you never want the agent installed. Manifests and checklists survive a purge so the audit trail stays complete.

## What Scour will never touch

Settings, credentials, skills, memory, `~/.claude.json`, Codex auth, Orca databases and vault, your skills library, SSH and GPG keys, and `~/.scour` itself. These are hard-coded exclusions, not catalog rows. Transcripts, session stores and Orca worktrees are listed as `info only` with the size, so you can decide by hand.

## Keep the list current: `scour refresh`

New agents appear every week. `scour refresh` walks the usual macOS data locations and lists folders the catalog does not know about, with sizes and a sample of their contents. From there, three ways to classify them:

- **Local AI, offline:** `scour refresh --classify ollama` sends the candidates to your local Ollama (`ollama pull qwen3:8b` is the recommended model; `SCOUR_OLLAMA_MODEL` and `SCOUR_OLLAMA_URL` override). Every answer is validated against the allowed values before you see it.
- **Cloud agent:** in Claude Code, Codex or Antigravity run `/scour refresh`. The agent follows `prompts/classify.md` and hands its proposals to `scour refresh --apply`.
- **By hand:** copy a line from `~/.scour/candidates.tsv` into `~/.scour/catalog.local.tsv`.

Whatever the source, you see a proposal table, pick which to apply, and type `YES`. Approved rows go to `~/.scour/catalog.local.tsv` (your file, survives updates), non-AI folders go to `~/.scour/ignore.tsv`, previous versions are backed up under `~/.scour/catalog-history/`, and each change is audited.

## Catalog format

`catalog.tsv` ships with the baseline. Tab-separated: `id, tool, path_glob, kind, risk, gate, brief, added`.

- `kind`: `trash` (offer to quarantine), `info` (list only), `cmd` (code-provided rows that run a command; not restorable).
- `gate`: `-`, `app:<Name>` (blocked while `/Applications/<Name>.app` runs), `proc:<name>` (blocked while a process with that exact name runs, e.g. the `claude` or `codex` CLI), `job-done`, `not-current-session`, `fda`, `docker`. Join several with `|`.
- `SCOUR_CATALOG=<file>` replaces the shipped catalog (the test uses this to stay inside a throwaway home); `SCOUR_HOME=<dir>` relocates `~/.scour`.
- Rows whose `path_glob` is `provider:<name>` are expanded by code: finished Claude Code job scratch, old transcripts, Orca worktrees with their git status, Ollama models, Docker reclaimable space.

## Use it from agents

The skill in `skills/scour/` follows the shared SKILL.md convention.

- Claude Code plugin: `claude plugin marketplace add naratornb/scour-tooling` then `claude plugin install scour@scour-tooling`.
- Any agent with a skills directory (Codex, Antigravity, Gemini CLI, Warp, Kiro, Cursor…): copy or symlink `skills/scour` into that agent's skills folder, or deploy it with your skills manager.
- Agents without skill support: point them at this README and the `scour` command.

## Test

```sh
./test.sh
```

Runs against a throwaway `$HOME`: gates, exclusions, symlink refusal, dry run, quarantine, restore, retention, early-purge refusal, backdated purge, refresh candidates and proposal validation.

## License

MIT.
