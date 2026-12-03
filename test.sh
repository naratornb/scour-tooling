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

echo "ALL OK  (fixtures left in $HOME; safe to delete)"
