#!/bin/bash
# Self-check for Scour against a throwaway $HOME. Exits non-zero on the first failed assertion.
set -u
REPO="$(cd "$(dirname "$0")" && pwd)"
export HOME="$(mktemp -d /tmp/scour-test-XXXX)"
export SCOUR_HOME="$HOME/.scour"
S="$REPO/bin/scour"
PY="${PYTHON:-python3}"
# The shipped catalog has one row outside $HOME (/private/tmp/claude-*). Test with a copy that only touches the fake home.
export SCOUR_CATALOG="$HOME/catalog.tsv"
grep -v '^claude-code\.scratchpads' "$REPO/catalog.tsv" > "$SCOUR_CATALOG"
fail() { echo "FAIL: $*"; exit 1; }
pass() { echo "ok   $*"; }
plant() { mkdir -p "$(dirname "$1")"; dd if=/dev/zero of="$1" bs=1024 count="${2:-1024}" status=none; }

# --- fixtures -----------------------------------------------------------
plant "$HOME/.claude/plugins/marketplaces/m/big.bin" 1024          # risk none
plant "$HOME/.claude/downloads/old.tgz" 1024                       # risk none
plant "$HOME/.claude/file-history/snap.bin" 1024                   # risk medium
plant "$HOME/.claude/jobs/done1/tmp/repo/x.bin" 1024; echo '{"state":"done"}' > "$HOME/.claude/jobs/done1/state.json"
plant "$HOME/.claude/jobs/live1/tmp/repo/x.bin" 1024; echo '{"state":"blocked"}' > "$HOME/.claude/jobs/live1/state.json"
plant "$HOME/.claude/skills/mine/SKILL.md" 1                       # hard exclusion
ln -s "$HOME/.claude/skills" "$HOME/.claude/telemetry"              # symlink planted at a catalog path
plant "$HOME/.cache/uv/archive/a.bin" 1024                         # risk none

# --- help lists every command ----------------------------------------------
H="$("$PY" "$S" -h)"
for c in clean runs restore purge refresh config schedule; do echo "$H" | grep -q "scour $c\|^  $c\|{.*$c.*}" || fail "scour -h does not mention '$c'"; done
"$PY" "$S" --help | grep -q "quick reference" || fail "scour --help lacks the quick reference"
pass "help: all 7 commands listed"

# --- scan ---------------------------------------------------------------
OUT="$("$PY" "$S" --scan-only 2>/dev/null)"
echo "$OUT" | grep -q "jobs/done1/tmp" || fail "done job tmp not listed"
echo "$OUT" | grep -A1 "jobs/live1/tmp" | grep -q "blocked: job state is 'blocked'" || fail "live job tmp not blocked"
echo "$OUT" | grep -q "\.claude/skills" && fail "hard-excluded path listed"
echo "$OUT" | grep -A1 "telemetry" | grep -q "blocked: is a symlink" || fail "symlink not blocked"
pass "scan: gates, exclusions, symlink"

# --- selection rejects blocked / info -----------------------------------
echo "$OUT" | grep -q "MEGA CHECKLIST" || fail "no checklist header"
LIVE_N=$(echo "$OUT" | grep "jobs/live1/tmp" | awk '{print $1}')
printf '%s\nq\n' "$LIVE_N" | "$PY" "$S" 2>/dev/null | grep -q "is blocked" || fail "selecting a blocked item was accepted"
pass "select: blocked item refused"

# --- dry run moves nothing ----------------------------------------------
printf 'none\nYES\n' | "$PY" "$S" --dry-run 2>/dev/null | grep -q "\[dry-run\] move" || fail "dry-run printed no moves"
[ -f "$HOME/.claude/downloads/old.tgz" ] || fail "dry-run moved a file"
[ -d "$SCOUR_HOME/runs" ] && fail "dry-run created a run"
pass "dry-run: no side effects"

# --- real run: bundle none ----------------------------------------------
printf 'none\nYES\n' | "$PY" "$S" >/dev/null 2>&1 || fail "clean exited non-zero"
RUN=$(ls "$SCOUR_HOME/runs" | head -1); [ -n "$RUN" ] || fail "no run dir"
[ -f "$HOME/.claude/downloads/old.tgz" ] && fail "none-risk file still in place"
[ -f "$HOME/.claude/file-history/snap.bin" ] || fail "medium-risk file was moved by bundle none"
[ -f "$HOME/.claude/jobs/done1/tmp/repo/x.bin" ] || fail "medium-risk job tmp moved by bundle none"
ls "$SCOUR_HOME/runs/$RUN/files/Claude_Code/" | grep -q downloads || fail "downloads not in quarantine"
ls "$SCOUR_HOME/runs/$RUN/files/Shared_caches/" | grep -q uv || fail "uv not in quarantine"
N_Q=$(grep -c "quarantined$" "$SCOUR_HOME/runs/$RUN/manifest.tsv"); [ "$N_Q" = 3 ] || fail "expected 3 manifest rows, got $N_Q"
N_A=$(grep -c "quarantine" "$SCOUR_HOME/audit.log"); [ "$N_A" = 3 ] || fail "expected 3 audit lines, got $N_A"
[ -s "$SCOUR_HOME/runs/$RUN/checklist.txt" ] || fail "checklist.txt missing"
grep -q "confirmation: YES" "$SCOUR_HOME/runs/$RUN/selection.txt" || fail "selection.txt missing confirmation"
pass "clean: 3 none-risk items quarantined, manifest + audit + checklist written"

# --- purge refused while young, early refused without pressure ----------
printf 'all\nPURGE\n' | "$PY" "$S" purge 2>/dev/null | grep -q "Nothing eligible" || fail "young run offered for purge"
"$PY" "$S" purge --early </dev/null 2>/dev/null | grep -q "refused" || fail "early purge not refused without disk pressure"
pass "purge: retention and early-purge guards"

# --- restore --------------------------------------------------------------
"$PY" "$S" restore "$RUN" all >/dev/null 2>&1 || fail "restore exited non-zero"
[ -f "$HOME/.claude/downloads/old.tgz" ] || fail "restore did not bring downloads back"
[ -f "$HOME/.cache/uv/archive/a.bin" ] || fail "restore did not bring uv back"
grep -c "restored$" "$SCOUR_HOME/runs/$RUN/manifest.tsv" | grep -q "^3$" || fail "manifest rows not marked restored"
pass "restore: all 3 back, manifest updated"

# --- purge of a backdated run -------------------------------------------
printf 'none\nYES\n' | "$PY" "$S" >/dev/null 2>&1
RUN2=$(ls "$SCOUR_HOME/runs" | grep -v "^$RUN$" | head -1)
OLD="$(date -v-15d +%Y%m%d-%H%M 2>/dev/null || date -d '15 days ago' +%Y%m%d-%H%M)"
mv "$SCOUR_HOME/runs/$RUN2" "$SCOUR_HOME/runs/$OLD"
printf 'all\nPURGE\n' | "$PY" "$S" purge 2>/dev/null | grep -q "purged $OLD" || fail "backdated run not purged"
[ -d "$SCOUR_HOME/runs/$OLD/files" ] && fail "files dir survived purge"
grep -q "purged$" "$SCOUR_HOME/runs/$OLD/manifest.tsv" || fail "manifest not marked purged"
grep -q "	purge	" "$SCOUR_HOME/audit.log" || fail "purge not audited"
pass "purge: backdated run deleted, manifest kept"

# --- refresh candidates ---------------------------------------------------
plant "$HOME/.config/unknowntool/blob.bin" 61440                    # 60 MB, no hint
plant "$HOME/.config/newagent-ai/x.bin" 1                           # tiny, hint
plant "$HOME/.config/boring/x.bin" 61440
mkdir -p "$SCOUR_HOME"; printf '# path_glob\treason\tadded\n~/.config/boring\tnot ai\t2026-01-01 test\n' > "$SCOUR_HOME/ignore.tsv"
R="$("$PY" "$S" refresh 2>/dev/null)"
echo "$R" | grep -q "unknowntool" || fail "60 MB uncatalogued dir not a candidate"
echo "$R" | grep -q "newagent-ai" || fail "hint-named tiny dir not a candidate"
echo "$R" | grep -q "boring" && fail "ignored dir listed as candidate"
pass "refresh: size rule, hint rule, ignore list"

# --- refresh apply: validation + write ------------------------------------
cat > "$HOME/props.json" <<EOF
[{"path":"~/.config/newagent-ai","decision":"row","tool":"NewAgent","kind":"trash","risk":"none","gate":"app:Nope","brief":"NewAgent cache","reason":"name"},
 {"path":"~/.config/unknowntool","decision":"ignore","reason":"not AI"},
 {"path":"~/.claude/skills","decision":"row","tool":"Claude Code","kind":"trash","risk":"none","brief":"should be refused"},
 {"path":"~/.config/x","decision":"row","tool":"X","kind":"cmd","risk":"none","brief":"cmd not allowed"}]
EOF
A="$(printf 'all\nYES\n' | "$PY" "$S" refresh --apply "$HOME/props.json" --origin test 2>/dev/null)"
echo "$A" | grep -q "?review.*skills" || fail "protected path proposal not downgraded to review"
echo "$A" | grep -q "?review.*config/x" || fail "cmd kind proposal not downgraded to review"
grep -q "newagent-ai	trash	none	-	NewAgent cache" "$SCOUR_HOME/catalog.local.tsv" || fail "row not written or bogus app gate kept"
grep -q "unknowntool" "$SCOUR_HOME/ignore.tsv" || fail "ignore not written"
ls "$SCOUR_HOME/catalog-history" | grep -q . || fail "no catalog-history backup"
grep -q "catalog-add" "$SCOUR_HOME/audit.log" || fail "catalog change not audited"
"$PY" "$S" --scan-only 2>/dev/null | grep -q "newagent-ai" || fail "new local row not scanned"
pass "refresh apply: validation, local catalog, ignore, backup, audit, rescan"

# --- config: grace period -------------------------------------------------
export SCOUR_LAUNCH_AGENTS_DIR="$HOME/LaunchAgents"
"$PY" "$S" config | grep -q "retention_days 14 (default)" || fail "default retention not 14"
"$PY" "$S" config retention-days 0 >/dev/null 2>&1 && fail "retention-days 0 accepted"
"$PY" "$S" config retention-days 3 >/dev/null || fail "config set failed"
"$PY" "$S" config | grep -q "retention_days 3 (" || fail "retention not read from config file"
SCOUR_RETENTION_DAYS=30 "$PY" "$S" config | grep -q "retention_days 30 (env" || fail "env override ignored"
grep -q "config-set" "$SCOUR_HOME/audit.log" || fail "config change not audited"
pass "config: default 14, set, reject 0, env override, audit"

# --- purge --auto: non-interactive, honours the configured grace period ----
plant "$HOME/.claude/downloads/a.tgz" 1024
printf 'none\nYES\n' | SCOUR_NO_SCHEDULE=1 "$PY" "$S" >/dev/null 2>&1 || fail "clean (to be old) failed"
OLD4="$(date -v-4d +%Y%m%d-%H%M)"; mv "$SCOUR_HOME/runs/$(ls -t "$SCOUR_HOME/runs" | head -1)" "$SCOUR_HOME/runs/$OLD4"
plant "$HOME/.cache/uv/b.bin" 1024
printf 'none\nYES\n' | SCOUR_NO_SCHEDULE=1 "$PY" "$S" >/dev/null 2>&1 || fail "clean (to be young) failed"
OLD2="$(date -v-2d +%Y%m%d-%H%M)"; mv "$SCOUR_HOME/runs/$(ls -t "$SCOUR_HOME/runs" | head -1)" "$SCOUR_HOME/runs/$OLD2"
[ -e "$SCOUR_LAUNCH_AGENTS_DIR/dev.scour.autopurge.plist" ] && fail "plist written despite SCOUR_NO_SCHEDULE"
"$PY" "$S" purge --auto </dev/null 2>/dev/null | grep -q "purged $OLD4" || fail "auto purge did not purge the 4-day run"
[ -d "$SCOUR_HOME/runs/$OLD4/files" ] && fail "4-day files survived auto purge"
[ -d "$SCOUR_HOME/runs/$OLD2/files" ] || fail "2-day run purged inside the grace period"
grep -q "purged$" "$SCOUR_HOME/runs/$OLD4/manifest.tsv" || fail "auto purge did not mark manifest"
pass "purge --auto: no prompts, 4-day run purged, 2-day run kept (grace 3)"

# --- schedule: installed by first real clean, status, off -----------------
plant "$HOME/.claude/downloads/c.tgz" 1024
printf 'none\nYES\n' | "$PY" "$S" 2>/dev/null | grep -q "Auto-purge scheduled" || fail "first real clean did not schedule auto-purge"
PL="$SCOUR_LAUNCH_AGENTS_DIR/dev.scour.autopurge.plist"
[ -f "$PL" ] || fail "plist not written"
grep -q "<string>purge</string><string>--auto</string>" "$PL" || fail "plist lacks purge --auto"
grep -q "bin/scour" "$PL" || fail "plist lacks script path"
grep -q "<key>StartInterval</key><integer>86400</integer>" "$PL" || fail "plist lacks daily interval"
"$PY" "$S" schedule status | grep -q "auto-purge: installed" || fail "schedule status wrong"
"$PY" "$S" schedule off >/dev/null; [ -e "$PL" ] && fail "schedule off left plist"
grep -q "schedule-off" "$SCOUR_HOME/audit.log" || fail "schedule off not audited"
"$PY" "$S" schedule status | grep -q "not installed" || fail "status after off wrong"
pass "schedule: auto-installed on first real clean, plist content, status, off"

echo "ALL OK  (fixtures left in $HOME; safe to delete)"
