#!/usr/bin/env bash
# test-scripts.sh: smoke tests for the tt-common status and continue-mode
# scripts, run against tools/fixtures/demo in a throwaway git repo. Needs bash,
# awk and git only. Prints one line per check and a count; exit 1 on failure.
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
core="$root/plugins/core/skills"; eng="$root/plugins/engineering/skills"
S="$core/tt-common/scripts"
F="$root/tools/fixtures/demo"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
# Keep the tests' stage-completion events out of the real ledger.
export TT_EVENTS_HOME="$T/events"
# Register the plugins the way their SessionStart hooks do, in a pointer folder of
# our own: skills in one plugin reach tt-common and each other through it.
export TT_PLUGINS_HOME="$T/tt-plugins"
# Keep the LLM connections out of the real home too.
export TT_LLMS_HOME="$T/llms"
export CLAUDE_CODE_USE_BEDROCK=0 # first-party model ids, whatever this machine's environment or settings.json says
for p in core engineering design qa production; do
	CLAUDE_PLUGIN_ROOT="$root/plugins/$p" bash "$root/plugins/$p/hooks/register.sh" "$p"
done
pass=0; fail=0

ok() { pass=$((pass + 1)); echo "ok    $1"; }
bad() { fail=$((fail + 1)); echo "FAIL  $1"; [ -n "${2:-}" ] && printf '      %s\n' "$2"; }
# expect <name> <exit code> <command...>: the command exits with the code
expect() { local n=$1 want=$2; shift 2; "$@" >"$T/out" 2>&1; local rc=$?; [ "$rc" = "$want" ] && ok "$n" || bad "$n" "exit $rc, wanted $want: $(head -c 300 "$T/out")"; }
# has <name> <file> <fixed string>: the file contains the string
has() { grep -qF -- "$3" "$2" && ok "$1" || bad "$1" "missing: $3"; }
hasnt() { grep -qF -- "$3" "$2" && bad "$1" "unexpected: $3" || ok "$1"; }

# A repo the fixture breakdown points at.
mkdir -p "$T/repo/src"
(cd "$T/repo" && git init -q -b feature/demo && git config core.autocrlf false && echo 'exit 0' >build.sh &&
	printf 'echo hi\n# DEBUG\n' >src/store.sh && echo 'echo hello' >src/greet.sh && git add . &&
	git -c user.email=t@t -c user.name=t commit -qm init)
for f in "$F"/*.md; do sed "s#REPO#$T/repo#g" "$f" >"$T/$(basename "$f")"; done
BD="$T/Demo - Task Breakdown.md"; ST="$T/Demo - Task Status.md"

echo "# status-set.sh"
expect "start a task" 0 bash "$S/status-set.sh" "$ST" T01 "In Progress"
has "task row set" "$ST" "| T01 | Add the settings store | Agent | WU1 | — | In Progress |"
has "unit follows the task" "$ST" "| WU1 | Save settings | T01, T02 | Agent | In Progress |"
has "header State" "$ST" "- State: In Progress"
has "Resume Here next action" "$ST" "4. Next action: T01 — Add the settings store (Agent)."
expect "block with a note" 0 bash "$S/status-set.sh" "$ST" T01 Blocked --note "D1: format"
has "Blocking Decisions" "$ST" "- Blocking Decisions: T01 (D1: format)"
has "unit Blocked" "$ST" "| WU1 | Save settings | T01, T02 | Agent | Blocked |"
expect "task Done only through its unit" 2 bash "$S/status-set.sh" "$ST" T01 Done
expect "unknown ID" 2 bash "$S/status-set.sh" "$ST" T99 Todo
expect "unknown status" 2 bash "$S/status-set.sh" "$ST" T01 Finished
hasnt "no report lines in the document" "$ST" " -> "

echo "# status-log.sh"
cat >"$T/T01.md" <<'EOF'
# Result: T01 — Add the settings store

- Task status: implemented

## Files Modified
- new `src/store.sh`: the store

## Summary
Wrote the store.

## To validate
1. Run `bash build.sh` → expect exit 0.

## Follow-up Concerns
none

## Risks
- The store format isn't versioned.

## Improvements
### Version it
- Description: Add a version field.
- Benefits: Safer upgrades.
- Risks/Tradeoffs: One more field.
- Why High Impact: Every unit reads it.

## Critical Decision
none
EOF
expect "apply a result" 0 bash "$S/status-log.sh" "$ST" "$T/T01.md"
has "Step Log entry" "$ST" "## T01 — Add the settings store"
has "validation deferred to the unit" "$ST" "- Validation: Deferred to WU1"
has "task Implemented" "$ST" "| T01 | Add the settings store | Agent | WU1 | — | Implemented |"
has "unit unblocked" "$ST" "| WU1 | Save settings | T01, T02 | Agent | In Progress |"
has "risk added" "$ST" "  - The store format isn't versioned. (T01, "
has "improvement added" "$ST" "## Improvement 1"
expect "apply the same result again" 0 bash "$S/status-log.sh" "$ST" "$T/T01.md"
[ "$(grep -c "The store format isn't versioned" "$ST")" = 1 ] && ok "risk not duplicated" || bad "risk not duplicated"
[ "$(grep -c '^## Improvement' "$ST")" = 1 ] && ok "improvement not duplicated" || bad "improvement not duplicated"
[ "$(grep -c '^## T01 —' "$ST")" = 1 ] && ok "entry replaced, not duplicated" || bad "entry replaced, not duplicated"
printf '# Result: T02 — x\n\n- Task status: blocked\n\n## Files Modified\nnone\n\n## Summary\nStopped.\n\n## Critical Decision\n### Issue\nName clash.\n' >"$T/T02.md"
expect "apply a blocked result" 0 bash "$S/status-log.sh" "$ST" "$T/T02.md"
has "critical decision reported" "$T/out" "critical decision: yes"
printf '# Result: T77 — x\n- Task status: implemented\n' >"$T/bad.md"
expect "result for an unknown task" 2 bash "$S/status-log.sh" "$ST" "$T/bad.md"

echo "# status-record.sh"
expect "decision" 0 bash "$S/status-record.sh" "$ST" decision --decision "Name | clash" --resolution "Rename" --affects T02
has "decision row, pipe escaped" "$ST" "| D1 | Name \| clash | Rename | T02 |"
expect "breakdown change" 0 bash "$S/status-record.sh" "$ST" change --affects T02 --change "Rename the file" --why "D1" --approved-by Engineer
expect "risk close" 0 bash "$S/status-record.sh" "$ST" risk --close "versioned" --how "added a version"
has "risk closed" "$ST" "**Closed "
expect "risk close with no match" 2 bash "$S/status-record.sh" "$ST" risk --close "nothing like this" --how x
expect "unblock T02" 0 bash "$S/status-set.sh" "$ST" T02 Implemented
expect "unit ready" 0 bash "$S/status-set.sh" "$ST" WU1 "Ready to Validate"

echo "# run-checks.sh"
expect "WU1 checks (one fails)" 1 bash "$S/run-checks.sh" "$BD" WU1 "$T/logs/WU1-1"
has "failing check" "$T/logs/WU1-1/attempt.md" "[Agent]: failed. \`git grep -n \"DEBUG\" -- src\`"
has "outcome Failed" "$T/logs/WU1-1/attempt.md" "- Outcome: Failed"
[ -s "$T/logs/WU1-1/check-2.log" ] && ok "check log written" || bad "check log written"
expect "record the attempt" 0 bash "$S/status-record.sh" "$ST" validation WU1 --file "$T/logs/WU1-1/attempt.md"
has "attempt heading" "$ST" "### Attempt 1"
sed -i '/DEBUG/d' "$T/repo/src/store.sh"
(cd "$T/repo" && git add -A && git -c user.email=t@t -c user.name=t commit -qm fix)
expect "WU1 checks after the fix" 0 bash "$S/run-checks.sh" "$BD" WU1 "$T/logs/WU1-2" --why "after fix"
expect "record attempt 2" 0 bash "$S/status-record.sh" "$ST" validation WU1 --file "$T/logs/WU1-2/attempt.md"
has "attempt 2" "$ST" "### Attempt 2"
expect "unit Done" 0 bash "$S/status-set.sh" "$ST" WU1 Done
has "tasks Done with the unit" "$ST" "| T02 | Add the settings loader | Agent | WU1 | T01 | Done |"
has "Step Log follows" "$ST" "- Status: Done"
expect "WU2 checks (engineer pending)" 0 bash "$S/run-checks.sh" "$BD" WU2 "$T/logs/WU2-1"
has "agent + engineer pending" "$T/logs/WU2-1/attempt.md" "[Agent + Engineer]: pending. agent part passed"
sed 's/```checks/```text/' "$BD" >"$T/nochecks.md"
expect "no checks block" 2 bash "$S/run-checks.sh" "$T/nochecks.md" WU1 "$T/logs/x"

echo "# status-record.sh check"
expect "record WU2 attempt" 0 bash "$S/status-record.sh" "$ST" validation WU2 --file "$T/logs/WU2-1/attempt.md"
expect "engineer answers check 2" 0 bash "$S/status-record.sh" "$ST" check WU2 2 passed --evidence "engineer: saw hello"
has "agent evidence kept" "$ST" "agent part passed:"
has "outcome still pending" "$T/out" "outcome: Pending (checks 3)"
expect "engineer answers check 3" 0 bash "$S/status-record.sh" "$ST" check WU2 3 passed
has "outcome Done" "$T/out" "outcome: Done"
expect "no such check" 2 bash "$S/status-record.sh" "$ST" check WU2 9 passed

echo "# status-set.sh --reopen"
cp "$ST" "$T/reopen.md"
bash "$S/md-section.sh" get "$T/reopen.md" "Work Unit Validation" >"$T/reopen-validation.before"
expect "reopen a Done unit" 0 bash "$S/status-set.sh" "$T/reopen.md" --reopen WU1 --revision 2
has "the unit is Todo" "$T/reopen.md" "| WU1 | Save settings | T01, T02 | Agent | Todo |"
has "its first task is Todo" "$T/reopen.md" "| T01 | Add the settings store | Agent | WU1 | — | Todo |"
has "its second task is Todo" "$T/reopen.md" "| T02 | Add the settings loader | Agent | WU1 | T01 | Todo |"
has "the Step Log follows" "$T/reopen.md" "- Status: Todo"
bash "$S/md-section.sh" get "$T/reopen.md" "Work Unit Validation" >"$T/reopen-validation.after"
cmp -s "$T/reopen-validation.before" "$T/reopen-validation.after" && ok "the validation history is untouched" || bad "the validation history is untouched"
expect "the reopened document is consistent" 0 bash "$S/status-counts.sh" "$T/reopen.md"
hasnt "no report lines in the document" "$T/reopen.md" " -> "
expect "reopen the same unit again" 2 bash "$S/status-set.sh" "$T/reopen.md" --reopen WU1 --revision 2
expect "reopen an unknown unit" 2 bash "$S/status-set.sh" "$T/reopen.md" --reopen WU9 --revision 2
expect "reopen with no revision" 2 bash "$S/status-set.sh" "$T/reopen.md" --reopen WU2
expect "reopen with a bad revision" 2 bash "$S/status-set.sh" "$T/reopen.md" --reopen WU2 --revision x

echo "# validation-checklist.sh"
expect "no open engineer checks" 1 bash "$S/validation-checklist.sh" "$BD" "$ST" WU2
cp "$F/Demo - Task Status.md" "$T/fresh.md"
expect "checklist for a fresh unit" 0 bash "$S/validation-checklist.sh" "$BD" "$T/fresh.md" WU2
has "engineer check listed" "$T/out" "- 3. The greeting looks right in the tool (Engineer)"
has "engineer steps" "$T/out" "Open the tool and run Greet"

echo "# continue-preflight.sh"
expect "preflight (drift, findings)" 1 bash "$S/continue-preflight.sh" "$ST" "$BD"
has "plan drift" "$T/out" "plan: revision 1 -> 2 (drift)"
has "needs model" "$T/out" "needs_model: yes (plan drift"
sed -i 's/plan read: revision 1/plan read: revision 2/' "$BD"
printf '# Result: T03 — x\n- Task status: implemented\n## Files Modified\n- new `src/greet.sh`: g\n## Summary\nok\n' >"$T/T03.md"
bash "$S/status-log.sh" "$ST" "$T/T03.md" >/dev/null
expect "preflight after the plan is read again" 0 bash "$S/continue-preflight.sh" "$ST" "$BD"
has "no model needed" "$T/out" "needs_model: no"
sed -i 's/| T04 | Check the greeting in the tool | Engineer |/| T04 | Check the greeting in the tool | Agent |/' "$ST"
expect "preflight finds an executor mismatch" 1 bash "$S/continue-preflight.sh" "$ST" "$BD"
has "board finding" "$T/out" "board	T04	executor Agent	executor Engineer	fact"

echo "# plan-read.sh"
mkdir -p "$T/pr"
PRD="$T/pr/Demo - Task Breakdown.md"
sed 's/plan read: revision 2/plan read: revision 1/' "$BD" >"$PRD"
expect "plan-read get" 0 bash "$S/plan-read.sh" get "$PRD"
[ "$(cat "$T/out")" = 1 ] && ok "get prints the revision alone" || bad "get prints the revision alone" "$(cat "$T/out")"
expect "plan-read set" 0 bash "$S/plan-read.sh" set "$PRD" 2 --date 2026-12-02
has "the header holds the new revision and date" "$PRD" "(plan read: revision 2, 2026-12-02)"
cp "$PRD" "$T/pr/saved.md"
expect "plan-read set to the same revision" 0 bash "$S/plan-read.sh" set "$PRD" 2 --date 2026-12-05
cmp -s "$PRD" "$T/pr/saved.md" && ok "the same revision changes nothing, not even the date" || bad "the same revision changes nothing, not even the date"
cp "$F/Demo - Task Status.md" "$T/pr/status.md"
expect "plan-read on a document with no such line" 1 bash "$S/plan-read.sh" set "$T/pr/status.md" 2
expect "plan-read set with no revision" 2 bash "$S/plan-read.sh" set "$PRD"
expect "plan-read set with a bad revision" 2 bash "$S/plan-read.sh" set "$PRD" two
sed 's/$/\r/' "$PRD" >"$T/pr/crlf.md"
expect "plan-read set on a CRLF document" 0 bash "$S/plan-read.sh" set "$T/pr/crlf.md" 3 --date 2026-12-02
[ "$(grep -c $'\r$' "$T/pr/crlf.md")" = "$(wc -l <"$T/pr/crlf.md" | tr -d ' ')" ] && ok "CRLF kept on every line" || bad "CRLF kept on every line"
has "the CRLF header moved" "$T/pr/crlf.md" "(plan read: revision 3, 2026-12-02)"
[ -z "$(find "$T/pr" -name '.plan-read.*')" ] && ok "no temporary file is left behind" || bad "no temporary file is left behind"

echo "# continue-preflight.sh: answers and the hold"
sed 's/plan read: revision 2/plan read: revision 1/' "$BD" >"$T/old-bd.md"
bash "$S/status-init.sh" "$T/old-bd.md" "$T/hold.md" >/dev/null
bash "$S/status-set.sh" "$T/hold.md" WU1 Done >/dev/null
bash "$S/status-log.sh" "$T/hold.md" "$T/T03.md" >/dev/null
expect "preflight: a touched unit with no answer" 1 bash "$S/continue-preflight.sh" "$T/hold.md" "$T/old-bd.md" --touched WU1
has "hold: the drift line" "$T/out" "plan: revision 1 -> 2 (drift)"
has "hold: the unit has no answer" "$T/out" "plan-hold: WU1 has no answer for revision 2"
has "hold: a model is needed" "$T/out" "needs_model: yes (plan drift"
expect "preflight: drift without --touched" 1 bash "$S/continue-preflight.sh" "$T/hold.md" "$T/old-bd.md"
hasnt "no hold without --touched" "$T/out" "plan-hold"
expect "answer for an earlier revision" 0 bash "$S/status-record.sh" "$T/hold.md" answer --unit WU1 --revision 1 --answer accepted
expect "preflight: the answer is for another revision" 1 bash "$S/continue-preflight.sh" "$T/hold.md" "$T/old-bd.md" --touched WU1
has "the hold is still printed" "$T/out" "plan-hold: WU1 has no answer for revision 2"
expect "answer for the current revision" 0 bash "$S/status-record.sh" "$T/hold.md" answer --unit WU1 --revision 2 --answer reopened
expect "preflight: the unit is answered" 1 bash "$S/continue-preflight.sh" "$T/hold.md" "$T/old-bd.md" --touched WU1
hasnt "the hold is gone" "$T/out" "plan-hold"
has "the drift line remains" "$T/out" "plan: revision 1 -> 2 (drift)"
expect "preflight: the plan is unchanged" 0 bash "$S/continue-preflight.sh" "$T/hold.md" "$BD" --touched WU2
hasnt "no hold when the plan is unchanged" "$T/out" "plan-hold"

echo "# execute-load.sh"
cp "$F/Demo - Task Status.md" "$T/load-status.md"
sed "s#REPO#$T/repo#g" "$F/Demo - Task Breakdown.md" >"$T/load-bd.md"
expect "load a fresh status" 0 bash "$S/execute-load.sh" "$T/load-status.md" "$T/load-bd.md"
has "status header" "$T/out" "- Next: Start WU1 — Save settings"
has "breakdown header" "$T/out" "- **Build check:** \`bash build.sh\`"
has "work units table" "$T/out" "| WU2 | See a greeting | T03, T04 | Agent + Engineer | WU1 |"
has "unit from Next" "$T/out" "==== unit: WU1"
has "unit checks block" "$T/out" "3 | ok | test -f src/store.sh"
hasnt "no cards" "$T/out" "### T01"
expect "load another unit" 0 bash "$S/execute-load.sh" "$T/load-status.md" "$T/load-bd.md" --unit WU2
has "WU2 engineer steps" "$T/out" "Open the tool and run Greet"
expect "unknown unit" 2 bash "$S/execute-load.sh" "$T/load-status.md" "$T/load-bd.md" --unit WU9

echo "# handoff.sh"
expect "handoff for T02" 0 bash "$S/handoff.sh" "$T/load-bd.md" "$T/load-status.md" T02 --run "$T/run" --base-sha abc123
has "task line" "$T/out" "Implement exactly one task: T02 — Add the settings loader."
has "unit line" "$T/out" "work unit WU1 — Save settings"
has "repo line" "$T/out" "base main @ abc123 · Build check: \`bash build.sh\`"
has "result path" "$T/out" "$T/run/results/T02.md"
has "coder skill" "$T/out" "Invoke the tt-coder skill"
has "changed files left for the coder" "$T/out" "<your changed files>"
grep -qE '<(ID|title|WU ID|name|common|run|base|BASE_SHA|plan path|status path|repo path|breakdown path)>' "$T/out" && bad "every placeholder filled" || ok "every placeholder filled"
expect "unresolvable base" 2 bash "$S/handoff.sh" "$T/load-bd.md" "$T/load-status.md" T02 --run "$T/run"
expect "unknown task" 2 bash "$S/handoff.sh" "$T/load-bd.md" "$T/load-status.md" T99 --run "$T/run" --base-sha abc123

echo "# task-files.sh"
echo 'left over' >"$T/repo/earlier.txt"
expect "snapshot" 0 bash "$S/task-files.sh" snapshot "$T/load-bd.md" "$T/run" T02
has "earlier work in the snapshot" "$T/run/snapshots/T02.tsv" "earlier.txt"
echo 'echo load' >"$T/repo/src/loader.sh"
echo 'echo more' >>"$T/repo/src/store.sh"
echo 'stray' >"$T/repo/stray file.txt"
mkdir -p "$T/repo/.tt" && echo r >"$T/repo/.tt/result.md"
expect "diff flags a file not on the card" 1 bash "$S/task-files.sh" diff "$T/load-bd.md" "$T/run" T02
has "new card file" "$T/out" "new	src/loader.sh	on card"
has "changed card file" "$T/out" "change	src/store.sh	on card"
has "stray file flagged" "$T/out" "new	stray file.txt	NOT ON CARD"
hasnt "earlier work not counted" "$T/out" "earlier.txt"
hasnt "run files ignored" "$T/out" ".tt/"
has "summary" "$T/out" "files: 3 changed, 1 not on the card, 0 card files untouched"
rm "$T/repo/stray file.txt"
expect "diff with every change on the card" 0 bash "$S/task-files.sh" diff "$T/load-bd.md" "$T/run" T02
expect "diff without a snapshot" 2 bash "$S/task-files.sh" diff "$T/load-bd.md" "$T/run" T01

echo "# result-scaffold.sh"
expect "scaffold T02" 0 bash "$S/result-scaffold.sh" "$T/load-bd.md" T02 --run "$T/run"
has "result heading" "$T/out" "# Result: T02 — Add the settings loader"
has "deferred to its unit" "$T/out" "- Validation: Deferred to WU1"
has "changed file listed" "$T/out" "- new \`src/loader.sh\`: <!-- fill: purpose -->"
cp "$T/out" "$T/scaffold.md"
expect "status-log refuses unfilled markers" 2 bash "$S/status-log.sh" "$T/load-status.md" "$T/scaffold.md"
expect "scaffold without a snapshot" 0 bash "$S/result-scaffold.sh" "$T/load-bd.md" T03
has "files marker" "$T/out" "<!-- fill: new|change"
(cd "$T/repo" && git checkout -q -- src/store.sh && rm -rf src/loader.sh earlier.txt .tt)

echo "# fix-card.sh"
expect "fix card for WU1" 0 bash "$S/fix-card.sh" "$T/load-bd.md" WU1 --check 2
has "next ID" "$T/out" "T05"
has "task map row" "$T/out" "| T05 | <title> | Agent | T02 | WU1 | <Plan step> | <Traces to> |"
has "unit tasks" "$T/out" "WU1 Tasks: T01, T02, T05"
has "task board row" "$T/out" "| T05 | <title> | Agent | WU1 | T02 | Todo | |"
has "card heading" "$T/out" "### T05 — <imperative title>"
has "validated in" "$T/out" "**Validated in:** WU1, checks 2"
expect "fix card after a named task" 0 bash "$S/fix-card.sh" "$T/load-bd.md" WU2 --after T03 --executor Engineer
has "engineer executor" "$T/out" "| **Executor** | Engineer |"
expect "unknown unit" 2 bash "$S/fix-card.sh" "$T/load-bd.md" WU9
expect "unknown after task" 2 bash "$S/fix-card.sh" "$T/load-bd.md" WU1 --after T99

echo "# donewhen.sh"
PL="$T/Demo - Tech Plan.md"
expect "list the plan's items" 0 bash "$S/donewhen.sh" "$PL"
has "flat item" "$T/out" "§1	1	It compiles. (R1)"
has "sub-bullet joined to its heading" "$T/out" "§1	2	After a restart: the settings are still there. (R1)"
hasnt "heading bullet not an item" "$T/out" "After a restart:	"
expect "one step" 0 bash "$S/donewhen.sh" "$PL" "§2"
[ "$(wc -l <"$T/out" | tr -d ' ')" = 1 ] && ok "one step's items only" || bad "one step's items only"

echo "# skeleton scripts"
D="$T/draft"; cp -r "$root/tools/fixtures/demo-draft" "$D"; sed -i "s#PLAN#$PL#" "$D/skeleton.md"
expect "skeleton tasks" 0 bash "$S/skeleton-tsv.sh" "$D/skeleton.md" tasks
expect "skeleton units" 0 bash "$S/skeleton-tsv.sh" "$D/skeleton.md" units
has "range expanded" "$T/out" "WU1	Save settings	T01,T02	Agent"
expect "clean skeleton" 0 bash "$S/skeleton-check.sh" "$D"
cp "$D/skeleton.md" "$T/skeleton.good"
sed -i '/^| §1 #3/d; s/| T03 | Add the greeting | Agent | new `src\/greet.sh` |/| T03 | Add the greeting | Agent | new `src\/greet.sh`; change `build.sh` |/' "$D/skeleton.md"
expect "skeleton with defects" 1 bash "$S/skeleton-check.sh" "$D"
has "missing Done-when item" "$T/out" "donewhen	§1 #3	plan item not in the Done-when map"
has "unchanged file" "$T/out" "files	T03	build.sh is marked unchanged"
cp "$T/skeleton.good" "$D/skeleton.md"
expect "render" 0 bash "$S/skeleton-render.sh" "$D"
has "manifest lists a card" "$D/manifest.txt" "parts/31-WU2-T04.md"
has "task map row" "$D/parts/20-task-map.md" "| T02 | Add the settings loader | Agent | T01 | WU1 | §1 | R2, §1 |"
expect "scaffold WU1" 0 bash "$S/card-scaffold.sh" "$D" WU1
expect "scaffold WU2" 0 bash "$S/card-scaffold.sh" "$D" WU2
has "verbatim Done-when item" "$D/parts/30-WU1.md" "- [ ] After a restart: the loader ran once. (R2) (plan §1) (Agent)"
has "unit check first" "$D/parts/30-WU1.md" "- [ ] No debug prints remain (Agent)"
has "plan link" "$D/parts/31-WU1-T02.md" "[[Demo - Tech Plan#§1. Settings store]]"
has "glossary excerpt" "$D/parts/31-WU1-T02.md" '`R2` "Settings load at start."'
has "confirm item" "$D/parts/31-WU1-T02.md" "**Confirm:** Where the loader logs"
expect "scaffold keeps existing parts" 0 bash "$S/card-scaffold.sh" "$D" WU1
has "skipped" "$T/out" "skipped (exists)"
expect "coverage with markers left" 1 bash "$S/coverage.sh" "$D"
has "fill markers reported" "$T/out" "fill	"
for f in "$D"/parts/3*.md; do sed -i 's/<!-- fill: [^>]*-->/Filled in./g' "$f"; echo '<!-- tt:end -->' >>"$f"; done
sed -i '/^Filled in\.$/d' "$D"/parts/30-*.md
expect "coverage once filled" 0 bash "$S/coverage.sh" "$D"
has "coverage part" "$D/parts/80-coverage.md" "| §1 | T01, T02 | WU1 |"
has "creator named" "$D/parts/80-coverage.md" "| \`src/greet.sh\` | T03 (creates) |"
sed -i '/After a restart: the loader ran once/d' "$D/parts/30-WU1.md"
expect "coverage finds a dropped item" 1 bash "$S/coverage.sh" "$D"
has "dropped item" "$T/out" "donewhen	§1 #3	not found verbatim"

echo "# status-init.sh"
expect "init from the breakdown" 0 bash "$S/status-init.sh" "$BD" "$T/init.md"
has "boards" "$T/init.md" "| T04 | Check the greeting in the tool | Engineer | WU2 | T03 | Todo | |"
has "derived header" "$T/init.md" "- Progress: 0 of 2 units Done · 0 of 4 tasks Implemented or Done"
has "branch from the header" "$T/init.md" "- Branch: \`feature/demo\` (base \`main\`)"
expect "init refuses a second document" 2 bash "$S/status-init.sh" "$BD" "$T/init.md"
expect "the new document is consistent" 0 bash "$S/status-counts.sh" "$T/init.md"

echo "# status-record.sh answer"
has "init has the Plan Answers section" "$T/init.md" "# Plan Answers"
has "init has the answers header row" "$T/init.md" "| Unit | Revision | Answer | Date |"
expect "status-counts accepts the new section" 0 bash "$S/status-counts.sh" "$T/init.md"
expect "record an answer" 0 bash "$S/status-record.sh" "$T/init.md" answer --unit WU1 --revision 2 --answer accepted --date 2026-12-02
has "the answer row" "$T/init.md" "| WU1 | 2 | accepted | 2026-12-02 |"
expect "a later answer for the same unit" 0 bash "$S/status-record.sh" "$T/init.md" answer --unit WU1 --revision 3 --answer reopened --date 2026-12-03
has "the second answer row" "$T/init.md" "| WU1 | 3 | reopened | 2026-12-03 |"
[ "$(grep -cE '^\| WU1 \| [0-9]+ \| ' "$T/init.md")" = 2 ] && ok "both answers kept" || bad "both answers kept"
cp "$T/init.md" "$T/init-reload.md"
expect "the document reloads" 0 bash "$S/status-counts.sh" "$T/init-reload.md"
[ "$(grep -cE '^\| WU1 \| [0-9]+ \| ' "$T/init-reload.md")" = 2 ] && ok "the reload still has both rows" || bad "the reload still has both rows"
expect "answer for an unknown unit" 2 bash "$S/status-record.sh" "$T/init.md" answer --unit WU9 --revision 2 --answer accepted
expect "answer that is not an answer" 2 bash "$S/status-record.sh" "$T/init.md" answer --unit WU1 --revision 2 --answer maybe
expect "answer with a bad revision" 2 bash "$S/status-record.sh" "$T/init.md" answer --unit WU1 --revision two --answer accepted
expect "answer with no unit" 2 bash "$S/status-record.sh" "$T/init.md" answer --revision 2 --answer accepted
cp "$F/Demo - Task Status.md" "$T/no-answers.md"
expect "answer with no Plan Answers section" 2 bash "$S/status-record.sh" "$T/no-answers.md" answer --unit WU1 --revision 2 --answer accepted
has "names the missing section" "$T/out" 'no "# Plan Answers" table or section to add to'
cmp -s "$F/Demo - Task Status.md" "$T/no-answers.md" && ok "the document is unchanged" || bad "the document is unchanged"

echo "# status-boards.sh"
awk '{ print } /^\| WU1 \| Save settings/ { print "| **Second batch** | | | | |" }' "$BD" >"$T/divider.md"
bash "$S/status-boards.sh" "$T/divider.md" >"$T/boards.md"
grep -q '^|  |' "$T/boards.md" && bad "divider row skipped" || ok "divider row skipped"
[ "$(grep -c '^| WU' "$T/boards.md")" = 2 ] && ok "both units kept" || bad "both units kept"

echo "# CRLF documents"
sed 's/$/\r/' "$F/Demo - Task Status.md" >"$T/crlf.md"
expect "set on a CRLF document" 0 bash "$S/status-set.sh" "$T/crlf.md" T01 "In Progress"
[ "$(grep -c $'\r$' "$T/crlf.md")" = "$(wc -l <"$T/crlf.md" | tr -d ' ')" ] && ok "CRLF kept on every line" || bad "CRLF kept on every line"
ls -a "$T" | grep -q '^\.status-' && bad "temp files left behind" || ok "no temp files left behind"

echo "# plugin layout, register.sh, tt-path.sh"
# Registering into a fresh pointer folder (the global one was filled at the top).
RH="$T/reg-home"
for p in core engineering design production; do
	TT_PLUGINS_HOME="$RH" CLAUDE_PLUGIN_ROOT="$root/plugins/$p" expect "register.sh $p" 0 bash "$root/plugins/$p/hooks/register.sh" "$p"
	[ "$(readlink -f "$RH/$p")" = "$(readlink -f "$root/plugins/$p")" ] && ok "pointer $p reaches the plugin" || bad "pointer $p reaches the plugin" "$(readlink -f "$RH/$p")"
	cmp -s "$root/plugins/core/hooks/register.sh" "$root/plugins/$p/hooks/register.sh" && ok "register.sh in $p matches core" || bad "register.sh in $p matches core"
	grep -q "register.sh.. $p\"" "$root/plugins/$p/hooks/hooks.json" && ok "hooks.json of $p registers itself" || bad "hooks.json of $p registers itself"
	grep -q "\"name\": \"$p\"" "$root/plugins/$p/.claude-plugin/plugin.json" && ok "plugin.json names $p" || bad "plugin.json names $p"
	grep -q "\"source\": \"./plugins/$p\"" "$root/.claude-plugin/marketplace.json" && ok "marketplace lists $p" || bad "marketplace lists $p"
done
# a second run changes nothing; a pointer to somewhere else is replaced
mkdir "$T/elsewhere"
TT_PLUGINS_HOME="$RH" CLAUDE_PLUGIN_ROOT="$root/plugins/core" expect "register.sh twice" 0 bash "$root/plugins/core/hooks/register.sh" core
cmd //c rmdir "$(cygpath -w "$RH/design")" >/dev/null 2>&1 || rm -f "$RH/design"
MSYS=winsymlinks:nativestrict ln -s "$T/elsewhere" "$RH/design"
TT_PLUGINS_HOME="$RH" CLAUDE_PLUGIN_ROOT="$root/plugins/design" bash "$root/plugins/design/hooks/register.sh" design
[ "$(readlink -f "$RH/design")" = "$(readlink -f "$root/plugins/design")" ] && ok "register.sh replaces a stale pointer" || bad "register.sh replaces a stale pointer"
[ -d "$T/elsewhere" ] && ok "register.sh leaves the old target alone" || bad "register.sh leaves the old target alone"
TT_PLUGINS_HOME="$RH" expect "register.sh with no name" 0 bash "$root/plugins/core/hooks/register.sh"

TP=$(bash -c ". '$S/tt-path.sh'; tt_find tt-workflow")
[ "$(readlink -f "$TP")" = "$(readlink -f "$eng/tt-workflow")" ] && ok "tt_find reaches another plugin through the pointer" || bad "tt_find reaches another plugin through the pointer" "$TP"
TP=$(bash -c ". '$S/tt-path.sh'; tt_find tt-common")
[ "$(readlink -f "$TP")" = "$(readlink -f "$S/..")" ] && ok "tt_find finds a sibling first" || bad "tt_find finds a sibling first" "$TP"
bash -c ". '$S/tt-path.sh'; tt_find tt-nothing" >/dev/null && bad "tt_find says no for a missing skill" || ok "tt_find says no for a missing skill"
bash -c ". '$S/tt-path.sh'; tt_skills" >"$T/skills"
has "tt_skills lists core" "$T/skills" "tt-guide"
has "tt_skills lists engineering" "$T/skills" "tt-execute"
[ "$(sort "$T/skills" | uniq -d | wc -l | tr -d ' ')" = 0 ] && ok "tt_skills lists each skill once" || bad "tt_skills lists each skill once"

# core works without engineering: its guide says where the rest comes from
mkdir "$T/core-only"
(cd "$T/core-only" && TT_PLUGINS_HOME="$T/no-pointers" bash "$core/tt-guide/scripts/guide.sh" hello) >"$T/hello" 2>&1
has "core-only guide names the missing plugin" "$T/hello" "engineering, which isn't installed"
TT_PLUGINS_HOME="$T/no-pointers" expect "core-only about an engineering skill" 0 bash "$core/tt-guide/scripts/guide.sh" about tt-execute
has "core-only about says how to get it" "$T/out" "isn't installed here"

# skills linked into one folder (the Copilot CLI and Codex CLI install) find each
# other and tt-common with no pointer folder at all
FL="$T/flat-skills"; mkdir -p "$FL" "$T/flat-work"
for d in "$root"/plugins/*/skills/tt-*/; do MSYS=winsymlinks:nativestrict ln -s "${d%/}" "$FL/$(basename "$d")"; done
(cd "$T/flat-work" && TT_PLUGINS_HOME="$T/no-pointers" TT_WORKFLOW_HOME="$T/flat-wf" bash "$FL/tt-workflow-lite/scripts/lite.sh" start) >"$T/flat-lite" 2>&1
hasnt "flat: lite.sh finds workflow.sh and tt-common" "$T/flat-lite" "not found"
(cd "$T/flat-work" && TT_PLUGINS_HOME="$T/no-pointers" TT_WORKFLOW_HOME="$T/flat-wf" bash "$FL/tt-workflow/scripts/workflow.sh" start) >"$T/flat-wf.out" 2>&1
hasnt "flat: workflow.sh finds tt-common" "$T/flat-wf.out" "not found"
(cd "$T/flat-work" && TT_PLUGINS_HOME="$T/no-pointers" bash "$FL/tt-guide/scripts/guide.sh" hello) >"$T/flat-hello" 2>&1
hasnt "flat: the guide sees the engineering skills" "$T/flat-hello" "isn't installed"
TT_PLUGINS_HOME="$T/no-pointers" expect "flat: handoff.sh finds its template" 2 bash "$FL/tt-common/scripts/handoff.sh" "$T/load-bd.md" "$T/load-status.md" T99 --run "$T/run" --base-sha abc123
hasnt "flat: handoff.sh found the template" "$T/out" "is engineering installed"
# without engineering, the scripts that read its templates say so instead of dying quietly
CL="$T/core-links"; mkdir -p "$CL"; MSYS=winsymlinks:nativestrict ln -s "$core/tt-common" "$CL/tt-common"
TT_PLUGINS_HOME="$T/no-pointers" expect "no engineering: handoff.sh says so" 2 bash "$CL/tt-common/scripts/handoff.sh" "$T/load-bd.md" "$T/load-status.md" T01 --run "$T/run" --base-sha abc123
has "no engineering: handoff.sh names the plugin" "$T/out" "is engineering installed"
TT_PLUGINS_HOME="$T/no-pointers" expect "no engineering: fix-card.sh says so" 2 bash "$CL/tt-common/scripts/fix-card.sh" "$T/load-bd.md" WU1 --check 2
has "no engineering: fix-card.sh names the plugin" "$T/out" "is engineering installed"

# every skill folder's SKILL.md names itself
badname=""
for f in "$root"/plugins/*/skills/tt-*/SKILL.md; do
	d=$(basename "$(dirname "$f")")
	[ "$(sed -n 's/^name: *//p' "$f" | head -1 | tr -d '\r')" = "$d" ] || badname="$badname $d"
done
[ -z "$badname" ] && ok "every SKILL.md name matches its folder" || bad "every SKILL.md name matches its folder" "$badname"
# a skill in one plugin never reaches the shared folder by ".." (plugins are installed apart);
# the linked-into-one-folder fallback is allowed where the text says so
unrel=""
for f in $(find "$root/plugins/engineering" "$root/plugins/design" "$root/plugins/production" -name '*.md'); do
	# lines joined, so a sentence wrapped after the path still counts
	bare=$(tr '\n' ' ' <"$f" | grep -oE '\.\./tt-common.{0,90}' | grep -v 'one folder' || true)
	[ -z "$bare" ] || unrel="$unrel$f: $bare"$'\n'
done
[ -z "$unrel" ] && ok "no engineering text reaches tt-common by .." || bad "no engineering text reaches tt-common by .." "$unrel"
# core never depends on a file in an engineering skill by path
deps=$(grep -rnE '(\.\./|/)tt-(workflow|workflow-lite|familiarise|familiarisation-doc|adversarial-plan|requirements|scope|approach|technical-design|plan-signoff|tech-proposals|tech-plan|tech-plan-review|task-breakdown|task-status|execute|execute-lite|coder|lite-brief|debug|debug-doc|branch-review)/' "$root/plugins/core" --include=*.sh --include=*.tsv --include=*.txt || true)
[ -z "$deps" ] && ok "core scripts don't name engineering folders" || bad "core scripts don't name engineering folders" "$deps"

echo "# guide.sh"
GD="$core/tt-guide/scripts/guide.sh"
bash "$GD" quip >"$T/quip"
[ "$(wc -l <"$T/quip" | tr -d ' ')" = 1 ] && ! grep -q '^#' "$T/quip" && ok "one quip, not a comment" || bad "one quip, not a comment" "$(cat "$T/quip")"
bash "$GD" start >"$T/start"
has "start prints the table" "$T/start" "/tt-adversarial-plan"
expect "about a skill" 0 bash "$GD" about tt-execute
has "the skill's entry" "$T/out" "### [\`tt-execute\`]"
expect "about a stage skill" 0 bash "$GD" about scope
has "the planning stages" "$T/out" "### The planning stages"
expect "about a topic" 0 bash "$GD" about "work units"
expect "about nothing known" 1 bash "$GD" about nope
G="$T/guide"; mkdir -p "$G/.tt/Ex - Familiarisation" "$G/empty"; : >"$G/.tt/Ex - Familiarisation/focus-log.md"
printf -- '- **Status:** Draft · **Stage:** Scope\r\n\r\n**Stages**\r\n\r\n| Stage | Status | Output | Challenges |\r\n|---|---|---|---|\r\n| Requirements | Closed | R | |\r\n| Scope & Constraints | Challenge pending | S | |\r\n' >"$G/Draft - Tech Plan.md"
# Old: a folder from before the rename, with the old short summary under the new name
printf -- '- **Status:** Signed off · **Revision:** 3\n' >"$G/Old - Comprehensive Tech Plan.md"
printf -- '- **Mirrors revision:** 2 of the comprehensive plan\n' >"$G/Old - Tech Plan.md"
printf -- '- **Status:** Signed off · **Revision:** 1\n' >"$G/New - Tech Plan.md"
cp "$ST" "$G/Demo - Task Status.md"
(cd "$G" && bash "$GD" where) >"$T/where" 2>&1
has "draft plan stage" "$T/where" "Draft: planning, draft plan at Scope & Constraints (Challenge pending)."
has "resume planning" "$T/where" "/tt-adversarial-plan resume \"Draft - Tech Plan.md\""
has "an older folder: the Comprehensive Tech Plan is the plan" "$T/where" "/tt-task-breakdown \"Old - Comprehensive Tech Plan.md\""
has "signed off, break down" "$T/where" "/tt-task-breakdown \"New - Tech Plan.md\""
hasnt "the old short summary is never the plan" "$T/where" "\"Old - Tech Plan.md\""
has "Task Status, execute" "$T/where" "/tt-execute \"Demo - Task Status.md\""
has "Focus Log" "$T/where" "/tt-familiarisation-doc \".tt/Ex - Familiarisation/focus-log.md\""
hasnt "no awk warnings" "$T/where" "warning"
bash "$GD" where "$G/empty" >"$T/where"
has "empty folder" "$T/where" "No tt documents in"
expect "no such folder" 2 bash "$GD" where "$G/missing"

# update and migrate, against a fake toolbox clone and a fake home, without
# fetching the real toolbox repository. Claude Code's plugins are updated by
# Claude Code itself, so update only prints how and links Copilot CLI and Codex
# CLI; migrate removes the old ~/.claude/skills links.
U="$T/update-toolbox"
mkdir -p "$U/plugins/core/skills/tt-guide/scripts" "$U/plugins/core/skills/tt-common/scripts" \
	"$U/plugins/core/skills/tt-alpha" "$U/plugins/engineering/skills/tt-beta"
cp "$GD" "$U/plugins/core/skills/tt-guide/scripts/guide.sh"
cp "$S/tt-path.sh" "$U/plugins/core/skills/tt-common/scripts/tt-path.sh"
printf '| [`tt-beta`](x) | The engineering skill |\n| [`tt-alpha`](x) | A core skill |\n' >"$U/plugins/core/skills/tt-guide/toolbox.md"
git init -q "$U"
UG="$U/plugins/core/skills/tt-guide/scripts/guide.sh"
H="$T/update-home"; mkdir -p "$H/.claude/skills" "$H/.copilot/skills"
mkdir "$T/not-alpha"; MSYS=winsymlinks:nativestrict ln -s "$T/not-alpha" "$H/.copilot/skills/tt-alpha"; rmdir "$T/not-alpha"
# A link to a skill that was retired (no such skill any more), and a folder of the person's own.
mkdir "$T/gone"; MSYS=winsymlinks:nativestrict ln -s "$T/gone" "$H/.copilot/skills/tt-gone"; rmdir "$T/gone"
mkdir -p "$H/.copilot/skills/tt-mine"
# An old Claude Code link (from before the plugins) to an engineering skill, and a real folder.
MSYS=winsymlinks:nativestrict ln -s "$U/plugins/engineering/skills/tt-beta" "$H/.claude/skills/tt-beta"
mkdir "$H/.claude/skills/tt-guide"
env -u CLAUDE_CONFIG_DIR HOME="$H" TT_PLUGINS_HOME="$H/tt-plugins" bash "$UG" update check >"$T/update-check" 2>&1
has "update says how Claude Code updates" "$T/update-check" "/plugin marketplace update tims-ai-toolbox"
hasnt "update does not link Claude Code" "$T/update-check" "Link check ($H/.claude/skills)"
has "update checks Copilot skills" "$T/update-check" "Link check ($H/.copilot/skills):"
has "update checks Codex skills" "$T/update-check" "Link check ($H/.agents/skills):"
has "update reports a broken link" "$T/update-check" "BROKEN    tt-alpha"
has "update reports a retired skill's link" "$T/update-check" "STALE     tt-gone"
hasnt "update leaves a folder of the person's own alone" "$T/update-check" "tt-mine"
has "update points at migrate" "$T/update-check" "guide.sh migrate"
has "update reports auto-update absent" "$T/update-check" "Auto-update: absent"
# auto-update state, read from settings.json and the runtime registry
au() { env -u CLAUDE_CONFIG_DIR HOME="$H" TT_PLUGINS_HOME="$H/tt-plugins" bash "$UG" update check 2>&1 | sed -n 's/^Auto-update: //p'; }
printf '{\n  "extraKnownMarketplaces": {\n    "tims-ai-toolbox": {\n      "source": { "source": "github", "repo": "x/y" }\n    }\n  }\n}\n' >"$H/.claude/settings.json"
[ "$(au)" = unset ] && ok "auto-update unset when the entry has no key" || bad "auto-update unset when the entry has no key" "$(au)"
printf '{"extraKnownMarketplaces":{"other":{"autoUpdate":true},"tims-ai-toolbox":{"source":{"a":1}}}}' >"$H/.claude/settings.json"
[ "$(au)" = unset ] && ok "another marketplace's auto-update is not ours" || bad "another marketplace's auto-update is not ours" "$(au)"
printf '{"extraKnownMarketplaces":{"tims-ai-toolbox":{"source":{"a":1},"autoUpdate":false}}}\r\n' >"$H/.claude/settings.json"
[ "$(au)" = off ] && ok "auto-update off" || bad "auto-update off" "$(au)"
printf '{\r\n  "extraKnownMarketplaces": {\r\n    "tims-ai-toolbox": { "source": { "a": 1 }, "autoUpdate": true }\r\n  }\r\n}\r\n' >"$H/.claude/settings.json"
[ "$(au)" = on ] && ok "auto-update on (CRLF settings)" || bad "auto-update on (CRLF settings)" "$(au)"
printf '{"enabledPlugins":{"core@tims-ai-toolbox":true}}' >"$H/.claude/settings.json"
[ "$(au)" = absent ] && ok "an enabled plugin alone is not the marketplace" || bad "an enabled plugin alone is not the marketplace" "$(au)"
mkdir -p "$H/.claude/plugins"; printf '{"tims-ai-toolbox":{"source":{"a":1},"autoUpdate":true}}' >"$H/.claude/plugins/known_marketplaces.json"
[ "$(au)" = on ] && ok "auto-update on in the runtime registry" || bad "auto-update on in the runtime registry" "$(au)"
rm -rf "$H/.claude/plugins" "$H/.claude/settings.json"
H2="$T/copilot-only-home"; mkdir -p "$H2"
env -u CLAUDE_CONFIG_DIR HOME="$H2" bash "$UG" update check >"$T/update-co" 2>&1
hasnt "no Claude Code block without a Claude folder" "$T/update-co" "Auto-update"
expect "update applies Copilot and Codex locations" 0 env -u CLAUDE_CONFIG_DIR HOME="$H" TT_PLUGINS_HOME="$H/tt-plugins" bash "$UG" update apply
[ "$(cd "$H/.copilot/skills/tt-beta" && pwd -P)" = "$(cd "$U/plugins/engineering/skills/tt-beta" && pwd -P)" ] && ok "update links an engineering skill for Copilot" || bad "update links an engineering skill for Copilot"
[ "$(cd "$H/.copilot/skills/tt-alpha" && pwd -P)" = "$(cd "$U/plugins/core/skills/tt-alpha" && pwd -P)" ] && ok "update repairs Copilot link" || bad "update repairs Copilot link"
[ "$(cd "$H/.agents/skills/tt-guide" && pwd -P)" = "$(cd "$U/plugins/core/skills/tt-guide" && pwd -P)" ] && ok "update creates Codex link" || bad "update creates Codex link"
[ ! -e "$H/.claude/skills/tt-alpha" ] && ok "update leaves ~/.claude/skills alone" || bad "update leaves ~/.claude/skills alone"
[ ! -e "$H/.copilot/skills/tt-gone" ] && [ ! -L "$H/.copilot/skills/tt-gone" ] && ok "update removes a retired skill's link" || bad "update removes a retired skill's link"
[ -d "$H/.copilot/skills/tt-mine" ] && ok "update keeps a folder of the person's own" || bad "update keeps a folder of the person's own"
env -u CLAUDE_CONFIG_DIR HOME="$H" TT_PLUGINS_HOME="$H/tt-plugins" bash "$UG" migrate check >"$T/migrate" 2>&1
has "migrate check lists an old link" "$T/migrate" "LINK      $H/.claude/skills/tt-beta"
has "migrate check keeps a real folder" "$T/migrate" "KEEP      $H/.claude/skills/tt-guide"
[ -L "$H/.claude/skills/tt-beta" ] || [ -d "$H/.claude/skills/tt-beta" ] && ok "migrate check removes nothing" || bad "migrate check removes nothing"
printf '{ "hooks": { "SessionEnd": [ { "hooks": [ { "type": "command", "command": "bash old/record-session.sh" } ] } ] } }\n' >"$H/.claude/settings.json"
env -u CLAUDE_CONFIG_DIR HOME="$H" TT_PLUGINS_HOME="$H/tt-plugins" bash "$UG" migrate apply >"$T/migrate" 2>&1
has "migrate apply removes the link" "$T/migrate" "Removed   $H/.claude/skills/tt-beta"
has "migrate reports the old metrics hook" "$T/migrate" "record-session.sh"
[ ! -e "$H/.claude/skills/tt-beta" ] && [ ! -L "$H/.claude/skills/tt-beta" ] && ok "the old link is gone" || bad "the old link is gone"
[ -d "$U/plugins/engineering/skills/tt-beta" ] && ok "migrate leaves the link's target alone" || bad "migrate leaves the link's target alone"
[ -d "$H/.claude/skills/tt-guide" ] && ok "migrate leaves a real folder alone" || bad "migrate leaves a real folder alone"
expect "migrate unknown mode" 2 bash "$GD" migrate nope

echo "# connections.sh"
CS="$core/tt-connections/scripts/connections.sh"
CF="$root/tools/fixtures/connections"
# The packs, links and `claude mcp list` all stay inside the temp folder.
CN() { TT_CONNECTIONS_HOME="$T/connhome" TT_CLAUDE_BIN="$CF/fake-claude.sh" FAKE_CLAUDE_LIST="$T/mcplist" FAKE_CLAUDE_CALLS="$T/mcpcalls" bash "$CS" "$@"; }
printf 'tracker: https://tracker.example.test/mcp (HTTP) - ✓ Connected\ndesign: https://design.example.test/mcp (HTTP) - ⚠ Needs authentication\n' >"$T/mcplist"
for d in one two three; do
	mkdir -p "$T/conn/$d" && git -C "$T/conn/$d" init -q && git -C "$T/conn/$d" config user.email t@t
done
git -C "$T/conn/one" remote add origin https://example.test/team/project.git
git -C "$T/conn/two" remote add origin https://other.test/x/y.git
git -C "$T/conn/three" remote add origin https://elsewhere.test/a/b.git
expect "no packs installed: no pack" 3 CN which "$T/conn/one"
expect "install a pack" 0 CN pack install "$CF/example.pack"
expect "install a folder of packs" 0 CN pack install "$CF"
printf 'no match line\n# id\n' >"$T/bad.pack"
expect "a pack with no match line is refused" 2 CN pack install "$T/bad.pack"
printf '# match: *x*\nonly\tthree\tfields\n' >"$T/bad2.pack"
expect "a short row is refused" 2 CN pack install "$T/bad2.pack"
expect "pack matched by remote" 0 CN which "$T/conn/one"
has "which names the pack" "$T/out" "example"
expect "second pack matched by remote" 0 CN which "$T/conn/two"
has "which names the other pack" "$T/out" "other"
expect "list shows the packs" 0 CN list
has "list shows a match glob" "$T/out" "*other.test/*"
: >"$T/mcpcalls"
expect "status with gaps" 1 CN status "$T/conn/one"
has "a connected server" "$T/out" "ok             tracker"
has "a server that needs auth" "$T/out" "NEEDS AUTH     design"
has "a failing check" "$T/out" "MISSING        always-fails"
has "a passing command check" "$T/out" "ok             git-email"
has "the count line" "$T/out" "2 of 4 connected. Still to do: design always-fails."
[ "$(wc -l <"$T/mcpcalls" | tr -d ' ')" = 1 ] && ok "claude mcp list runs once per status" || bad "claude mcp list runs once per status" "$(wc -l <"$T/mcpcalls")"
expect "next gives the first gap" 0 CN next "$T/conn/one"
has "next id" "$T/out" "id=design"
has "next state" "$T/out" "state=auth"
has "next hand-off" "$T/out" "handoff=Run /mcp and sign in"
has "next remaining" "$T/out" "remaining=2"
expect "next after a skip" 0 CN next "$T/conn/one" --skip design
has "next goes on to the next gap" "$T/out" "id=always-fails"
expect "next with everything skipped" 1 CN next "$T/conn/one" --skip design,always-fails
has "nothing left" "$T/out" "nothing left to set up"
expect "check a connected server" 0 CN check tracker "$T/conn/one"
expect "check a server needing auth" 1 CN check design "$T/conn/one"
has "check says auth" "$T/out" "auth"
expect "check an unknown id" 2 CN check nope "$T/conn/one"
expect "hint: a server that needs auth" 1 CN hint design "$T/conn/one"
has "hint names the state" "$T/out" "state=auth"
has "hint explains why /mcp shows nothing" "$T/out" "No MCP servers"
has "hint gives a second terminal route" "$T/out" "Route A"
has "hint gives a restart route" "$T/out" "claude --continue"
expect "hint: a connected server" 0 CN hint tracker "$T/conn/one"
has "hint says nothing to do" "$T/out" "Nothing to do."
expect "hint: a failing command check" 1 CN hint always-fails "$T/conn/one"
has "hint shows the next step" "$T/out" "Then: Fix it by hand"
expect "hint: an unknown id" 2 CN hint nope "$T/conn/one"
expect "hint: no pack" 3 CN hint design "$T/conn/three"
expect "other project: wiki missing" 1 CN status "$T/conn/two"
has "wiki is missing" "$T/out" "MISSING        wiki"
expect "hint: an unregistered server" 1 CN hint wiki "$T/conn/two"
has "hint offers the add command" "$T/out" "claude mcp add --transport http wiki https://wiki.other.test/mcp"
printf 'wiki: https://wiki.other.test/mcp (HTTP) - ✓ Connected\n' >>"$T/mcplist"
expect "other project: all connected" 0 CN status "$T/conn/two"
has "all connected" "$T/out" "1 of 1 connected."
expect "no pack for an unrelated remote" 3 CN status "$T/conn/three"
has "says so" "$T/out" "No connection pack for this project."
(cd "$T/conn/three" && CN link example) >"$T/out" 2>&1 && ok "link a pack by hand" || bad "link a pack by hand" "$(cat "$T/out")"
expect "a linked pack applies" 1 CN status "$T/conn/three"
has "linked pack is the example" "$T/out" "Pack: example"
expect "link an unknown pack" 2 CN link nope
(cd "$T/conn/three" && CN unlink) >"$T/out" 2>&1 && ok "unlink" || bad "unlink" "$(cat "$T/out")"
expect "unlinked: back to no pack" 3 CN status "$T/conn/three"
expect "no such folder" 2 CN status "$T/conn/missing"
printf 'wiki: https://wiki.other.test/mcp (HTTP) - ✗ Failed to connect\n' >"$T/mcplist"
expect "a registered server that is down" 1 CN status "$T/conn/two"
has "down is not connected" "$T/out" "NOT CONNECTED  wiki"
expect "hint: a registered server that is down" 1 CN hint wiki "$T/conn/two"
has "hint says it is not reachable" "$T/out" "not reachable"
printf 'tracker: https://tracker.example.test/mcp (HTTP) - ✓ Connected\ndesign: https://design.example.test/mcp (HTTP) - ⚠ Needs authentication\n' >"$T/mcplist"
CNG() { TT_CONNECTIONS_HOME="$T/connhome" TT_CLAUDE_BIN="$CF/fake-claude.sh" FAKE_CLAUDE_LIST="$T/mcplist" bash "$GD" "$@"; }
expect "guide connections reports gaps" 1 CNG connections "$T/conn/one"
has "guide shows the table" "$T/out" "NEEDS AUTH     design"
expect "guide connections: no pack is fine" 0 CNG connections "$T/conn/three"
has "guide says no pack" "$T/out" "No connection pack for this project."
expect "guide connections: no such folder" 2 CNG connections "$T/conn/missing"

# pack save: a machine-wide pack written from text on stdin
mkdir -p "$T/conn/four" && git -C "$T/conn/four" init -q
git -C "$T/conn/four" remote add origin https://nowhere.test/q/r.git
mkdir -p "$T/conn/bare" && git -C "$T/conn/bare" init -q
printf '# match: *\ngit-email\tcmd\tGit email\tgit config user.email\tgit config --global user.email "<email>"\t-\n' >"$T/all.pack"
expect "no pack for an unmatched remote before the save" 3 CN which "$T/conn/four"
expect "pack save from stdin" 0 CN pack save personal <"$T/all.pack"
has "save says where" "$T/out" "saved personal.pack"
has "save adds the name line" "$T/connhome/packs/personal.pack" "# name: personal"
has "list shows the saved pack" <(CN list) "personal"
expect "a catch-all pack applies to an unmatched remote" 0 CN which "$T/conn/four"
has "which names the catch-all" "$T/out" "personal"
expect "a catch-all pack applies to a repo with no remote" 0 CN which "$T/conn/bare"
expect "a specific pack still wins over the catch-all" 0 CN which "$T/conn/one"
has "which names the specific pack" "$T/out" "example"
hasnt "the catch-all does not shadow it" "$T/out" "personal"
expect "pack save of an existing name" 4 CN pack save personal <"$T/all.pack"
expect "pack save --replace" 0 CN pack save personal --replace <"$T/all.pack"
expect "pack save: bad name" 2 CN pack save Bad/Name <"$T/all.pack"
expect "pack save: no match line" 2 CN pack save nomatch <"$T/bad.pack"
expect "pack save: short row" 2 CN pack save short <"$T/bad2.pack"
printf '# match: *\nx\tcommand\tX\ttrue\t-\t-\n' >"$T/bad3.pack"
expect "pack save: unknown kind" 2 CN pack save kind <"$T/bad3.pack"
has "pack save names the kind problem" "$T/out" "kind is not mcp or cmd"
[ ! -f "$T/connhome/packs/kind.pack" ] && ok "a refused pack is not written" || bad "a refused pack is not written"
expect "guide pack save passes stdin through" 0 CNG pack save viaguide <"$T/all.pack"
expect "guide pack list" 0 CNG pack list
has "guide pack list shows it" "$T/out" "viaguide"
expect "guide pack: unknown mode" 2 CNG pack nope

echo "# plan-doc.sh"
PD="$core/tt-common/scripts/plan-doc.sh"
expect "plan-doc: the plan" 0 bash "$PD" "$G" New
has "plan-doc: under its name" "$T/out" "$G/New - Tech Plan.md"
expect "plan-doc: an older folder" 0 bash "$PD" "$G" Old
has "plan-doc: the old name, not the short summary" "$T/out" "$G/Old - Comprehensive Tech Plan.md"
mkdir -p "$T/pd"; printf -- '- **Mirrors revision:** 1\n' >"$T/pd/Sum - Tech Plan.md"
expect "plan-doc: a short summary alone is no plan" 1 bash "$PD" "$T/pd" Sum
expect "plan-doc: no plan" 1 bash "$PD" "$G" Nope
expect "plan-doc: usage" 2 bash "$PD" "$G"

echo "# workflow-state.sh"
WS="$core/tt-common/scripts/workflow-state.sh"
bash "$WS" --tsv "$G" >"$T/rows"
has "building row" "$T/rows" "Demo	primary	building	tt-execute		$G/Demo - Task Status.md	"
has "planning row" "$T/rows" "Draft	primary	planning	tt-adversarial-plan	resume	$G/Draft - Tech Plan.md	"
has "signed-off row" "$T/rows" "New	primary	signed-off	tt-task-breakdown		$G/New - Tech Plan.md	"
has "signed-off row, an older folder" "$T/rows" "Old	primary	signed-off	tt-task-breakdown		$G/Old - Comprehensive Tech Plan.md	"
has "review the plan alt row" "$T/rows" "Old	alt	signed-off	tt-tech-plan-review"
hasnt "no summary to keep in step" "$T/rows" "	warn	signed-off	"
has "exploring row" "$T/rows" "Ex	primary	exploring	tt-familiarise	resume	$G/.tt/Ex - Familiarisation/focus-log.md	"
has "write-up alt row" "$T/rows" "Ex	alt	exploring	tt-familiarisation-doc"
W2="$T/wstate"; mkdir -p "$W2/.tt/Dr - Task Breakdown"
printf -- '- **Status:** Signed off 2026-10-01 · **Revision:** 1\n' >"$W2/Dr - Tech Plan.md"
printf -- '- **Status:** Signed off 2026-10-01 · **Revision:** 1\n' >"$W2/Bd - Tech Plan.md"
: >"$W2/Bd - Task Breakdown.md"
printf -- '- **Status:** Signed off · **Revision:** 1\n' >"$W2/Fresh - Tech Plan.md"
: >"$W2/Fam - Familiarisation.md"
: >"$W2/Orph - Task Breakdown.md"
sed 's/^- State: .*/- State: Complete/' "$ST" >"$W2/Fin - Task Status.md"
bash "$WS" --tsv "$W2" >"$T/rows"
has "breakdown draft" "$T/rows" "Dr	primary	breakdown-draft	tt-task-breakdown"
has "breakdown, no status" "$T/rows" "Bd	primary	breakdown-written	tt-task-status"
has "ready to break down" "$T/rows" "Fresh	primary	signed-off	tt-task-breakdown"
has "explored" "$T/rows" "Fam	primary	explored	tt-adversarial-plan"
has "orphan breakdown" "$T/rows" "Orph	primary	breakdown-orphan	tt-task-status"
has "complete has no skill" "$T/rows" "Fin	primary	complete	-"
has "complete offers branch review" "$T/rows" "Fin	alt	complete	tt-branch-review"
expect "empty folder is exit 1" 1 bash "$WS" "$G/empty"
has "empty folder row" "$T/out" "/tt-adversarial-plan <idea, spec or ticket>"
expect "bad folder is exit 2" 2 bash "$WS" "$G/missing"
expect "no folder is exit 2" 2 bash "$WS"

echo "# tatty.sh"
TY="$core/tt-common/scripts/tatty.sh"
bash "$TY" quip >"$T/quip"
[ "$(wc -l <"$T/quip" | tr -d ' ')" = 1 ] && ! grep -q '^#' "$T/quip" && ok "one quip, not a comment" || bad "one quip, not a comment" "$(cat "$T/quip")"
TT_GUIDE_ASCII=1 bash "$TY" banner >"$T/banner"
has "banner is Tatty" "$T/banner" "Tatty"
grep -q '[^ -~]' "$T/banner" && bad "ASCII banner has no box characters" || ok "ASCII banner has no box characters"
expect "unknown tatty command" 2 bash "$TY" nope
TT_GUIDE_ASCII=1 bash "$TY" celebrate >"$T/celebrate"
has "celebrate is Tatty" "$T/celebrate" "Tatty"
has "celebrate has confetti" "$T/celebrate" "* . *"
grep -q '[^ -~]' "$T/celebrate" && bad "ASCII celebrate has no box characters" || ok "ASCII celebrate has no box characters"

echo "# workflow.sh"
WF="$eng/tt-workflow/scripts/workflow.sh"
export TT_WORKFLOW_HOME="$T/wfhome"
mkdir -p "$T/wf proj/feature a" "$T/other"
(cd "$T/wf proj" && git init -q)
wf() { (cd "$T/wf proj" && bash "$WF" "$@"); }
expect "nothing linked" 0 wf start
has "start says none linked" "$T/out" "No folder linked"
expect "state with no link" 1 wf state
expect "link a folder" 0 wf link "$T/wf proj/feature a"
expect "start shows the link" 0 wf start
has "start shows the folder" "$T/out" "Linked folder: "
has "start shows the state" "$T/out" "No tt documents in"
mkdir -p "$T/wf proj/done a"
printf '# Status\n- State: Complete\n- Progress: 1 of 1 units Done\n' >"$T/wf proj/done a/Done A - Task Status.md"
wf link "$T/wf proj/done a" >/dev/null
TT_GUIDE_ASCII=1 wf start >"$T/out" 2>&1
has "a finished feature gets the party Tatty" "$T/out" "* . *"
has "and still says it is built and validated" "$T/out" "built and validated"
wf link "$T/wf proj/feature a" >/dev/null
TT_GUIDE_ASCII=1 wf start >"$T/out" 2>&1
hasnt "an unfinished feature gets the plain Tatty" "$T/out" "* . *"
expect "link replaces" 0 wf link "$T/other"
[ "$(wc -l <"$TT_WORKFLOW_HOME/links.tsv" | tr -d ' ')" = 1 ] && ok "one row per project" || bad "one row per project"
(cd "$T/other" && git init -q && bash "$WF" link "$T/wf proj" >/dev/null)
[ "$(wc -l <"$TT_WORKFLOW_HOME/links.tsv" | tr -d ' ')" = 2 ] && ok "projects kept apart" || bad "projects kept apart"
expect "link a missing folder" 2 wf link "$T/nowhere"
expect "new creates and links" 0 wf new "$T/wf proj" "Feature B"
has "new prints the prefix" "$T/out" "Prefix: Feature B"
[ -d "$T/wf proj/Feature B" ] && ok "new made the folder" || bad "new made the folder"
expect "state follows the new link" 0 wf state
has "state names the new folder" "$T/out" "Feature B"
echo x >"$T/wf proj/Feature B/file.txt"
expect "new refuses a non-empty folder" 2 wf new "$T/wf proj" "Feature B"
expect "new refuses a bad name" 2 wf new "$T/wf proj" "a/b"
expect "new refuses a missing parent" 2 wf new "$T/nowhere" "X"
rm -rf "$T/wf proj/Feature B"
expect "stale link is reported" 2 wf state
has "stale link message" "$T/out" "linked folder is missing"
expect "unlink" 0 wf unlink
expect "unlink again" 1 wf unlink
echo "# lite.sh (its own link)"
LITE="$eng/tt-workflow-lite/scripts/lite.sh"
lw() { (cd "$T/wf proj" && bash "$LITE" "$@"); }
expect "lite: nothing linked, whatever tt-workflow links" 1 lw state
wf link "$T/wf proj/feature a" >/dev/null
expect "lite: still nothing linked" 1 lw state
expect "lite: link a folder" 0 lw link "$T/wf proj/feature a"
[ -f "$TT_WORKFLOW_HOME/lite-links.tsv" ] && ok "lite keeps its own links file" || bad "lite keeps its own links file"
expect "lite: new folder" 0 lw new "$T/wf proj" "Lite B"
expect "lite: an empty task folder" 0 lw state
has "lite: asks bug or feature" "$T/out" "a new task: is it a bug or a feature?"
hasnt "lite: no full-pipeline suggestion" "$T/out" "tt-adversarial-plan"
expect "tt-workflow's link is untouched" 0 wf state
has "tt-workflow still on its folder" "$T/out" "No tt documents in"
rm -rf "$T/wf proj/Lite B"
lw unlink >/dev/null; wf unlink >/dev/null

echo "# lite brief: lite-index.sh and lite-check.sh"
LF="$root/tools/fixtures/lite"
mkdir -p "$T/lrepo/src" && (cd "$T/lrepo" && git init -q -b feature/farewell && git config core.autocrlf false && echo 'exit 0' >build.sh &&
	echo 'echo hello' >src/greet.sh && git add . && git -c user.email=t@t -c user.name=t commit -qm init)
mkdir -p "$T/lite"
LB="$T/lite/Farewell - Lite Brief.md"; LS="$T/lite/Farewell - Task Status.md"; LR="$T/lite/.tt/Farewell - Task Status"
sed "s#REPO#$T/lrepo#g" "$LF/Farewell - Lite Brief.md" >"$LB"
expect "the fixture brief is clean" 0 bash "$S/lite-check.sh" "$LB"
expect "tables are up to date" 0 bash "$S/lite-index.sh" --check "$LB"
awk '/^## Work Units/ { s = 1 } /^## WU1/ { s = 0 } !s' "$LB" >"$T/lite/notables.md"
expect "missing tables are flagged" 1 bash "$S/lite-index.sh" --check "$T/lite/notables.md"
expect "lite-index writes them" 0 bash "$S/lite-index.sh" "$T/lite/notables.md"
cmp -s "$LB" "$T/lite/notables.md" && ok "regenerated tables match the written ones" || bad "regenerated tables match the written ones"
sed 's/$/\r/' "$LB" >"$T/lite/crlf.md"; awk '/^## Work Units/ { s = 1 } /^## WU1/ { s = 0 } !s' "$T/lite/crlf.md" >"$T/lite/crlf2.md"
expect "lite-index on a CRLF brief" 0 bash "$S/lite-index.sh" "$T/lite/crlf2.md"
[ "$(grep -c $'\r$' "$T/lite/crlf2.md")" = "$(wc -l <"$T/lite/crlf2.md" | tr -d ' ')" ] && ok "CRLF kept on every line" || bad "CRLF kept on every line"
lc() { sed "$2" "$LB" >"$T/lite/bad.md"; expect "lite-check: $1" 1 bash "$S/lite-check.sh" "$T/lite/bad.md"; }
lc "an Agent card with no Files" '/^- new `src\/farewell.sh`/d'; has "names the card" "$T/out" "card T01: an Agent card needs Files"
lc "a checks line for a missing item" 's/^2 | nonempty/9 | nonempty/'; has "names the line" "$T/out" "checks line 9 names no Validation item"
lc "a checks line for an engineer item" 's/^2 | nonempty/3 | nonempty/'; has "engineer item" "$T/out" "only the engineer checks"
lc "an uncited acceptance item" 's/ (A1) (Agent)/ (Agent)/'; has "names the item" "$T/out" "acceptance A1 is not cited"
lc "an ID inside a code fence" 's/^1 | ok | bash build.sh/1 | ok | bash build.sh # T07/'; has "ID in code" "$T/out" "planning ID in a code block"
lc "an unknown executor" 's/\*\*Executor\*\* | Agent/**Executor** | Robot/'; has "executor" "$T/out" "Executor must be Agent or Engineer"
lc "a dependency on a missing card" 's/\*\*Depends on\*\* | T01/**Depends on** | T09/'; has "dependency" "$T/out" "T09, which is not a card"
lc "no Build check" '/Build check/d'; has "build check" "$T/out" "no **Build check:**"
lc "a stale Task Map" 's/| T02 | Look at the farewell in the tool | Engineer/| T02 | Look at it | Engineer/'; has "stale" "$T/out" "out of date"
lc "a leftover marker" 's/^None\.$/TODO/'; has "marker" "$T/out" "leftover marker"
expect "lite-check: not a file" 2 bash "$S/lite-check.sh" "$T/lite/none.md"
sed 's/^1 | ok | bash build.sh/1 | ok | bash build.sh # T07/' "$LB" >"$T/lite/Spaced - Lite Brief.md"
expect "lite-check: an ID in a code fence, in a file name with spaces" 1 bash "$S/lite-check.sh" "$T/lite/Spaced - Lite Brief.md"
has "the hit is reported" "$T/out" "planning ID in a code block: T07"
{ printf -- '---
tags: [x]
---
'; cat "$LB"; } >"$T/lite/fm.md"
expect "lite-check: YAML front matter before the title" 0 bash "$S/lite-check.sh" "$T/lite/fm.md"
{ printf -- '# Tags
#a
---
'; cat "$LB"; } >"$T/lite/tags.md"
expect "lite-check: a tag block before the title" 0 bash "$S/lite-check.sh" "$T/lite/tags.md"
lc "a title that isn't a Lite Brief" '1s/.*/# Farewell: Task Breakdown/'; has "title" "$T/out" "the title must read"

echo "# the tt-execute scripts on a Lite Brief"
expect "status-init with a label" 0 bash "$S/status-init.sh" --label "Lite Brief" "$LB" "$LS"
has "documents line" "$LS" "**Documents:** [Lite Brief](Farewell%20-%20Lite%20Brief.md) · Repo"
hasnt "no second label" "$LS" "Lite Brief [Lite Brief]"
has "boards from the brief" "$LS" "| T02 | Look at the farewell in the tool | Engineer | WU1 | T01 | Todo | |"
expect "the status is consistent" 0 bash "$S/status-counts.sh" "$LS"
expect "execute-load reads the brief" 0 bash "$S/execute-load.sh" "$LS" "$LB"
has "load: the unit" "$T/out" "==== unit: WU1"
has "load: the checks block" "$T/out" "2 | nonempty | bash src/farewell.sh"
expect "preflight: a brief read at its own revision" 0 bash "$S/continue-preflight.sh" "$LS" "$LB" --plan "$LB"
has "preflight: the brief is unchanged" "$T/out" "plan: brief revision 1 (unchanged)"
has "the new status records Brief read" "$LS" "Brief read: revision 1, "
expect "plan-read get on a lite status" 0 bash "$S/plan-read.sh" get "$LS"
sed '/^Brief read:/d' "$LS" >"$T/lite/older-status.md"
expect "preflight: an older lite status" 0 bash "$S/continue-preflight.sh" "$T/lite/older-status.md" "$LB" --plan "$LB"
has "an older status is not checked" "$T/out" "plan: not checked (the document is its own plan)"
cp "$LS" "$T/lite/rev-status.md"
sed 's/\*\*Revision:\*\* 1/**Revision:** 2/' "$LB" >"$T/lite/rev-brief.md"
expect "preflight: a revised brief" 1 bash "$S/continue-preflight.sh" "$T/lite/rev-status.md" "$T/lite/rev-brief.md" --plan "$T/lite/rev-brief.md" --touched WU1
has "drift against Brief read" "$T/out" "plan: brief revision 1 -> 2 (drift)"
has "a hold for the unanswered unit" "$T/out" "plan-hold: WU1 has no answer for revision 2"
hasnt "no drift brief for a lite brief" "$T/out" "run the plan-drift brief"
expect "answer for a lite unit" 0 bash "$S/status-record.sh" "$T/lite/rev-status.md" answer --unit WU1 --revision 2 --answer accepted
expect "preflight: the lite unit is answered" 1 bash "$S/continue-preflight.sh" "$T/lite/rev-status.md" "$T/lite/rev-brief.md" --plan "$T/lite/rev-brief.md" --touched WU1
hasnt "no hold once answered" "$T/out" "plan-hold"
has "drift is still reported" "$T/out" "plan: brief revision 1 -> 2 (drift)"
expect "plan-read set on a lite status" 0 bash "$S/plan-read.sh" set "$T/lite/rev-status.md" 2
has "Brief read moved" "$T/lite/rev-status.md" "Brief read: revision 2, "
expect "preflight: the moved baseline" 0 bash "$S/continue-preflight.sh" "$T/lite/rev-status.md" "$T/lite/rev-brief.md" --plan "$T/lite/rev-brief.md"
has "the revised brief is now unchanged" "$T/out" "plan: brief revision 2 (unchanged)"
expect "handoff for T01" 0 bash "$S/handoff.sh" "$LB" "$LS" T01 --run "$LR" --plan "$LB" --base-sha abc1234
has "handoff names the task" "$T/out" "Implement exactly one task: T01 — Add the farewell."
has "handoff names the unit" "$T/out" "work unit WU1 — Say goodbye"
has "handoff gives the build check" "$T/out" "Build check: \`bash build.sh\`"
mkdir -p "$LR/results"
expect "snapshot" 0 bash "$S/task-files.sh" snapshot "$LB" "$LR" T01
expect "start T01" 0 bash "$S/status-set.sh" "$LS" T01 "In Progress"
echo 'echo goodbye' >"$T/lrepo/src/farewell.sh"
expect "scope check" 0 bash "$S/task-files.sh" diff "$LB" "$LR" T01
bash "$S/result-scaffold.sh" "$LB" T01 --run "$LR" >"$LR/results/T01.md"
has "scaffold lists the card file" "$LR/results/T01.md" "- new \`src/farewell.sh\`"
expect "log refuses unfilled markers" 2 bash "$S/status-log.sh" "$LS" "$LR/results/T01.md"
cat >"$LR/results/T01.md" <<'EOF'
# Result: T01 — Add the farewell

- Task status: implemented
- Validation: Deferred to WU1

## Files Modified
- new `src/farewell.sh`: prints the farewell

## Summary
Wrote it.

## To validate
1. Run `bash src/farewell.sh` → expect goodbye.

## Follow-up Concerns
none

## Risks
- none

## Improvements
none

## Critical Decision
none
EOF
expect "log T01" 0 bash "$S/status-log.sh" "$LS" "$LR/results/T01.md"
bash "$S/status-set.sh" "$LS" T02 "In Progress" >/dev/null
expect "T02 implemented" 0 bash "$S/status-set.sh" "$LS" T02 Implemented
expect "unit ready" 0 bash "$S/status-set.sh" "$LS" WU1 "Ready to Validate"
expect "run the unit's checks" 0 bash "$S/run-checks.sh" "$LB" WU1 "$LR/validation/WU1-attempt1" --why "first run"
has "build passed" "$T/out" "passed	bash build.sh"
expect "record the attempt" 0 bash "$S/status-record.sh" "$LS" validation WU1 --file "$LR/validation/WU1-attempt1/attempt.md"
expect "engineer checklist" 0 bash "$S/validation-checklist.sh" "$LB" "$LS" WU1
has "checklist: the engineer's check" "$T/out" "The farewell looks right in the tool"
expect "engineer check passes" 0 bash "$S/status-record.sh" "$LS" check WU1 3 passed --evidence "saw goodbye"
expect "unit done" 0 bash "$S/status-set.sh" "$LS" WU1 Done
has "all complete" "$LS" "- State: Complete"
expect "no planning IDs in the written code" 0 bash "$S/check-planning-ids.sh" --repo "$T/lrepo" "$T/lrepo/src/farewell.sh"

echo "# workflow-state.sh: the lite route"
L2="$T/lstate"; mkdir -p "$L2/.tt/A - Familiarisation" "$L2/.tt/B - Familiarisation" "$L2/.tt/C - Debug" "$L2/.tt/D - Debug" "$L2/.tt/E - Debug"
printf -- '- **Mode:** lite\n- **Status:** Focus confirmed 2026-10-12\n' >"$L2/.tt/A - Familiarisation/focus-log.md"
printf -- '- **Mode:** lite\n- **Status:** Exploring\n  (later: `Focus confirmed <date>`)\n' >"$L2/.tt/B - Familiarisation/focus-log.md"
printf -- '- **Status:** Debugging · **Next:** x\n' >"$L2/.tt/C - Debug/debug-log.md"
printf -- '- **Status:** Root cause confirmed 2026-10-12 · **Next:** -\n' >"$L2/.tt/D - Debug/debug-log.md"
printf -- '- **Status:** Unresolved 2026-10-12\n' >"$L2/.tt/E - Debug/debug-log.md"
: >"$L2/F - Debug Report.md"; : >"$L2/G - Lite Brief.md"; : >"$L2/H - Lite Brief.md"
cp "$ST" "$L2/H - Task Status.md"
bash "$WS" --tsv "$L2" >"$T/rows"
has "lite focus confirmed" "$T/rows" "A	primary	lite-focus	tt-lite-brief		$L2/.tt/A - Familiarisation/focus-log.md	"
has "lite focus not confirmed" "$T/rows" "B	primary	exploring	tt-familiarise	resume"
hasnt "no write-up offered for a lite exploration" "$T/rows" "B	alt	exploring	tt-familiarisation-doc"
has "debugging" "$T/rows" "C	primary	debugging	tt-debug	resume	$L2/.tt/C - Debug/debug-log.md	"
has "root cause confirmed: the report" "$T/rows" "D	primary	debug-done	tt-debug-doc"
has "root cause confirmed: or fix it" "$T/rows" "D	alt	debug-done	tt-lite-brief"
has "unresolved: the report" "$T/rows" "E	primary	debug-done	tt-debug-doc"
hasnt "unresolved: no fix offered" "$T/rows" "E	alt"
has "report written" "$T/rows" "F	primary	debugged	-"
has "lite brief, not started" "$T/rows" "G	primary	lite-brief	tt-execute-lite		$L2/G - Lite Brief.md	"
has "building a lite brief" "$T/rows" "H	primary	building	tt-execute-lite		$L2/H - Lite Brief.md	"
hasnt "not tt-execute" "$T/rows" "H	primary	building	tt-execute	"
printf -- '- **Status:** Root cause confirmed 2026-10-12 · **Next:** - · Documented 2026-10-12: x
' >"$L2/.tt/C - Debug/debug-log.md"
: >"$L2/C - Debug Report.md"
mkdir -p "$L2/.tt/J - Debug" "$L2/.tt/K - Debug"
printf -- '- **Status:** Unresolved 2026-10-12 · **Next:** - · Documented 2026-10-12: x
' >"$L2/.tt/J - Debug/debug-log.md"; : >"$L2/J - Debug Report.md"
printf -- '- **Status:** Root cause confirmed 2026-10-12 · **Next:** -
' >"$L2/.tt/K - Debug/debug-log.md"; : >"$L2/K - Lite Brief.md"
bash "$WS" --tsv "$L2" >"$T/rows"
has "documented keeps the outcome: the fix is offered" "$T/rows" "C	alt	debugged	tt-lite-brief"
has "unresolved and written up" "$T/rows" "J	primary	debugged	-"
hasnt "unresolved: no fix offered" "$T/rows" "J	alt"
has "a brief before the write-up: the report is still offered" "$T/rows" "K	alt	debug-done	tt-debug-doc"

echo "# debug-doc.sh and debug-temp.sh"
DT="$T/dbg"; mkdir -p "$DT"
sed "s#FOLDER#$DT#" "$LF/Slow - debug-log.md" >"$DT/log.md"
expect "a finished log is complete" 0 bash "$S/debug-doc.sh" --check "$DT/log.md"
expect "render the report" 0 bash "$S/debug-doc.sh" "$DT/log.md" "$DT/Slow - Debug Report.md"
has "outcome" "$DT/Slow - Debug Report.md" "**Outcome:** Root cause found"
has "the root cause" "$DT/Slow - Debug Report.md" "prints the name variable without a fallback"
has "what it wasn't" "$DT/Slow - Debug Report.md" "| The caller passes an empty string (engineer's) |"
has "log path from the prefix" "$DT/Slow - Debug Report.md" ".tt/Slow - Debug/debug-log.md"
has "temporary edits removed" "$DT/Slow - Debug Report.md" "has been removed"
expect "the report is not overwritten" 2 bash "$S/debug-doc.sh" "$DT/log.md" "$DT/Slow - Debug Report.md"
expect "references in the report check out" 0 bash "$S/verify-refs.sh" --repo "$T/lrepo" --worktree --only-problems "$DT/Slow - Debug Report.md"
dd() { sed "$2" "$DT/log.md" >"$DT/bad.md"; expect "debug-doc: $1" 1 bash "$S/debug-doc.sh" --check "$DT/bad.md"; }
dd "a draft In short" 's/^The greeting script prints/(draft) The greeting script prints/'; has "draft" "$T/out" "still marked (draft)"
dd "an unfinished status" 's/Root cause confirmed 2026-10-12/Debugging/'; has "status" "$T/out" "a finished Status"
dd "a temporary edit left" 's/| yes |$/| no |/'; has "left" "$T/out" "temporary edit not removed"
dd "no root cause text" '/^`src\/greet.sh:1` prints/d'; has "root cause" "$T/out" "the Root cause section"
dd "no Root cause hypothesis" 's/| Root cause |/| Supported |/'; has "hypothesis" "$T/out" "Status \"Root cause\""
sed 's/Root cause confirmed 2026-10-12/Unresolved 2026-10-12/; /^`src\/greet.sh:1` prints/d; s/| Root cause |/| Supported |/' "$DT/log.md" >"$DT/unres.md"
expect "an unresolved log is complete" 0 bash "$S/debug-doc.sh" "$DT/unres.md" "$DT/unres-report.md"
has "unresolved outcome" "$DT/unres-report.md" "**Outcome:** Unresolved"
has "where it stands" "$DT/unres-report.md" "## Where it stands"
mkdir -p "$T/dtrepo/.tt" && (cd "$T/dtrepo" && git init -q && echo 'echo hi' >a.sh && git add a.sh && git -c user.email=t@t -c user.name=t commit -qm i)
echo 'echo dbg # TT-DEBUG-TEMP' >"$T/dtrepo/b.sh"; echo 'the marker TT-DEBUG-TEMP' >"$T/dtrepo/.tt/log.md"
expect "debug-temp finds an untracked line" 1 bash "$S/debug-temp.sh" check "$T/dtrepo"
has "names the file" "$T/out" "b.sh:1:"
hasnt "ignores .tt" "$T/out" ".tt/log.md"
expect "debug-temp list never fails" 0 bash "$S/debug-temp.sh" list "$T/dtrepo"
rm "$T/dtrepo/b.sh"
expect "debug-temp clean" 0 bash "$S/debug-temp.sh" check "$T/dtrepo"
echo 'TT-DEBUG-TEMP in a cell' >"$T/dtrepo/Slow - Debug Report.md"
expect "debug-temp ignores a Debug Report" 0 bash "$S/debug-temp.sh" check "$T/dtrepo"

echo "# new-session.sh"
NS="$S/new-session.sh"
if command -v claude >/dev/null 2>&1; then
	expect "print the command" 0 bash "$NS" --print "$T" '/tt-execute-lite "a b.md"'
	has "shows the command" "$T/out" "claude '/tt-execute-lite \"a b.md\"'"
	expect "no such folder" 2 bash "$NS" --print "$T/none" "x"
else
	ok "new-session.sh needs the claude command (skipped)"
fi
expect "new-session usage" 2 bash "$NS"
if command -v claude >/dev/null 2>&1; then
	expect "print the command with a name" 0 bash "$NS" --print --name "Feat : Scope" "$T" '/tt-workflow'
	has "shows the name" "$T/out" "claude -n 'Feat : Scope' '/tt-workflow'"
	expect "print a quote in the name" 0 bash "$NS" --print --name "Bob's : Scope" "$T" '/tt-workflow'
	has "quote survives" "$T/out" "-n 'Bob'\\''s : Scope'"
fi
expect "name needs a value" 2 bash "$NS" --name
expect "model must be a plain word" 2 bash "$NS" --print --model "a b" "$T" x
expect "effort needs a value" 2 bash "$NS" --effort
if command -v claude >/dev/null 2>&1; then
	expect "print the command with a model and effort" 0 bash "$NS" --print --name "Feat : Scope" --model opus --effort high "$T" '/tt-workflow'
	has "flags come before the name" "$T/out" "claude --model opus --effort high -n 'Feat : Scope' '/tt-workflow'"
	expect "an inherit value adds no flag" 0 bash "$NS" --print --model - --effort high "$T" '/tt-workflow'
	has "only the effort flag" "$T/out" "claude --effort high '/tt-workflow'"
fi

echo "# workflow-state.sh: the stage column"
bash "$WS" --tsv "$G" >"$T/rows"
stage_is() { awk -F'\t' -v p="$2" -v k="$3" -v want="$4" '$1 == p && $2 == k { found = 1; got = $9 } END { exit !(found && got == want) }' "$1" && ok "stage: $5" || bad "stage: $5" "$(grep "^$2	$3" "$1")"; }
stage_is "$T/rows" Demo primary Build "building"
stage_is "$T/rows" Draft primary "Scope & Constraints" "a draft plan names its open stage"
stage_is "$T/rows" Old primary "Task Breakdown" "signed off"
stage_is "$T/rows" Ex primary Familiarise "exploring"
bash "$WS" --tsv "$W2" >"$T/rows"
stage_is "$T/rows" Dr primary "Task Breakdown" "breakdown draft"
stage_is "$T/rows" Fam primary Planning "explored"
stage_is "$T/rows" Fin primary "" "complete has no stage"
bash "$WS" --tsv "$L2" >"$T/rows"
stage_is "$T/rows" A primary "Lite Brief" "lite exploration done"
stage_is "$T/rows" D primary "Debug Report" "debug finished"
stage_is "$T/rows" F primary Fix "debugged"
stage_is "$T/rows" G primary Build "lite brief"

echo "# stages.sh"
STG="$S/stages.sh"
SF="$T/stg"; mkdir -p "$SF"
# row_is <key> <column: on|locked> <want> <name>: that stage's field in the last show --tsv
row_is() { awk -F'\t' -v k="$1" -v c="$2" -v want="$3" '$1 == k { got = (c == "on") ? $4 : $5; found = 1 } END { exit !(found && got == want) }' "$T/rows" && ok "stages: $4" || bad "stages: $4" "$(grep "^$1	" "$T/rows")"; }
show_rows() { bash "$STG" show --tsv "$1" >"$T/rows"; }
show_rows "$SF"
row_is explore on on "a new folder includes every stage"
row_is explore locked 0 "explore can change in a new folder"
row_is debug on on "a new folder includes debug"
row_is debug locked 0 "debug can change in a new folder"
row_is merge on on "a new folder includes merge"
row_is merge locked 0 "merge can change in a new folder"
row_is requirements locked 1 "requirements cannot be left out"
row_is build locked 0 "build can be left out"
expect "leave out scope" 0 bash "$STG" set "$SF" scope off
has "profile written" "$SF/.tt/workflow-stages.tsv" "scope	off"
show_rows "$SF"; row_is scope on off "scope shows as off"
expect "leaving scope out twice is fine" 0 bash "$STG" set "$SF" scope off
expect "requirements cannot be left out" 1 bash "$STG" set "$SF" requirements off
has "says why" "$T/out" "Always included"
expect "an unknown stage" 1 bash "$STG" set "$SF" nonsense off
expect "a bad value" 2 bash "$STG" set "$SF" scope maybe
expect "scope back in" 0 bash "$STG" set "$SF" scope on
[ ! -e "$SF/.tt/workflow-stages.tsv" ] && ok "an all-on profile is no file" || bad "an all-on profile is no file"
expect "plan off is the lite route" 0 bash "$STG" set "$SF" plan off
show_rows "$SF"
row_is breakdown on on "breakdown is separate from plan"
row_is approach on off "planning stages are off with plan"
row_is approach locked 0 "and is not locked"
row_is explore on on "explore does not depend on plan"
expect "check of a good profile" 0 bash "$STG" check "$SF"
expect "plan back on" 0 bash "$STG" set "$SF" plan on
show_rows "$SF"; row_is breakdown on on "breakdown is still on"
printf 'plan\toff\n' >"$SF/.tt/workflow-stages.tsv"
expect "check: plan off with breakdown on" 0 bash "$STG" check "$SF"
printf 'build\toff\n' >"$SF/.tt/workflow-stages.tsv"
expect "check: build can be left out" 0 bash "$STG" check "$SF"
printf 'design\toff\n' >"$SF/.tt/workflow-stages.tsv"
expect "check: design left out" 1 bash "$STG" check "$SF"
rm -f "$SF/.tt/workflow-stages.tsv"
# a folder that has started can change route
mkdir -p "$T/stg-lite"; cp "$LF/Farewell - Lite Brief.md" "$T/stg-lite/"
expect "plan can change once work has started" 0 bash "$STG" set "$T/stg-lite" plan off
# a draft plan: the Stages table follows the profile and keeps its CRLFs
mkdir -p "$T/stg-draft"; DP="$T/stg-draft/Dr - Tech Plan.md"
printf -- '- **Status:** Draft · **Stage:** Scope\r\n\r\n**Stages**\r\n\r\n| Stage | Status | Output | Challenges |\r\n|---|---|---|---|\r\n| Familiarisation | Skipped | n/a | |\r\n| Requirements | Closed | R | |\r\n| Scope & Constraints | In progress | S | |\r\n| Approach | Not started | A | |\r\n| Whole plan | Not started | w | |\r\n' >"$DP"
expect "leave out approach in a draft" 0 bash "$STG" set "$T/stg-draft" approach off
has "the row is skipped" "$DP" "| Approach | Skipped: not selected | A | |"
[ "$(tr -cd '\r' <"$DP" | wc -c | tr -d ' ')" = "$(wc -l <"$DP" | tr -d ' ')" ] && ok "CRLFs kept" || bad "CRLFs kept"
expect "scope can be left out once it has started" 0 bash "$STG" set "$T/stg-draft" scope off
has "its started row is not rewritten" "$DP" "| Scope & Constraints | In progress | S | |"
expect "scope back in" 0 bash "$STG" set "$T/stg-draft" scope on
expect "approach back in" 0 bash "$STG" set "$T/stg-draft" approach on
has "the row is back" "$DP" "| Approach | Not started | A | |"
expect "leave out the whole-plan challenge" 0 bash "$STG" set "$T/stg-draft" whole-plan off
bash "$WS" --tsv "$T/stg-draft" >"$T/rows"
stage_is "$T/rows" Dr primary "Scope & Constraints" "a left-out stage is not the open one"
# review left out: no review alt on a finished build
mkdir -p "$T/stg-fin"; cp "$W2/Fin - Task Status.md" "$T/stg-fin/"
bash "$WS" --tsv "$T/stg-fin" >"$T/rows"; grep -q "tt-branch-review" "$T/rows" && ok "review is offered" || bad "review is offered"
bash "$STG" set "$T/stg-fin" review off >/dev/null
bash "$WS" --tsv "$T/stg-fin" >"$T/rows"; grep -q "tt-branch-review" "$T/rows" && bad "no review once left out" || ok "no review once left out"
# the full entry points a lite-profile folder at the lite route
mkdir -p "$T/stg-new"; bash "$STG" set "$T/stg-new" plan off >/dev/null
TT_WORKFLOW_HOME="$T/wfhome-stg" expect "state of a lite-profile folder" 0 bash "$WF" state "$T/stg-new"
has "points at the lite route" "$T/out" "/tt-workflow-lite"
# every stage that can change does, at every phase of a feature's life
PH="$T/stg-phases"
mkdir -p "$PH/empty" "$PH/planning" "$PH/signed-off" "$PH/building" "$PH/complete"
printf -- '- **Status:** Draft · **Stage:** Scope\r\n\r\n**Stages**\r\n\r\n| Stage | Status | Output | Challenges |\r\n|---|---|---|---|\r\n| Requirements | Closed | R | |\r\n| Scope & Constraints | In progress | S | |\r\n' >"$PH/planning/Ph - Tech Plan.md"
printf -- '- **Status:** Signed off 2026-10-01 · **Revision:** 1\n' >"$PH/signed-off/Ph - Tech Plan.md"
cp "$G/Demo - Task Status.md" "$PH/building/"
sed 's/^- State: .*/- State: Complete/' "$G/Demo - Task Status.md" >"$PH/complete/Demo - Task Status.md"
for ph in planning signed-off building complete; do
	bash "$WS" --tsv "$PH/$ph" >"$T/rows"
	awk -F'\t' -v p="$ph" '$2 == "primary" && $3 == p { f = 1 } END { exit !f }' "$T/rows" && ok "phase fixture: $ph" || bad "phase fixture: $ph" "$(cat "$T/rows")"
done
for ph in empty planning signed-off building complete; do
	for k in explore debug plan breakdown build review merge scope approach whole-plan; do
		expect "$ph: $k off" 0 bash "$STG" set "$PH/$ph" "$k" off
		expect "$ph: $k back on" 0 bash "$STG" set "$PH/$ph" "$k" on
	done
	for k in requirements design signoff; do
		expect "$ph: $k cannot be left out inside a plan" 1 bash "$STG" set "$PH/$ph" "$k" off
	done
done

echo "# stages.sh skip-challenge"
# an older folder: the draft plan under the name it had before the rename
mkdir -p "$T/stg-skip"; SP="$T/stg-skip/Sk - Comprehensive Tech Plan.md"
skip_plan() { printf -- '- **Status:** Draft · **Stage:** Requirements\r\n\r\n**Stages**\r\n\r\n| Stage | Status | Output | Challenges |\r\n|---|---|---|---|\r\n| Familiarisation | Skipped | n/a | |\r\n| Requirements | Challenge pending | R | |\r\n| Scope & Constraints | Not started | S | |\r\n| Approach | Not started | A | |\r\n| Technical Design | Not started | T | |\r\n| Whole plan | Not started | w | |\r\n' >"$SP"; }
skip_plan
expect "skip-challenge --check: a pending challenge can be skipped" 0 bash "$STG" skip-challenge --check "$T/stg-skip" requirements
has "--check changes nothing" "$SP" "| Requirements | Challenge pending | R | |"
expect "a stage whose challenge isn't pending" 1 bash "$STG" skip-challenge "$T/stg-skip" scope
has "says why" "$T/out" "not pending"
expect "a stage with no challenge" 1 bash "$STG" skip-challenge "$T/stg-skip" signoff
expect "an unknown stage" 1 bash "$STG" skip-challenge "$T/stg-skip" nonsense
expect "no draft plan, nothing to skip" 1 bash "$STG" skip-challenge "$SF" requirements
expect "skip the requirements challenge" 0 bash "$STG" skip-challenge "$T/stg-skip" requirements "no time | really"
has "the row says it was skipped, with the reason" "$SP" "| Requirements | Closed (challenge skipped: no time  really) | R | |"
[ "$(tr -cd '\r' <"$SP" | wc -c | tr -d ' ')" = "$(wc -l <"$SP" | tr -d ' ')" ] && ok "skip-challenge keeps the CRLFs" || bad "skip-challenge keeps the CRLFs"
expect "skipped twice" 1 bash "$STG" skip-challenge "$T/stg-skip" requirements
expect "skip-challenge needs a stage" 2 bash "$STG" skip-challenge "$T/stg-skip"

echo "# breaks.sh"
BRK="$S/breaks.sh"
expect "mode: chat unless asked" 0 bash "$BRK" mode
has "chat" "$T/out" "chat"
TT_BREAK=elsewhere expect "mode: elsewhere" 0 bash "$BRK" mode
has "elsewhere" "$T/out" "elsewhere"
TT_BREAK=nonsense expect "an unknown mode is chat" 0 bash "$BRK" mode
has "still chat" "$T/out" "chat"
expect "no command" 2 bash "$BRK"
expect "a folder that isn't there" 2 bash "$BRK" show "$T/nope"
BF="$T/brk-plan"; mkdir -p "$BF"; SP="$BF/Br - Tech Plan.md"; skip_plan
export TT_EVENTS_HOME="$T/ev-brk"; BL="$TT_EVENTS_HOME/events.jsonl"
expect "nothing waiting: show prints nothing" 0 bash "$BRK" show --tsv "$BF"
[ ! -s "$T/out" ] && ok "and says nothing" || bad "and says nothing"
expect "take with nothing recorded" 0 bash "$BRK" take "$BF"
has "none" "$T/out" "none"
expect "answer with nothing waiting" 1 bash "$BRK" answer "$BF" continue
expect "wait needs its words" 2 bash "$BRK" wait "$BF" --kind challenge --step requirements
expect "wait with an unknown kind" 2 bash "$BRK" wait "$BF" --kind nonsense --step requirements --label x
expect "wait before a challenge" 0 bash "$BRK" wait "$BF" --kind challenge --step requirements --label "the Requirements challenge" --prefix Br --skill tt-adversarial-plan
has "it says what it waits for" "$T/out" "waiting: the Requirements challenge"
bash "$BRK" show --tsv "$BF" >"$T/o2"
has "show: the line" "$T/o2" "waiting	challenge	requirements	the Requirements challenge	1		"
has "the wait is in the ledger" "$BL" '"event":"workflow.waiting"'
has "keyed by what it waits for" "$BL" '"qualifier":"challenge:requirements"'
expect "take before an answer" 0 bash "$BRK" take "$BF"
has "keeps waiting" "$T/out" "waiting"
[ -f "$BF/.tt/break" ] && ok "and keeps the wait" || bad "and keeps the wait"
expect "answer: skip the challenge" 0 bash "$BRK" answer "$BF" skip
has "the row says it was skipped" "$SP" "| Requirements | Closed (challenge skipped: skipped by the engineer) | R | |"
has "and the stage's close is in the ledger" "$BL" '"event":"plan.requirements_closed"'
expect "a second answer" 1 bash "$BRK" answer "$BF" continue
expect "take the answer" 0 bash "$BRK" take "$BF"
has "skip" "$T/out" "skip"
[ ! -e "$BF/.tt/break" ] && ok "taking removes the wait" || bad "taking removes the wait"
# a stage that can be left out, and one that can't
skip_plan
expect "wait before the next stage" 0 bash "$BRK" wait "$BF" --kind stage --step scope --label "Scope & Constraints"
bash "$BRK" show --tsv "$BF" >"$T/o2"; has "scope can be skipped" "$T/o2" "waiting	stage	scope	Scope & Constraints	1"
expect "answer: skip the stage" 0 bash "$BRK" answer "$BF" skip
has "it is left out of the profile" "$BF/.tt/workflow-stages.tsv" "scope	off"
has "and its row in the plan" "$SP" "| Scope & Constraints | Skipped: not selected | S | |"
bash "$BRK" take "$BF" >/dev/null
# merge and debug can be skipped from a break; only the profile changes
folder_sums() { find "$BF" -path "$BF/.tt" -prune -o -type f -exec cksum {} + | sort; }
before=$(folder_sums)
for k in merge debug; do
	expect "wait before $k" 0 bash "$BRK" wait "$BF" --kind stage --step "$k" --label "$k"
	bash "$BRK" show --tsv "$BF" >"$T/o2"; has "$k can be skipped" "$T/o2" "waiting	stage	$k	$k	1"
	expect "answer: skip $k" 0 bash "$BRK" answer "$BF" skip
	has "$k is left out of the profile" "$BF/.tt/workflow-stages.tsv" "$k	off"
	bash "$BRK" take "$BF" >/dev/null
done
[ "$(folder_sums)" = "$before" ] && ok "skipping them touches no other record" || bad "skipping them touches no other record"
expect "merge back in" 0 bash "$STG" set "$BF" merge on
expect "debug back in" 0 bash "$STG" set "$BF" debug on
expect "wait before requirements again" 0 bash "$BRK" wait "$BF" --kind stage --step design --label "Technical Design"
bash "$BRK" show --tsv "$BF" >"$T/o2"; has "technical design can't be skipped" "$T/o2" "waiting	stage	design	Technical Design	0	Always included"
expect "so a skip is refused" 1 bash "$BRK" answer "$BF" skip
has "with the reason" "$T/out" "Always included"
expect "but continue is fine" 0 bash "$BRK" answer "$BF" continue
bash "$BRK" take "$BF" >"$T/o2"; has "continue" "$T/o2" "continue"
expect "stop is an answer too" 0 bash "$BRK" wait "$BF" --kind stage --step approach --label Approach
expect "stop" 0 bash "$BRK" answer "$BF" stop
bash "$BRK" take "$BF" >"$T/o2"; has "stopped" "$T/o2" "stop"
# a skill about to run
expect "wait before a skill" 0 bash "$BRK" wait "$BF" --kind skill --step tt-task-breakdown --label "the task breakdown"
bash "$BRK" show --tsv "$BF" >"$T/o2"; has "the breakdown can be skipped now that it is not locked" "$T/o2" "tt-task-breakdown	the task breakdown	1"
expect "an unknown skill can't be skipped" 0 bash "$BRK" wait "$BF" --kind skill --step tt-nothing --label "something"
bash "$BRK" show --tsv "$BF" >"$T/o2"; has "no way to skip it" "$T/o2" "tt-nothing	something	0	This step can't be skipped."
expect "show, for a person" 0 bash "$BRK" show "$BF"
has "in words" "$T/out" "It can't be skipped"
expect "clear" 0 bash "$BRK" clear "$BF"
[ ! -e "$BF/.tt/break" ] && ok "clear removes it" || bad "clear removes it"
# a challenge that is no longer pending can't be skipped
expect "wait before a challenge not pending" 0 bash "$BRK" wait "$BF" --kind challenge --step approach --label "the Approach challenge"
bash "$BRK" show --tsv "$BF" >"$T/o2"; has "not skippable, with the reason" "$T/o2" "not pending"
bash "$BRK" clear "$BF" >/dev/null
unset TT_EVENTS_HOME; export TT_EVENTS_HOME="$T/events"

echo "# coder-mode.sh"
CM="$S/coder-mode.sh"
[ "$(env -u TT_VERIFY bash "$CM" verify)" = per-unit ] && ok "verify defaults to per-unit" || bad "verify defaults to per-unit"
[ "$(env TT_VERIFY=off bash "$CM" verify)" = off ] && ok "verify off" || bad "verify off"
[ "$(env TT_VERIFY=agent bash "$CM" verify)" = agent ] && ok "verify agent" || bad "verify agent"
[ "$(env TT_VERIFY=nonsense bash "$CM" verify)" = per-unit ] && ok "verify: an unknown value is per-unit" || bad "verify: an unknown value is per-unit"
[ "$(env -u TT_CRITICS bash "$CM" critics)" = none ] && ok "critics defaults to none" || bad "critics defaults to none"
for c in auto choose end; do [ "$(env TT_CRITICS=$c bash "$CM" critics)" = "$c" ] && ok "critics $c" || bad "critics $c"; done
[ "$(env TT_CRITICS=nonsense bash "$CM" critics)" = none ] && ok "critics: an unknown value is none" || bad "critics: an unknown value is none"
[ "$(bash "$CM" unit-pause)" = go ] && ok "unit-pause: nothing to stop for is go" || bad "unit-pause: nothing to stop for is go"
bash "$CM" unit-pause --engineer-pending 2 >"$T/o"; has "unit-pause: engineer checks pause" "$T/o" "pause: 2 check(s) need the engineer"
bash "$CM" unit-pause --agent-failed 1 --engineer-pending 2 >"$T/o"; has "unit-pause: a failed check comes first" "$T/o" "pause: 1 agent check(s) failed"
bash "$CM" unit-pause --scope-flag 1 >"$T/o"; has "unit-pause: a scope flag pauses" "$T/o" "pause: a task changed files"
bash "$CM" unit-pause --files 16 >"$T/o"; has "unit-pause: a large change pauses" "$T/o" "pause: 16 files changed"
expect "unit-pause: a bad number is a usage error" 2 bash "$CM" unit-pause --files x
expect "an unknown command is a usage error" 2 bash "$CM" nonsense

echo "# section.sh"
SEC="$S/section.sh"
SECA="$T/sec-a"; SECB="$T/sec-b"; SECC="$T/sec-c"
mkdir -p "$SECA" "$SECB" "$SECC"
expect "stops: not set" 1 env -u TT_SECTION bash "$SEC" stops
expect "stops: empty" 1 env TT_SECTION= bash "$SEC" stops
expect "stops: a section" 0 env TT_SECTION=build bash "$SEC" stops
expect "stops: quick is not a stop" 1 env TT_SECTION=quick bash "$SEC" stops
env TT_SECTION=explore bash "$SEC" mode >"$T/o"; has "mode prints the section" "$T/o" "explore"
[ -z "$(env -u TT_SECTION bash "$SEC" mode)" ] && ok "mode prints nothing when unset" || bad "mode prints nothing when unset"
expect "done records a finished skill" 0 env TT_SECTION=explore TT_SECTION_RUN=run1 bash "$SEC" done "$SECA" tt-familiarise
awk -F'\t' 'END { exit !(NR == 1 && NF == 4 && $1 ~ /^[0-9]+$/ && $2 == "explore" && $3 == "run1" && $4 == "tt-familiarise") }' "$SECA/.tt/section-finished.tsv" && ok "done line has the time, section, run and skill" || bad "done line has the time, section, run and skill"
expect "done without a run id" 0 env -u TT_SECTION_RUN TT_SECTION=debug bash "$SEC" done "$SECA" tt-debug
awk -F'\t' 'END { exit !(NR == 2 && NF == 4 && $2 == "debug" && $3 == "" && $4 == "tt-debug") }' "$SECA/.tt/section-finished.tsv" && ok "done without a run id leaves the third column empty" || bad "done without a run id leaves the third column empty"
expect "done for quick writes nothing and exits 0" 0 env TT_SECTION=quick bash "$SEC" done "$SECB" tt-familiarise
expect "done with no section writes nothing and exits 0" 0 env -u TT_SECTION bash "$SEC" done "$SECB" tt-familiarise
[ ! -e "$SECB/.tt" ] && ok "a folder that was not started for a section gets no .tt folder" || bad "a folder that was not started for a section gets no .tt folder"
(
	TT_SECTION=build TT_SECTION_RUN=runA bash "$SEC" done "$SECC" tt-execute &
	TT_SECTION=build TT_SECTION_RUN=runB bash "$SEC" done "$SECC" tt-coder &
	wait
) >/dev/null 2>&1
awk -F'\t' '{ if (NF != 4) badline = 1 } END { exit !(NR == 2 && !badline) }' "$SECC/.tt/section-finished.tsv" && ok "two parallel done calls leave two whole lines" || bad "two parallel done calls leave two whole lines"
bash "$SEC" finished "$SECA" >"$T/o"; has "finished prints the records" "$T/o" "tt-familiarise"
[ -z "$(bash "$SEC" finished "$SECB")" ] && ok "finished prints nothing for an untouched folder" || bad "finished prints nothing for an untouched folder"
expect "no command is a usage error" 2 bash "$SEC"
expect "an unknown command is a usage error" 2 bash "$SEC" nonsense
expect "done without a skill is a usage error" 2 env TT_SECTION=build bash "$SEC" done "$SECA"
expect "done on a missing folder is an error" 2 env TT_SECTION=build bash "$SEC" done "$T/no-such-folder" tt-execute
# A skill that loses its stop guard fails here.
for f in plugins/engineering/skills/tt-familiarise/SKILL.md plugins/engineering/skills/tt-familiarisation-doc/SKILL.md \
	plugins/engineering/skills/tt-debug/SKILL.md plugins/engineering/skills/tt-debug-doc/SKILL.md \
	plugins/engineering/skills/tt-lite-brief/SKILL.md plugins/engineering/skills/tt-plan-signoff/handoff.md \
	plugins/engineering/skills/tt-task-breakdown/breakdown-mode.md plugins/engineering/skills/tt-execute/SKILL.md \
	plugins/engineering/skills/tt-execute-lite/SKILL.md plugins/engineering/skills/tt-tech-plan-review/SKILL.md \
	plugins/engineering/skills/tt-coder/standalone.md plugins/core/skills/tt-common/planning-protocol.md; do
	has "guard in $f" "$root/$f" 'section.sh" stops'
done

echo "# workflow.sh linked, session-handoff.sh"
SHF="$S/session-handoff.sh"
hf() { (cd "$T/wf proj" && bash "$SHF" "$@"); }
HF="$T/wf proj/hand"; mkdir -p "$HF"
cp "$G/Draft - Tech Plan.md" "$HF/Fleet Steer - Tech Plan.md"
expect "linked: nothing linked" 1 wf linked
wf unlink >/dev/null; lw unlink >/dev/null
expect "linked: nothing linked" 1 wf linked
expect "unlinked: the next step's own command" 0 hf --show "$HF"
has "name is feature : stage" "$T/out" "Name: Fleet Steer : Scope & Constraints"
has "own resume command" "$T/out" "Prompt: /tt-adversarial-plan resume \""
expect "link for the handoff" 0 wf link "$HF"
expect "linked prints the folder" 0 wf linked
expect "linked: tt-workflow" 0 hf --show "$HF"
has "tt-workflow command" "$T/out" "Prompt: /tt-workflow"
hasnt "not its own command" "$T/out" "tt-adversarial-plan"
wf unlink >/dev/null; lw link "$HF" >/dev/null
expect "lite-linked: tt-workflow-lite" 0 hf --show "$HF"
has "tt-workflow-lite command" "$T/out" "Prompt: /tt-workflow-lite"
wf link "$HF" >/dev/null
expect "linked both: a full phase uses tt-workflow" 0 hf --show "$HF"
has "tt-workflow when both" "$T/out" "Prompt: /tt-workflow"
hasnt "not lite when both" "$T/out" "tt-workflow-lite"
expect "--entry overrides" 0 hf --show --entry tt-workflow-lite "$HF"
has "entry honoured" "$T/out" "Prompt: /tt-workflow-lite"
expect "bad --entry" 2 hf --show --entry nope "$HF"
cp "$ST" "$HF/Other - Task Status.md"
expect "several features need --prefix" 2 hf --show "$HF"
has "lists the features" "$T/out" "Fleet Steer"
expect "--prefix picks one" 0 hf --show --prefix Other "$HF"
has "building stage" "$T/out" "Name: Other : Build"
expect "--stage and --run override" 0 hf --show --prefix Other --stage "Write-up" --run '/tt-familiarisation-doc "x.md"' "$HF"
has "stage override" "$T/out" "Name: Other : Write-up"
has "run override" "$T/out" 'Prompt: /tt-familiarisation-doc "x.md"'
export CLAUDE_CONFIG_DIR="$T/cc"; mkdir -p "$T/cc/sessions"
expect "a free name is used as it is" 0 hf --show --prefix Other "$HF"
has "no counter when free" "$T/out" "Name: Other : Build"
hasnt "no counter when free (2)" "$T/out" "(2)"
printf '{"pid":1,"name":"Other : Build","nameSource":"user"}' >"$T/cc/sessions/1.json"
expect "a name in use gets (2)" 0 hf --show --prefix Other "$HF"
has "counter added" "$T/out" "Name: Other : Build (2)"
printf '{"pid":3,"name":"Other : Build (2)","nameSource":"user"}' >"$T/cc/sessions/3.json"
expect "and then (3)" 0 hf --show --prefix Other "$HF"
has "next counter" "$T/out" "Name: Other : Build (3)"
printf '{"pid":4,"name":"Other : Build-mighty-kahan","nameSource":"collision"}' >"$T/cc/sessions/4.json"
rm -f "$T/cc/sessions/"[123].json
expect "a suffixed name is not a clash" 0 hf --show --prefix Other "$HF"
has "plain again" "$T/out" "Name: Other : Build"
hasnt "plain again, no counter" "$T/out" "(2)"
unset CLAUDE_CONFIG_DIR
expect "no tt documents" 2 hf --show "$G/empty"
has "says to pass --entry" "$T/out" "pass --entry"
expect "a new task with --entry" 0 hf --show --entry tt-workflow-lite "$G/empty"
has "named for the folder, at Start" "$T/out" "Name: empty : Start"
has "starts the entry skill on the folder" "$T/out" 'Prompt: /tt-workflow-lite "'
expect "a new task with --entry and --prefix" 0 hf --show --entry tt-workflow --prefix Sample "$G/empty"
has "the prefix names it" "$T/out" "Name: Sample : Start"
mkdir -p "$HF/done"; sed 's/^- State: .*/- State: Complete/' "$ST" >"$HF/done/Fin - Task Status.md"
expect "nothing left to run" 2 hf --show "$HF/done"
expect "no such folder" 2 hf --show "$HF/none"
wf unlink >/dev/null; lw unlink >/dev/null

echo "# quick.sh (tt-workflow-quick)"
QK="$eng/tt-workflow-quick/scripts/quick.sh"
qw() { (cd "$T/wf proj" && bash "$QK" "$@"); }
expect "quick: nothing linked" 1 qw state
expect "quick: -h" 0 qw -h
expect "quick: new folder" 0 qw new "$T/wf proj" "Quick A"
[ -f "$TT_WORKFLOW_HOME/lite-links.tsv" ] && grep -q 'Quick A' "$TT_WORKFLOW_HOME/lite-links.tsv" && ok "quick uses the lite links file" || bad "quick uses the lite links file"
expect "quick: tt-workflow's link is untouched" 1 wf linked
expect "quick: an empty task folder" 0 qw state
has "quick: asks for the change" "$T/out" "a new task: what is the change?"
hasnt "quick: no bug-or-feature question" "$T/out" "is it a bug or a feature?"
hasnt "quick: no full-pipeline suggestion" "$T/out" "tt-adversarial-plan"
Q="$T/wf proj/Quick A"; QL="$Q/.tt/Quick A - Familiarisation/focus-log.md"; mkdir -p "$(dirname "$QL")"
printf -- '# Focus Log: x\n\n- **Mode:** lite\n- **Folder:** `f` · **Prefix:** Quick A\n- **Status:** Exploring · **Next:** go-ahead\n' >"$QL"
expect "quick: confirm a log" 0 qw confirm "$QL"
has "quick: status is Focus confirmed" "$QL" "- **Status:** Focus confirmed "
has "quick: pace marker added after the mode" "$QL" "- **Pace:** quick"
hasnt "quick: the old status is gone" "$QL" "Exploring"
has "quick: the rest of the log is kept" "$QL" '- **Folder:** `f` · **Prefix:** Quick A'
expect "quick: confirm again" 0 qw confirm "$QL"
has "quick: already confirmed" "$T/out" "Already confirmed"
has "quick: the go-ahead is in the ledger" "$TT_EVENTS_HOME/events.jsonl" "explore.focus_confirmed"
bash "$WS" --tsv "$Q" >"$T/rows"
has "quick: confirmed names tt-workflow-quick" "$T/rows" "Quick A	primary	lite-focus	tt-workflow-quick		$Q	"
hasnt "quick: not the interactive brief" "$T/rows" "Quick A	primary	lite-focus	tt-lite-brief"
mkdir -p "$T/qcrlf/.tt/B - Familiarisation"; QC="$T/qcrlf/.tt/B - Familiarisation/focus-log.md"
printf -- '# Focus Log: x\r\n\r\n- **Mode:** lite\r\n- **Pace:** quick\r\n- **Status:** Exploring\r\n' >"$QC"
expect "quick: confirm a CRLF log" 0 qw confirm "$QC"
[ "$(tr -cd '\r' <"$QC" | wc -c)" -eq "$(wc -l <"$QC")" ] && ok "quick: CRLF kept on every line" || bad "quick: CRLF kept on every line" "$(tr -cd '\r' <"$QC" | wc -c) CRs, $(wc -l <"$QC") lines"
has "quick: a CRLF log is confirmed" "$QC" "Focus confirmed"
bash "$WS" --tsv "$T/qcrlf" >"$T/rows"
has "quick: a CRLF log is read as confirmed" "$T/rows" "B	primary	lite-focus	tt-workflow-quick"
printf -- '- **Status:** Exploring\n' >"$T/notlite.md"
expect "quick: confirm refuses a log that is not lite" 2 qw confirm "$T/notlite.md"
printf -- '- **Mode:** lite\n' >"$T/nostatus.md"
expect "quick: confirm refuses a log with no status line" 2 qw confirm "$T/nostatus.md"
expect "quick: confirm refuses a missing file" 2 qw confirm "$T/nope.md"
expect "quick: confirm needs the log" 2 qw confirm
Q3="$T/qstate"; mkdir -p "$Q3/.tt/U - Familiarisation" "$Q3/.tt/V - Familiarisation"
printf -- '- **Mode:** lite\n- **Pace:** quick\n- **Status:** Exploring · **Next:** go-ahead\n' >"$Q3/.tt/U - Familiarisation/focus-log.md"
printf -- '- **Mode:** lite\n- **Pace:** quick\n- **Status:** Focus confirmed 2026-11-12\n' >"$Q3/.tt/V - Familiarisation/focus-log.md"
: >"$Q3/V - Lite Brief.md"
bash "$WS" --tsv "$Q3" >"$T/rows"
has "quick: not yet confirmed names tt-workflow-quick" "$T/rows" "U	primary	exploring	tt-workflow-quick		$Q3	"
hasnt "quick: not yet confirmed is not the interactive skill" "$T/rows" "U	primary	exploring	tt-familiarise"
has "quick: a written brief goes on to tt-execute-lite" "$T/rows" "V	primary	lite-brief	tt-execute-lite"
bash "$WS" "$Q3" >"$T/out"
has "quick: the arrow names the folder" "$T/out" "→ /tt-workflow-quick \"$Q3\""
QH="$T/wf proj/qhand"; mkdir -p "$QH/.tt/H - Familiarisation"
printf -- '- **Mode:** lite\n- **Pace:** quick\n- **Status:** Focus confirmed 2026-11-12\n' >"$QH/.tt/H - Familiarisation/focus-log.md"
lw link "$QH" >/dev/null
expect "quick: hand-off for a quick task" 0 hf --show "$QH"
has "quick: named for the stage" "$T/out" "Name: H : Lite Brief"
has "quick: starts tt-workflow-quick on the folder" "$T/out" 'Prompt: /tt-workflow-quick "'
hasnt "quick: not through the lite entry" "$T/out" "tt-workflow-lite"
expect "quick: --entry still wins" 0 hf --show --entry tt-workflow-lite "$QH"
has "quick: --entry honoured" "$T/out" "Prompt: /tt-workflow-lite"
rm -rf "$T/wf proj/Quick A" "$QH"
lw unlink >/dev/null; qw unlink >/dev/null

unset TT_WORKFLOW_HOME

echo "# brief-log.sh and the no-plan breakdown"
BLD="$T/bl"; mkdir -p "$BLD/repo" "$BLD/plan" "$BLD/draft" "$BLD/crlf" "$BLD/tk" "$BLD/tk2" "$BLD/mp"
bl() { (cd "$BLD/repo" && bash "$S/brief-log.sh" "$@"); }
(cd "$BLD/repo" && git init -q -b main && git config user.email t@t && git config user.name t \
	&& printf 'Build with `bash build.sh` before you push.\n' >AGENTS.md && git add AGENTS.md && git commit -q -m one)
cat >"$BLD/plan/Pl - Tech Plan.md" <<'EOF'
# Pl: Tech Plan

- **Status:** Signed off 2026-12-01 · **Revision:** 1

**Context.** Add a farewell line to the tool.
It prints once, at exit.

A second paragraph that is not part of the wanted change.

## Implementation Plan

### §1. Farewell
**Files:**
- new `src/farewell.sh`: prints the line
- change `src/greet.sh`: calls it

**Done when:**
- The farewell is printed at exit. (R1, A2)
- After a restart:
  - nothing is printed twice. (see the notes)
EOF
printf -- '- **Status:** Draft · **Stage:** Scope\n' >"$BLD/draft/Dr - Tech Plan.md"
sed 's/$/\r/' "$BLD/plan/Pl - Tech Plan.md" >"$BLD/crlf/Pl - Tech Plan.md"
# an older folder: the plan under its old name, beside the old short summary under the new one
mkdir -p "$BLD/older"
sed 's/^# Pl: Tech Plan$/# Pl: Comprehensive Tech Plan/' "$BLD/plan/Pl - Tech Plan.md" >"$BLD/older/Pl - Comprehensive Tech Plan.md"
printf '# Pl: Tech Plan\n\n- **Mirrors revision:** 1 of the comprehensive plan\n\n## In one paragraph\nA summary.\n' >"$BLD/older/Pl - Tech Plan.md"
cat >"$BLD/tk/Tk - Ticket.md" <<'EOF'
# Tk: Ticket

Show a hello banner when the tool starts.

## Acceptance criteria
- The banner shows once.
- It shows nothing with --quiet.

## Notes
- not acceptance
EOF
printf '# Tk2: Ticket\n\nShow a banner.\n\nA second paragraph.\n' >"$BLD/tk2/Tk2 - Ticket.md"
printf 'Say hi.\n' >"$BLD/txt.txt"

expect "brief-log: from a plan" 0 bl "$BLD/plan" Pl --from plan
PLOG="$BLD/plan/.tt/Pl - Familiarisation/focus-log.md"
has "brief-log: the log's path is printed" "$T/out" "focus-log.md"
has "brief-log: the wanted change is the first paragraph" "$PLOG" '**Wanted change:** "Add a farewell line to the tool. It prints once, at exit."'
hasnt "brief-log: not the second paragraph" "$PLOG" "A second paragraph"
has "brief-log: acceptance without its references" "$PLOG" '"The farewell is printed at exit."'
hasnt "brief-log: no reference left in the acceptance" "$PLOG" "(R1"
has "brief-log: other parentheses are kept" "$PLOG" "After a restart: nothing is printed twice. (see the notes)"
has "brief-log: seams from the step's files" "$PLOG" 'Farewell: `src/farewell.sh` (new): prints the line'
has "brief-log: lite mode" "$PLOG" "- **Mode:** lite"
has "brief-log: quick pace" "$PLOG" "- **Pace:** quick"
has "brief-log: focus confirmed" "$PLOG" "- **Status:** Focus confirmed "
has "brief-log: the working tree is the base" "$PLOG" "- **Base:** working tree"
has "brief-log: the build check comes from AGENTS.md" "$PLOG" '- **Build / check:** (proposed) `bash build.sh` (from AGENTS.md)'
expect "brief-log: a draft plan" 1 bl "$BLD/draft" Dr --from plan
has "brief-log: says the plan is not signed off" "$T/out" "not signed off"
[ ! -e "$BLD/draft/.tt" ] && ok "brief-log: a draft plan writes no log" || bad "brief-log: a draft plan writes no log"
expect "brief-log: no source" 1 bl "$BLD/draft" Nope --from plan
expect "brief-log: no --from" 2 bl "$BLD/plan" Pl
expect "brief-log: an unknown --from" 2 bl "$BLD/plan" Pl --from nonsense
expect "brief-log: --text with a plan" 2 bl "$BLD/plan" Pl --from plan --text "$BLD/txt.txt"
expect "brief-log: a CRLF plan" 0 bl "$BLD/crlf" Pl --from plan
[ "$(tr -cd '\r' <"$BLD/crlf/.tt/Pl - Familiarisation/focus-log.md" | wc -c | tr -d ' ')" = 0 ] && ok "brief-log: the log has no CR" || bad "brief-log: the log has no CR"
expect "brief-log: an older folder's plan" 0 bl "$BLD/older" Pl --from plan
OLOG="$BLD/older/.tt/Pl - Familiarisation/focus-log.md"
has "brief-log: an older folder: the wanted change is the plan's" "$OLOG" '**Wanted change:** "Add a farewell line to the tool. It prints once, at exit."'
hasnt "brief-log: an older folder: the title loses the old name" "$OLOG" "Comprehensive"

expect "brief-log: from a ticket" 0 bl "$BLD/tk" Tk --from ticket
TLOG="$BLD/tk/.tt/Tk - Familiarisation/focus-log.md"
has "brief-log: first acceptance bullet" "$TLOG" '"The banner shows once."'
has "brief-log: second acceptance bullet" "$TLOG" '"It shows nothing with --quiet."'
hasnt "brief-log: acceptance is not proposed" "$TLOG" '(proposed) "'
hasnt "brief-log: other sections are not acceptance" "$TLOG" '- "not acceptance"'
has "brief-log: a ticket has no known seams" "$TLOG" "- **Seams:** unknown"
has "brief-log: a ticket's proposed build check" "$TLOG" '- **Build / check:** (proposed) `bash build.sh` (from AGENTS.md)'
hasnt "brief-log: no background without a familiarisation" "$TLOG" "- **Background:**"
expect "brief-log: a ticket with no acceptance heading" 0 bl "$BLD/tk2" Tk2 --from ticket
T2LOG="$BLD/tk2/.tt/Tk2 - Familiarisation/focus-log.md"
has "brief-log: the first paragraph is proposed" "$T2LOG" '(proposed) "Show a banner."'
has "brief-log: seams unknown there too" "$T2LOG" "- **Seams:** unknown"
mkdir -p "$BLD/txtonly"
expect "brief-log: --text with no ticket" 0 bl "$BLD/txtonly" Tx --from ticket --text "$BLD/txt.txt"
has "brief-log: the text is the wanted change" "$BLD/txtonly/.tt/Tx - Familiarisation/focus-log.md" '**Wanted change:** "Say hi."'
: >"$BLD/tk2/Tk2 - Familiarisation.md"
expect "brief-log: run again with a familiarisation" 0 bl "$BLD/tk2" Tk2 --from ticket
has "brief-log: the background is named" "$T2LOG" "- **Background:** Tk2 - Familiarisation.md"
[ "$(find "$BLD/tk2/.tt/Tk2 - Earlier versions" -type f 2>/dev/null | wc -l | tr -d ' ')" = 1 ] && ok "brief-log: the earlier log is kept" || bad "brief-log: the earlier log is kept"

bash "$WS" --tsv "$BLD/tk" >"$T/rows"
has "workflow-state: a quick brief log names the quick route" "$T/rows" "Tk	primary	lite-focus	tt-workflow-quick"
hasnt "workflow-state: not the interactive brief" "$T/rows" "Tk	primary	lite-focus	tt-lite-brief"
bash "$WS" --tsv "$BLD/plan" >"$T/rows"
has "workflow-state: the plan is signed off" "$T/rows" "Pl	primary	signed-off	tt-task-breakdown"

MP="$BLD/mp/mini-plan.md"
expect "mini-plan: from the plan's log" 0 bl mini-plan "$PLOG" "$MP"
has "mini-plan: one step for the title" "$MP" "### §1. Pl"
has "mini-plan: the acceptance as Done when" "$MP" "- The farewell is printed at exit."
has "mini-plan: the files table" "$MP" '| `src/farewell.sh` | new | Pl |'
expect "mini-plan: donewhen reads it" 0 bash "$S/donewhen.sh" "$MP"
[ "$(wc -l <"$T/out" | tr -d ' ')" = 2 ] && ok "mini-plan: two Done-when items" || bad "mini-plan: two Done-when items"
has "mini-plan: the sub-bullet is joined" "$T/out" "§1	2	After a restart: nothing is printed twice. (see the notes)"
expect "mini-plan: the step is defined" 0 bash "$S/ids.sh" defined "$MP"
has "mini-plan: and listed" "$T/out" "§1"
mkdir -p "$BLD/mp/draft"
cat >"$BLD/mp/draft/skeleton.md" <<EOF
# Skeleton: Pl

- Plan: $MP · revision 1 · BASE_SHA abc1234
- Approved: 2026-12-01

## Tasks

### From §1. Pl (plan lines 8–12)
| Task | Title | Executor | Files | Depends on | Traces to | Confirm | Why split this way |
|---|---|---|---|---|---|---|---|
| T01 | Add the farewell | Agent | new \`src/farewell.sh\`; change \`src/greet.sh\` | — | §1 | — | one change |

## Units
| Unit | After this unit you can… | Tasks | Validated by | Depends on | May run in parallel |
|---|---|---|---|---|---|
| WU1 | See the farewell | T01 | Agent | — | — |

## Done-when map
| Item | First words | Unit | Checked by | Why here (if not the step's own unit) |
|---|---|---|---|---|
| §1 #1 | The farewell is printed at exit. | WU1 | Agent | |
| §1 #2 | After a restart: nothing is printed twice. | WU1 | Agent | |

## Unit checks
- WU1: No debug prints remain (Agent)
EOF
expect "mini-plan: a skeleton checks against it" 0 bash "$S/skeleton-check.sh" "$BLD/mp/draft"
expect "mini-plan: a log with unknown seams" 0 bl mini-plan "$TLOG" "$BLD/mp/tk-mini.md"
has "mini-plan: says no files are known" "$T/out" "no files known"
sed '/^- \*\*Acceptance:\*\*/,/^- \*\*Seams:\*\*/{/^- \*\*Seams:\*\*/!d}' "$TLOG" >"$BLD/noacc-log.md"
expect "mini-plan: a log with no acceptance" 1 bl mini-plan "$BLD/noacc-log.md" "$BLD/mp/none.md"
expect "mini-plan: no arguments" 2 bl mini-plan
expect "mini-plan: a missing log" 2 bl mini-plan "$BLD/nope.md" "$BLD/mp/x.md"

# A breakdown made from a brief log has a Source line and no plan line.
mkdir -p "$BLD/np" "$BLD/repo2"
(cd "$BLD/repo2" && git init -q -b feature/demo && git config user.email t@t && git config user.name t && git commit -q --allow-empty -m one)
NB="$BLD/np/Demo - Task Breakdown.md"
r2=$(cd "$BLD/repo2" && { pwd -W 2>/dev/null || pwd; })
sed "s#REPO#$r2#g; s#^- \*\*Tech plan:\*\*.*#- **Source:** brief log [[Demo - focus-log]]#" "$F/Demo - Task Breakdown.md" >"$NB"
NS="$BLD/np/Demo - Task Status.md"
expect "no plan: status-init" 0 bash "$S/status-init.sh" "$NB" "$NS"
NS="$BLD/np/Demo - Task Status.md"
has "no plan: the documents line names the brief log" "$NS" "**Documents:** Brief log [[Demo - focus-log]] · Task Breakdown [[Demo - Task Breakdown]]"
hasnt "no plan: no pointer to the header" "$NS" "see the breakdown header"
expect "no plan: status-counts" 0 bash "$S/status-counts.sh" "$NS"
expect "no plan: continue-preflight" 0 bash "$S/continue-preflight.sh" "$NS" "$NB"
has "no plan: the plan is not checked" "$T/out" "plan: not checked (no plan found)"
hasnt "no plan: no plan hold" "$T/out" "plan-hold"
hasnt "no plan: no drift" "$T/out" "(drift)"
expect "no plan: handoff uses the Source link" 0 bash "$S/handoff.sh" "$NB" "$NS" T01 --run "$BLD/run" --base-sha abc1234
hasnt "no plan: handoff does not stop for a plan link" "$T/out" "no plan link"
has "no plan: handoff names the log" "$T/out" "Demo - focus-log.md"

has "lite brief runs brief-log.sh" "$eng/tt-lite-brief/SKILL.md" "brief-log.sh"
has "execute-lite runs brief-log.sh" "$eng/tt-execute-lite/SKILL.md" "brief-log.sh"
has "task breakdown still takes a plan" "$eng/tt-task-breakdown/SKILL.md" "/tt-task-breakdown <tech plan>"
has "the plan template has an In short" "$core/tt-common/templates/tech-plan.md" "## In short"
has "a draft's In short is a placeholder" "$core/tt-common/templates/tech-plan.md" "_(written at sign-off)_"
has "sign-off checks the In short is written" "$eng/tt-plan-signoff/handoff.md" "grep -nF '_(written at sign-off)_'"
[ ! -e "$eng/tt-tech-plan" ] && ok "tt-tech-plan is retired" || bad "tt-tech-plan is retired"
has "task breakdown names the focus log" "$eng/tt-task-breakdown/SKILL.md" "focus-log.md"
has "breakdown mode starts from a focus log" "$eng/tt-task-breakdown/breakdown-mode.md" "From a Focus Log"
has "breakdown mode makes the stand-in plan" "$eng/tt-task-breakdown/breakdown-mode.md" 'brief-log.sh" mini-plan'
has "breakdown mode still stops on a draft" "$eng/tt-task-breakdown/breakdown-mode.md" "Draft"

echo "# knowledge.sh and project-context.sh"
KN="$T/knowledge-repo"; mkdir -p "$KN/docs"
(cd "$KN" && git init -q -b main && git config core.autocrlf false &&
	printf '#!/bin/sh\nexit 0\n' >build.sh &&
	printf 'build: bash build.sh\n' >AGENTS.md &&
	cat >docs/review.md <<'EOF'
---
kind: knowledge
scope: review
topics: [shell, testing]
triggers: [build, check]
load: section
---
# Review reference
Use the build script.
EOF
	git add . && git -c user.email=t@t -c user.name=t commit -qm init)
KNIDX="$T/knowledge.tsv"
expect "index marked knowledge" 0 bash "$S/knowledge.sh" index "$KN" "$KNIDX"
has "knowledge index path" "$KNIDX" "docs/review.md	review	shell;testing	build;check	section"
expect "route by topic" 0 bash "$S/knowledge.sh" get "$KNIDX" review shell
has "routed source" "$T/out" "docs/review.md	review"
expect "unmatched topic" 1 bash "$S/knowledge.sh" get "$KNIDX" review unity
expect "initialize project context" 0 bash "$S/project-context.sh" init "$KN"
expect "context is current" 0 bash "$S/project-context.sh" status "$KN"
printf 'updated\n' >>"$KN/AGENTS.md"
expect "context detects stale inputs" 1 bash "$S/project-context.sh" status "$KN"
expect "trace retrieval" 0 bash "$S/knowledge.sh" trace "$T/cache" tt-review review docs/review.md
expect "retrieval report" 0 bash "$root/tools/retrieval-report.sh" "$T/cache"
has "retrieval report skill" "$T/out" "tt-review / review"

echo "# llms.sh"
LL() { bash "$core/tt-connections/scripts/llms.sh" "$@"; }
LLF="$root/tools/fixtures/llms"
export TT_COPILOT_BIN="$LLF/fake-copilot.sh" TT_CODEX_BIN="$LLF/fake-codex.sh"
expect "llms usage" 2 LL
expect "llms unknown command" 2 LL nope
expect "llms status before anyone connects" 0 LL status
has "claude is connected from the start" "$T/out" "claude    connected"
has "copilot is available, not connected" "$T/out" "copilot   available"
expect "claude models need no setup" 0 LL models --runnable --tsv
for m in sonnet opus haiku fable; do has "claude alias $m is runnable" "$T/out" "claude	$m	"; done
has "an alias is usable by a subagent" "$T/out" "yes	any"
has "a specific version is listed" "$T/out" "claude	claude-sonnet-5-5	Sonnet 5.5	"
has "a specific version is session-only" "$T/out" "yes	session"
CLAUDE_CODE_USE_BEDROCK=1 TT_LLMS_HOME="$T/llms-bedrock" expect "versions on Bedrock" 0 LL models --runnable --tsv
has "Bedrock gets its own id" "$T/out" "claude	us.anthropic.claude-sonnet-5-5	Sonnet 5.5	"
hasnt "and not the first-party one" "$T/out" "claude	claude-sonnet-5-5	"
mkdir -p "$T/llms-old"; printf 'claude\tsonnet\tsonnet\tlow,high\tyes\n' >"$T/llms-old/models.tsv"
TT_LLMS_HOME="$T/llms-old" expect "a cache from before versions is generated again" 0 LL models --runnable --tsv
has "the old cache gains the versions" "$T/out" "claude	claude-opus-5-5	Opus 5.5	"
expect "claude cannot be disconnected" 1 LL disconnect claude
expect "unknown provider" 2 LL connect gemini
expect "connect copilot" 0 LL connect copilot
has "copilot models from its --help" "$T/out" "claude-sonnet-4.5"
expect "copilot models are listed" 0 LL models --tsv
has "copilot model row" "$T/out" "copilot	gpt-5	gpt-5	low,medium,high	no"
expect "only claude is runnable" 0 LL models --runnable --tsv
hasnt "copilot is not runnable" "$T/out" "copilot"
expect "connect codex lists nothing from help" 0 LL connect codex
has "codex says where to add models" "$T/out" "models.d/codex.tsv"
mkdir -p "$TT_LLMS_HOME/models.d"; printf 'gpt-5-codex\tGPT-5 Codex\tlow,high\tno\n' >"$TT_LLMS_HOME/models.d/codex.tsv"
expect "models.d adds a model" 0 LL models --provider codex --tsv
has "extra codex model" "$T/out" "codex	gpt-5-codex	GPT-5 Codex	low,high	no"
expect "refresh keeps models.d" 0 LL refresh
expect "status after connecting" 0 LL status --tsv
has "copilot connected with its models" "$T/out" "copilot	connected	copilot 9.9.9	3	0"
expect "disconnect copilot" 0 LL disconnect copilot
expect "disconnected models are gone" 0 LL models --tsv
hasnt "no copilot models" "$T/out" "copilot"
TT_CODEX_BIN="$T/none-codex" expect "status with the tool gone" 0 LL status --tsv
has "connected but gone shows missing" "$T/out" "codex	missing"
TT_COPILOT_BIN="$T/none-copilot" expect "connect a tool that is not installed" 1 LL connect copilot
has "says it is not installed" "$T/out" "not installed"

echo "# model-config.sh"
MC() { bash "$S/model-config.sh" "$@"; }
export TT_CONFIG_DIR="$T/ttconfig"
expect "get defaults to recommended" 0 MC get adversary
has "adversary is opus/high" "$T/out" "model=opus effort=high"
expect "coder is sonnet" 0 MC get coder
has "coder default" "$T/out" "model=sonnet effort=-"
expect "unknown role" 2 MC get nope
if command -v cygpath >/dev/null 2>&1; then
	# A Windows caller (Tatty's Python) starts the script by its backslash path, from any folder.
	WINMC() { (cd "$T" && bash "$(cygpath -w "$S/model-config.sh")" "$@"); }
	expect "a script started by its Windows backslash path finds its own folder" 0 WINMC get adversary
	has "backslash path: same answer" "$T/out" "model=opus effort=high"
fi
expect "set rejects a bad model" 2 MC set coder gpt high
expect "set rejects a bad effort" 2 MC set coder opus loud
expect "set rejects a bad role" 2 MC set nope opus high
expect "set rejects a model that is not runnable" 2 MC set coder gpt-5 low
LL connect copilot >/dev/null
expect "set rejects a connected tool's model that is not runnable" 2 MC set coder gpt-5 low
LL disconnect copilot >/dev/null
expect "the session role is Sonnet by default" 0 MC get session
has "session default" "$T/out" "model=sonnet effort=-"
expect "args with nothing set" 0 MC args
has "the shipped session setting starts claude on Sonnet" "$T/out" "--model sonnet"
expect "a session left to Claude Code gets no flags" 0 MC set session - -
expect "args for it" 0 MC args
[ ! -s "$T/out" ] && ok "no flags when left to the session" || bad "no flags when left to the session" "$(cat "$T/out")"
expect "args from explicit values" 0 MC args --model opus --effort high
has "both flags" "$T/out" "--model opus --effort high"
expect "args takes a specific version" 0 MC args --model claude-sonnet-5-5 --effort high
has "the version is passed on" "$T/out" "--model claude-sonnet-5-5 --effort high"
expect "the session role takes a specific version" 0 MC set session claude-sonnet-5-5 high
expect "args reads that setting" 0 MC args
has "the saved version starts the session" "$T/out" "--model claude-sonnet-5-5 --effort high"
expect "a step refuses a specific version" 2 MC set coder claude-sonnet-5-5 -
has "and says only the session can use it" "$T/out" "only the session can use"
expect "a step still takes an alias" 0 MC set coder haiku -
expect "an unknown model is still refused for the session" 2 MC set session claude-nonsense-9 -
expect "put the session back" 0 MC set session claude:sonnet -
expect "put the coder back" 0 MC set coder sonnet -
expect "args with a model only" 0 MC args --model sonnet
has "model flag" "$T/out" "--model sonnet"
hasnt "no effort flag" "$T/out" "--effort"
expect "args rejects an unknown model" 2 MC args --model gpt-5
expect "args rejects a bad effort" 2 MC args --model opus --effort loud
expect "args needs a value" 2 MC args --model
expect "list as rows for a program" 0 MC list --tsv
has "a subagent row" "$T/out" "coder	sub	3	tt-execute, tt-execute-lite, tt-coder	Writes the code for one task	claude:sonnet	-	claude:sonnet	-"
has "the session row" "$T/out" "session	main	1	"
expect "list --tsv for a named mode" 0 MC list --tsv --mode economy
has "economy's adversary" "$T/out" "adversary	sub	1	tt-adversarial-plan	Attacks each planning stage's written reasoning	claude:sonnet	-	claude:opus	high"
expect "list rejects an unknown flag" 2 MC list --nope
expect "set an override" 0 MC set coder opus medium
expect "get sees the override" 0 MC get coder
has "override applied" "$T/out" "model=opus effort=medium"
expect "second set replaces the first" 0 MC set coder haiku -
MC get coder >"$T/out"
has "replaced, not appended" "$T/out" "model=haiku effort=-"
expect "saving from an edited shipped mode" 0 MC save cheap
has "active after save" "$T/out" "active mode: cheap"
expect "save refuses an existing name" 1 MC save cheap
expect "save refuses a shipped name" 2 MC save economy --force
expect "recommended stays pristine" 0 MC use recommended
MC get coder >"$T/out"; has "shipped mode not changed by save" "$T/out" "model=sonnet effort=-"
expect "use a saved mode" 0 MC use cheap
MC get coder >"$T/out"; has "saved mode applies" "$T/out" "model=haiku effort=-"
expect "use an unknown mode" 2 MC use nope
mkdir -p "$TT_CONFIG_DIR/modes"; printf 'drift-check\topus\thigh\n' >"$TT_CONFIG_DIR/modes/old.tsv"
expect "a saved mode naming a retired role" 0 MC use old
expect "it still resolves" 0 MC get coder
has "the retired row is ignored" "$T/out" "model=sonnet effort=-"
expect "and lists" 0 MC list
hasnt "the retired role is not listed" "$T/out" "drift-check"
rm -f "$TT_CONFIG_DIR/modes/old.tsv"; MC use cheap >/dev/null
expect "economy has no opus" 0 MC use economy
MC list >"$T/out"; hasnt "economy list has no opus" "$T/out" "claude:opus"
MC use thorough >/dev/null; MC get plan-audit >"$T/out"; has "thorough gates on opus" "$T/out" "model=opus effort=high"
MC set unit-writer opus low >/dev/null
expect "editing a shipped mode shadows it" 0 MC modes
has "shows edited" "$T/out" "thorough (shipped, edited)"
expect "reset drops the edits" 0 MC reset thorough
MC get unit-writer >"$T/out"; has "reset restored the default" "$T/out" "model=sonnet effort=-"
expect "reset refuses a saved mode" 2 MC reset cheap
expect "delete refuses a shipped mode" 2 MC delete economy
MC use cheap >/dev/null
expect "delete a saved mode" 0 MC delete cheap
MC modes >"$T/out"; has "back on recommended after deleting the active mode" "$T/out" "* recommended"
MC list >"$T/out"
tiers=$(awk 'NR > 2 && NF && $1 ~ /^[*]?$|^[1-4]$/ { for (i = 1; i <= NF; i++) if ($i ~ /^[1-4]$/) { print $i; break } }' "$T/out" | tr -d '\n')
[ "$tiers" = "$(printf '%s' "$tiers" | fold -w1 | sort -n | tr -d '\n')" ] && ok "list is ordered by tier" || bad "list is ordered by tier" "$tiers"
expect "stage note for an advisory stage" 0 MC stage-note tt-approach
has "note names the model" "$T/out" "/model opus and /effort high"
MC set tt-scope - - >/dev/null
expect "no note when a stage is left to the session" 0 MC stage-note tt-scope
[ ! -s "$T/out" ] && ok "session-default stage note is empty" || bad "session-default stage note is empty" "$(cat "$T/out")"
expect "no note for a subagent role" 0 MC stage-note adversary
[ ! -s "$T/out" ] && ok "subagent role has no stage note" || bad "subagent role has no stage note"
CLAUDE_CODE_USE_BEDROCK=1 ANTHROPIC_DEFAULT_OPUS_MODEL= HOME="$T/nohome" expect "status" 0 MC status
has "bedrock warning" "$T/out" "warning: this looks like Bedrock"
CLAUDE_CODE_USE_BEDROCK=1 ANTHROPIC_DEFAULT_OPUS_MODEL=x HOME="$T/nohome" expect "status with the alias set" 0 MC status
hasnt "no warning when set" "$T/out" "warning"
# family versions: what each alias means for the sessions a launcher starts
FAMENV() { env -u ANTHROPIC_DEFAULT_SONNET_MODEL -u ANTHROPIC_DEFAULT_OPUS_MODEL -u ANTHROPIC_DEFAULT_HAIKU_MODEL -u ANTHROPIC_DEFAULT_FABLE_MODEL \
	HOME="$T/nohome" CLAUDE_CODE_USE_BEDROCK=1 TT_CONFIG_DIR="$T/famconfig" "$@"; }
expect "llms versions lists a family" 0 LL versions sonnet --tsv
has "newest first" "$T/out" "sonnet	Sonnet 5.5	claude-sonnet-5-5"
expect "llms versions is first-party off Bedrock" 0 env -u CLAUDE_CODE_USE_BEDROCK HOME="$T/nohome" bash "$core/tt-connections/scripts/llms.sh" versions haiku --tsv
has "haiku id" "$T/out" "haiku	Haiku 5.5	claude-haiku-5-5"
CLAUDE_CODE_USE_BEDROCK=1 expect "llms versions gets the Bedrock id" 0 LL versions haiku --tsv
has "Bedrock haiku id" "$T/out" "haiku	Haiku 4.5	us.anthropic.claude-haiku-4-5-20251001-v1:0"
expect "llms versions rejects a family it doesn't know" 2 LL versions gpt
expect "family list needs a subcommand" 2 MC family
expect "family list, nothing chosen" 0 FAMENV bash "$S/model-config.sh" family list --tsv
has "sonnet follows the newest" "$T/out" "sonnet	-	claude:us.anthropic.claude-sonnet-5-5	Sonnet 5.5	newest"
has "fable follows the newest" "$T/out" "fable	-	claude:us.anthropic.claude-fable-5-1	Fable 5.1	newest"
has "each row lists the versions of the family, qualified" "$T/out" "claude:us.anthropic.claude-sonnet-5-5=Sonnet 5.5;claude:us.anthropic.claude-sonnet-5=Sonnet 5;"
has "and says a pin can be changed now" "$T/out" "	ok"
expect "family env pins every alias to the newest" 0 FAMENV bash "$S/model-config.sh" family env
has "sonnet exported" "$T/out" "ANTHROPIC_DEFAULT_SONNET_MODEL=us.anthropic.claude-sonnet-5-5"
has "opus exported" "$T/out" "ANTHROPIC_DEFAULT_OPUS_MODEL=us.anthropic.claude-opus-5-5"
has "haiku exported" "$T/out" "ANTHROPIC_DEFAULT_HAIKU_MODEL=us.anthropic.claude-haiku-5-5"
expect "a user's own pin is left alone" 0 FAMENV ANTHROPIC_DEFAULT_SONNET_MODEL=my-own-model bash "$S/model-config.sh" family env
hasnt "own sonnet not exported" "$T/out" "ANTHROPIC_DEFAULT_SONNET_MODEL"
has "the rest still are" "$T/out" "ANTHROPIC_DEFAULT_OPUS_MODEL="
FAMENV ANTHROPIC_DEFAULT_SONNET_MODEL=my-own-model bash "$S/model-config.sh" family list --tsv >"$T/out"
has "listed as the user's own" "$T/out" "sonnet	-	claude:my-own-model	-	own"
expect "pin a family" 0 FAMENV bash "$S/model-config.sh" family set sonnet us.anthropic.claude-sonnet-4-6
FAMENV bash "$S/model-config.sh" family list --tsv >"$T/out"
has "the pin is listed, qualified" "$T/out" "sonnet	claude:us.anthropic.claude-sonnet-4-6	claude:us.anthropic.claude-sonnet-4-6	Sonnet 4.6	chosen"
has "and kept qualified in the pin file" "$T/famconfig/family-versions.tsv" "sonnet	claude:us.anthropic.claude-sonnet-4-6"
FAMENV ANTHROPIC_DEFAULT_SONNET_MODEL=my-own-model bash "$S/model-config.sh" family env >"$T/out"
has "a pin beats the user's own setup" "$T/out" "ANTHROPIC_DEFAULT_SONNET_MODEL=us.anthropic.claude-sonnet-4-6"
env -u CLAUDE_CODE_USE_BEDROCK -u ANTHROPIC_DEFAULT_SONNET_MODEL -u ANTHROPIC_DEFAULT_OPUS_MODEL -u ANTHROPIC_DEFAULT_HAIKU_MODEL -u ANTHROPIC_DEFAULT_FABLE_MODEL HOME="$T/nohome" TT_CONFIG_DIR="$T/famconfig" bash "$S/model-config.sh" family list --tsv >"$T/out"
has "a pin this backend doesn't list is ignored" "$T/out" "sonnet	-	claude:claude-sonnet-5-5	Sonnet 5.5	newest"
expect "a version of another family is refused" 2 FAMENV bash "$S/model-config.sh" family set opus us.anthropic.claude-sonnet-4-6
expect "an unknown version is refused" 2 FAMENV bash "$S/model-config.sh" family set sonnet claude-nonsense-9
has "and lists the ones it has" "$T/out" "one of: claude:us.anthropic.claude-sonnet-5-5 claude:us.anthropic.claude-sonnet-5 "
expect "an unknown family is refused" 2 FAMENV bash "$S/model-config.sh" family set cat x
expect "family set needs two arguments" 2 FAMENV bash "$S/model-config.sh" family set sonnet
expect "clear a pin" 0 FAMENV bash "$S/model-config.sh" family set sonnet -
FAMENV bash "$S/model-config.sh" family env >"$T/out"
has "back to the newest" "$T/out" "ANTHROPIC_DEFAULT_SONNET_MODEL=us.anthropic.claude-sonnet-5-5"
[ ! -s "$T/famconfig/family-versions.tsv" ] && ok "the pin file is empty again" || bad "the pin file is empty again" "$(cat "$T/famconfig/family-versions.tsv")"
# ---- the toolbox's half of the provider contract: capabilities, provider actions, provider:model-id choices
echo "# provider-qualified models and actions"
expect "llms capabilities" 0 LL capabilities --tsv
has "the model-configuration token" "$T/out" "provider-model-config-v1"
has "the provider-actions token" "$T/out" "provider-actions-v1"
[ "$(wc -l <"$T/out" | tr -d ' ')" = 2 ] && ok "and nothing else" || bad "and nothing else" "$(cat "$T/out")"
expect "capabilities takes no other argument" 2 LL capabilities --nope
last_field() { awk -F'\t' -v p="$1" '$1 == p { print $NF }' "$T/out"; }
TT_LLMS_HOME="$T/llms-act" TT_CODEX_BIN="$T/none-codex" expect "status rows end with the actions" 0 LL status --tsv
[ "$(last_field claude)" = refresh ] && ok "claude connected: refresh only (it stays)" || bad "claude connected: refresh only" "$(last_field claude)"
[ "$(last_field copilot)" = "sign-in,connect" ] && ok "an installed tool not connected: sign-in, connect" || bad "an installed tool not connected" "$(last_field copilot)"
[ "$(last_field codex)" = install ] && ok "a tool that is not installed: install" || bad "a tool that is not installed" "$(last_field codex)"
TT_LLMS_HOME="$T/llms-act" TT_CODEX_BIN="$T/none-codex" bash "$core/tt-connections/scripts/llms.sh" connect copilot >/dev/null
TT_LLMS_HOME="$T/llms-act" TT_CODEX_BIN="$T/none-codex" expect "after connecting" 0 LL status --tsv
[ "$(last_field copilot)" = "refresh,disconnect" ] && ok "a connected tool: refresh, disconnect" || bad "a connected tool" "$(last_field copilot)"
TT_LLMS_HOME="$T/llms-act" TT_CODEX_BIN="$T/none-codex" TT_COPILOT_BIN="$T/none-copilot" expect "with the tool gone" 0 LL status --tsv
[ "$(last_field copilot)" = "install,disconnect" ] && ok "connected but gone: install, disconnect" || bad "connected but gone" "$(last_field copilot)"
TT_LLMS_HOME="$T/llms-act" TT_CLAUDE_BIN="$T/none-claude" expect "claude's command gone" 0 LL status --tsv
[ "$(last_field claude)" = install ] && ok "claude gone: install (never disconnect)" || bad "claude gone" "$(last_field claude)"

QC() { TT_CONFIG_DIR="$T/qcfg" bash "$S/model-config.sh" "$@"; }
rm -rf "$T/qcfg"
expect "the shipped session role is claude:sonnet" 0 QC list --tsv
has "qualified in the table" "$T/out" "The main session itself: what a workflow start launches claude with	claude:sonnet	-	claude:sonnet	-"
expect "get gives Claude's own id" 0 QC get session
has "bare for the Agent tool" "$T/out" "model=sonnet effort=-"
expect "set takes a qualified model" 0 QC set coder claude:opus low
has "and says so" "$T/out" "model=claude:opus"
grep -qF "coder	claude:opus	low" "$T/qcfg/modes/recommended.tsv" && ok "it is saved qualified" || bad "it is saved qualified" "$(cat "$T/qcfg/modes/recommended.tsv")"
expect "a bare id with one match is accepted" 0 QC set coder haiku -
grep -qF "coder	claude:haiku	-" "$T/qcfg/modes/recommended.tsv" && ok "and saved qualified" || bad "and saved qualified" "$(cat "$T/qcfg/modes/recommended.tsv")"
expect "get still prints the alias" 0 QC get coder
has "bare id" "$T/out" "model=haiku effort=-"
expect "a model nobody offers is refused" 2 QC set coder claude:gpt-5 high
has "naming the ones there are" "$T/out" "claude:sonnet"
expect "a model of a provider that is not connected is refused" 2 QC set coder copilot:gpt-5 low
expect "args takes a qualified model" 0 QC args --model claude:opus --effort high
has "and passes Claude's id on" "$T/out" "--model opus --effort high"
expect "args takes a qualified specific version" 0 QC args --model claude:claude-sonnet-5-5
has "the version's own id" "$T/out" "--model claude-sonnet-5-5"
# a second provider whose model can run, with an id Claude has too
export AMB_HOME="$T/llms-amb"
TT_LLMS_HOME="$AMB_HOME" bash "$core/tt-connections/scripts/llms.sh" connect codex >/dev/null
mkdir -p "$AMB_HOME/models.d"; printf 'sonnet\tSonnet twin\t-\tyes\ngpt-5-codex\tGPT-5 Codex\tlow,high\tyes\n' >"$AMB_HOME/models.d/codex.tsv"
QA() { TT_LLMS_HOME="$AMB_HOME" TT_CONFIG_DIR="$T/qcfg-amb" bash "$S/model-config.sh" "$@"; }
rm -rf "$T/qcfg-amb"
expect "an id two providers have is not guessed" 2 QA set coder sonnet -
has "and says to name the provider" "$T/out" "provider:model-id"
expect "the exact choice is taken" 0 QA set coder codex:sonnet -
expect "list shows the other provider's model" 0 QA list --tsv
has "qualified with its provider" "$T/out" "codex:sonnet"
expect "get refuses a role set to another provider" 2 QA get coder
has "and says what to do" "$T/out" "can't run a skill"
expect "args refuses another provider's model" 2 QA args --model codex:gpt-5-codex
has "saying it is not Claude's" "$T/out" "not a Claude model"
expect "claude's own twin still works" 0 QA set coder claude:sonnet -
# saved bare values from before: qualified when one model has them, unresolved otherwise
mkdir -p "$T/qcfg/modes"; printf 'coder\topus\thigh\nadversary\tnonesuch\t-\n' >"$T/qcfg/modes/recommended.tsv"
expect "a saved bare id with one match is read as qualified" 0 QC list --tsv
has "coder is claude:opus" "$T/out" "claude:opus	high	claude:sonnet	-"
has "an unmatched one stays as saved" "$T/out" "	nonesuch	-	claude:opus	high"
expect "get still works for the resolved one" 0 QC get coder
has "bare for the Agent tool" "$T/out" "model=opus effort=high"
expect "get refuses the unresolved one" 2 QC get adversary
has "asking for a new choice" "$T/out" "matches no model (or several)"
expect "the text list marks it" 0 QC list
has "unresolved" "$T/out" "(unresolved)"
expect "save will not copy an unresolved model" 2 QC save mine
has "naming the role" "$T/out" "adversary"
expect "a new choice fixes it" 0 QC set adversary claude:opus high
expect "and save works" 0 QC save mine
grep -qF "coder	claude:opus	high" "$T/qcfg/modes/mine.tsv" && ok "saved qualified" || bad "saved qualified" "$(cat "$T/qcfg/modes/mine.tsv")"
printf 'session\tnonesuch\t-\n' >"$T/qcfg/modes/mine.tsv"
expect "args refuses an unresolved session model" 2 QC args
mkdir -p "$T/qcfg-amb/modes"; printf 'tt-approach\tsonnet\t-\n' >"$T/qcfg-amb/modes/recommended.tsv"
expect "a stage note refuses an ambiguous model" 1 QA stage-note tt-approach
# family pins are Claude's, qualified, and kept while Claude's command is gone
rm -rf "$T/famconfig2"
FAM2() { env -u ANTHROPIC_DEFAULT_SONNET_MODEL -u ANTHROPIC_DEFAULT_OPUS_MODEL -u ANTHROPIC_DEFAULT_HAIKU_MODEL -u ANTHROPIC_DEFAULT_FABLE_MODEL \
	HOME="$T/nohome" CLAUDE_CODE_USE_BEDROCK=1 TT_CONFIG_DIR="$T/famconfig2" "$@"; }
expect "pin a family with a qualified version" 0 FAM2 bash "$S/model-config.sh" family set opus claude:us.anthropic.claude-opus-4-8
has "the pin file keeps it qualified" "$T/famconfig2/family-versions.tsv" "opus	claude:us.anthropic.claude-opus-4-8"
expect "another provider's version is refused" 2 FAM2 bash "$S/model-config.sh" family set opus codex:gpt-5
has "saying only Claude's" "$T/out" "only Claude's versions"
expect "family env prints bare ids" 0 FAM2 bash "$S/model-config.sh" family env
has "the pinned alias" "$T/out" "ANTHROPIC_DEFAULT_OPUS_MODEL=us.anthropic.claude-opus-4-8"
hasnt "never qualified" "$T/out" "claude:"
FAM2 TT_CLAUDE_BIN="$T/none-claude" bash "$S/model-config.sh" family list --tsv >"$T/out"
has "with Claude's command gone the pin is kept and shown" "$T/out" "opus	claude:us.anthropic.claude-opus-4-8	claude:us.anthropic.claude-opus-4-8	Opus 4.8	chosen"
has "as unavailable" "$T/out" "	unavailable"
expect "a pin can't be changed then" 2 FAM2 TT_CLAUDE_BIN="$T/none-claude" bash "$S/model-config.sh" family set sonnet claude:us.anthropic.claude-sonnet-4-6
has "saying Claude's command is missing" "$T/out" "isn't installed"
expect "family env is blocked then" 1 FAM2 TT_CLAUDE_BIN="$T/none-claude" bash "$S/model-config.sh" family env
[ ! -s "$T/out" ] || has "with the reason" "$T/out" "isn't installed"
printf 'haiku\tus.anthropic.claude-haiku-4-5-20251001-v1:0\n' >"$T/famconfig2/family-versions.tsv"
expect "an older pin file with a bare id" 0 FAM2 bash "$S/model-config.sh" family list --tsv
has "is read as Claude's" "$T/out" "haiku	claude:us.anthropic.claude-haiku-4-5-20251001-v1:0"
# every role is wired into a skill, and every wired role exists
roles=$(awk -F'\t' '$1 !~ /^#/ && $2 == "sub" { print $1 }' "$core/tt-common/model-roles.tsv")
used=$(grep -rhoE 'model-config\.sh get [a-z][a-z-]*' "$root"/plugins/*/skills/tt-*/ --include=*.md | awk '{ print $3 }' | sort -u)
for r in $roles; do printf '%s\n' "$used" | grep -qx "$r" && ok "role $r is used by a skill" || bad "role $r is used by a skill" "no 'model-config.sh get $r' in any skill"; done
for r in $used; do printf '%s\n' "$roles" | grep -qx "$r" && ok "skill role $r is registered" || bad "skill role $r is registered"; done
hardcoded=$(grep -rln 'model: sonnet' "$root"/plugins/*/skills/tt-*/ --include=*.md || true)
[ -z "$hardcoded" ] && ok "no skill hard-codes a model" || bad "no skill hard-codes a model" "$hardcoded"
# the main session's model and effort reach a launcher
MC use recommended >/dev/null
expect "set the session" 0 MC set session opus high
expect "args follow the session setting" 0 MC args
has "session flags" "$T/out" "--model opus --effort high"
expect "an explicit value beats the setting" 0 MC args --effort low
has "mixed flags" "$T/out" "--model opus --effort low"
expect "start prints the session setting" 0 wf start
has "session line" "$T/out" "Session setting (tt-config): model=opus effort=high"
expect "lite start prints it too" 0 lw start
has "session line in lite" "$T/out" "Session setting (tt-config): model=opus effort=high"
expect "handoff shows the flags" 0 hf --show --prefix Other --entry tt-workflow "$HF"
has "handoff flags from the setting" "$T/out" "Flags: --model opus --effort high"
expect "handoff takes explicit flags" 0 hf --show --prefix Other --entry tt-workflow --model sonnet --effort - "$HF"
has "explicit model" "$T/out" "Flags: --model sonnet"
hasnt "explicit inherit effort" "$T/out" "--effort"
expect "handoff rejects an unknown model" 2 hf --show --prefix Other --entry tt-workflow --model gpt-5 "$HF"
MC set session - - >/dev/null
expect "start prints nothing when inherited" 0 wf start
hasnt "no session line" "$T/out" "Session setting"
expect "handoff adds no flags when inherited" 0 hf --show --prefix Other --entry tt-workflow "$HF"
hasnt "no flags line" "$T/out" "Flags:"
unset TT_CONFIG_DIR

echo "# tt-event.sh"
EV="$S/tt-event.sh"
LG="$TT_EVENTS_HOME/events.jsonl"
export TT_EVENTS_HOME="$T/ev-emit"; LG="$TT_EVENTS_HOME/events.jsonl"
mkdir -p "$T/evdir"
expect "emit a stage event" 0 bash "$EV" emit plan.scope_closed --prefix Demo --folder "$T/evdir" --skill tt-adversarial-plan
has "recorded" "$T/out" "recorded: "
has "event in the ledger" "$LG" '"event":"plan.scope_closed"'
has "route defaults to full" "$LG" '"route":"full"'
has "source is skill" "$LG" '"source":"skill","skill":"tt-adversarial-plan","approx":false'
expect "the same key again" 0 bash "$EV" emit plan.scope_closed --prefix Demo --folder "$T/evdir"
has "already recorded" "$T/out" "already recorded: "
[ "$(wc -l <"$LG" | tr -d ' ')" = 1 ] && ok "no second line" || bad "no second line"
expect "a qualifier is a new key" 0 bash "$EV" emit build.unit_validated --prefix Demo --folder "$T/evdir" --qualifier WU1
has "qualifier recorded" "$LG" '"qualifier":"WU1"'
expect "a quote in the prefix" 0 bash "$EV" emit plan.signed_off --prefix 'A"B' --folder "$T/evdir"
has "quote escaped" "$LG" '"prefix":"A\"B"'
expect "unknown event" 2 bash "$EV" emit plan.nope --prefix Demo --folder "$T/evdir"
expect "missing prefix" 2 bash "$EV" emit plan.signed_off --folder "$T/evdir"
expect "bad route" 2 bash "$EV" emit plan.signed_off --prefix Demo --folder "$T/evdir" --route sideways
n=$(wc -l <"$LG" | tr -d ' ')
TT_EVENTS=off expect "off switch" 0 bash "$EV" emit plan.approach_closed --prefix Demo --folder "$T/evdir"
[ "$(wc -l <"$LG" | tr -d ' ')" = "$n" ] && ok "off writes nothing" || bad "off writes nothing"
touch "$T/blocker"
TT_EVENTS_HOME="$T/blocker/x" expect "an unusable home still exits 0" 0 bash "$EV" emit plan.approach_closed --prefix Demo --folder "$T/evdir" --source skill
bad_lines=$(awk '!/^\{"v":1,"ts":"[0-9T:Z-]+","event":"[a-z_.]+","key":".+","route":"(full|lite|debug)","prefix":".*","folder":".+","project":".+","qualifier":".*","source":"(skill|reconcile)","skill":".*","approx":(true|false)\}$/' "$LG" | wc -l | tr -d ' ')
[ "$bad_lines" = 0 ] && ok "every ledger line has the v1 shape" || bad "every ledger line has the v1 shape" "$bad_lines bad"
expect "events lists the names" 0 bash "$EV" events
has "events has build.complete" "$T/out" "build.complete"
expect "where" 0 bash "$EV" where
has "where prints the ledger" "$T/out" "events.jsonl"
n=$(wc -l <"$LG" | tr -d ' ')
expect "emit a plan revision" 0 bash "$EV" emit plan.revised --prefix Demo --folder "$T/evdir" --skill tt-tech-plan-review --qualifier 2
has "revision event in the ledger" "$LG" '"event":"plan.revised"'
has "revision qualifier" "$LG" '"qualifier":"2"'
grep -F '"event":"plan.revised"' "$LG" | grep -qF '"route":"full"' && ok "a plan revision is on the full route" || bad "a plan revision is on the full route"
[ "$(wc -l <"$LG" | tr -d ' ')" = $((n + 1)) ] && ok "one line added" || bad "one line added"
expect "the same revision again" 0 bash "$EV" emit plan.revised --prefix Demo --folder "$T/evdir" --skill tt-tech-plan-review --qualifier 2
has "revision already recorded" "$T/out" "already recorded"
[ "$(wc -l <"$LG" | tr -d ' ')" = $((n + 1)) ] && ok "a repeat adds no line" || bad "a repeat adds no line"
expect "a later revision is a new key" 0 bash "$EV" emit plan.revised --prefix Demo --folder "$T/evdir" --skill tt-tech-plan-review --qualifier 3
[ "$(wc -l <"$LG" | tr -d ' ')" = $((n + 2)) ] && ok "a later revision adds a line" || bad "a later revision adds a line"
expect "emit a unit reopened" 0 bash "$EV" emit build.unit_reopened --prefix Demo --folder "$T/evdir" --skill tt-execute --qualifier WU1-r2
has "reopen event in the ledger" "$LG" '"event":"build.unit_reopened"'
has "reopen qualifier" "$LG" '"qualifier":"WU1-r2"'
expect "events lists the new names" 0 bash "$EV" events
has "events has plan.revised" "$T/out" "plan.revised"
has "events has build.unit_reopened" "$T/out" "build.unit_reopened"

echo "# tt-event.sh from status-set.sh"
export TT_EVENTS_HOME="$T/ev-set"; LG="$TT_EVENTS_HOME/events.jsonl"
mkdir -p "$T/evset"
for f in "$F"/*.md; do sed "s#REPO#$T/repo#g" "$f" >"$T/evset/$(basename "$f")"; done
EST="$T/evset/Demo - Task Status.md"
expect "a task change emits nothing" 0 bash "$S/status-set.sh" "$EST" T01 "In Progress"
[ ! -f "$LG" ] && ok "no ledger yet" || bad "no ledger yet" "$(cat "$LG")"
expect "unit Done" 0 bash "$S/status-set.sh" "$EST" WU1 Done
has "unit event" "$LG" '"event":"build.unit_validated"'
has "unit qualifier" "$LG" '"qualifier":"WU1"'
hasnt "not complete yet" "$LG" "build.complete"
has "output is unchanged" "$T/out" "WU1: "
expect "unit Done again" 0 bash "$S/status-set.sh" "$EST" WU1 Done
[ "$(wc -l <"$LG" | tr -d ' ')" = 1 ] && ok "a repeat adds nothing" || bad "a repeat adds nothing"
expect "last unit Done" 0 bash "$S/status-set.sh" "$EST" WU2 Done
has "header State Complete reported" "$T/out" "header State: Complete"
has "complete event" "$LG" '"event":"build.complete"'
has "route full" "$LG" '"route":"full"'
nc=$(grep -c 'build.complete' "$LG")
expect "reopen a unit" 0 bash "$S/status-set.sh" "$EST" --reopen WU1 --revision 2
has "reopen event" "$LG" '"event":"build.unit_reopened"'
grep -F '"event":"build.unit_reopened"' "$LG" | grep -qF '"qualifier":"WU1-r2"' && ok "reopen qualifier" || bad "reopen qualifier"
bash "$S/status-set.sh" "$EST" WU1 Done >/dev/null
expect "reopen at the same revision again" 0 bash "$S/status-set.sh" "$EST" --reopen WU1 --revision 2
[ "$(grep -c '"event":"build.unit_reopened"' "$LG")" = 1 ] && ok "the same reopen adds nothing" || bad "the same reopen adds nothing"
bash "$S/status-set.sh" "$EST" WU1 Done >/dev/null
expect "reopen at a later revision" 0 bash "$S/status-set.sh" "$EST" --reopen WU1 --revision 3
[ "$(grep -c '"event":"build.unit_reopened"' "$LG")" = 2 ] && ok "a later revision adds a line" || bad "a later revision adds a line"
[ "$(grep -c 'build.complete' "$LG")" = "$nc" ] && ok "a reopen adds no complete event" || bad "a reopen adds no complete event"
bash "$S/status-set.sh" "$EST" WU1 Done >/dev/null

echo "# tt-event.sh from status-init.sh"
export TT_EVENTS_HOME="$T/ev-init"; LG="$TT_EVENTS_HOME/events.jsonl"
mkdir -p "$T/evinit"
sed "s#REPO#$T/repo#g" "$F/Demo - Task Breakdown.md" >"$T/evinit/Demo - Task Breakdown.md"
expect "status-init writes a Task Status" 0 bash "$S/status-init.sh" "$T/evinit/Demo - Task Breakdown.md" "$T/evinit/Demo - Task Status.md"
has "wrote line is unchanged" "$T/out" "all Todo"
has "breakdown event" "$LG" '"event":"breakdown.written"'

echo "# tt-event.sh reconcile"
export TT_EVENTS_HOME="$T/ev-rec"; LG="$TT_EVENTS_HOME/events.jsonl"
expect "reconcile a finished feature" 0 bash "$EV" reconcile "$T/evset"
for e in explore.focus_confirmed:no plan.requirements_closed:yes plan.whole_closed:yes plan.signed_off:yes breakdown.written:yes build.unit_validated:yes build.complete:yes; do
	name=${e%%:*}; want=${e##*:}
	if [ "$want" = yes ]; then has "reconciled $name" "$LG" "\"event\":\"$name\""; else hasnt "no $name" "$LG" "\"event\":\"$name\""; fi
done
has "reconciled rows are approximate" "$LG" '"source":"reconcile"'
has "approx flag" "$LG" '"approx":true'
n=$(wc -l <"$LG" | tr -d ' ')
expect "reconcile twice" 0 bash "$EV" reconcile "$T/evset"
[ "$(wc -l <"$LG" | tr -d ' ')" = "$n" ] && ok "second reconcile adds nothing" || bad "second reconcile adds nothing"
# a draft plan: only its Closed stages
mkdir -p "$T/evdraft"
cat >"$T/evdraft/Mini - Tech Plan.md" <<'EOF'
# Mini
- Status: Draft

**Stages**

| Stage | Status | Doc |
|---|---|---|
| Familiarisation | Skipped: known area | |
| Requirements | Closed | |
| Scope & Constraints | Closed (challenge skipped: small) | |
| Approach | In progress | |
EOF
export TT_EVENTS_HOME="$T/ev-draft"; LG="$TT_EVENTS_HOME/events.jsonl"
expect "reconcile a draft plan" 0 bash "$EV" reconcile "$T/evdraft"
has "closed stage" "$LG" '"event":"plan.requirements_closed"'
has "closed with a skipped challenge" "$LG" '"event":"plan.scope_closed"'
hasnt "open stage" "$LG" "plan.approach_closed"
hasnt "skipped stage" "$LG" "plan.familiarisation_closed"
hasnt "not signed off" "$LG" "plan.signed_off"
bash "$WS" --tsv "$T/evdraft" >"$T/rows"
stage_is "$T/rows" Mini primary Approach "skipped and note-closed stages are not the open one"
# a signed-off plan: stages the profile left out are not claimed as closed
mkdir -p "$T/evsigned/.tt"
printf -- '- **Status:** Signed off 2026-10-01 · **Revision:** 1\n' >"$T/evsigned/Sg - Comprehensive Tech Plan.md"  # an older folder's name
printf 'scope\toff\nwhole-plan\toff\n' >"$T/evsigned/.tt/workflow-stages.tsv"
export TT_EVENTS_HOME="$T/ev-signed"; LG="$TT_EVENTS_HOME/events.jsonl"
expect "reconcile a signed-off plan with stages left out" 0 bash "$EV" reconcile "$T/evsigned"
has "approach was closed" "$LG" '"event":"plan.approach_closed"'
hasnt "scope was left out" "$LG" "plan.scope_closed"
hasnt "whole-plan was left out" "$LG" "plan.whole_closed"
# the lite and debug routes
mkdir -p "$T/evlite/.tt/Slow - Debug"
cp "$LF/Farewell - Lite Brief.md" "$T/evlite/"; cp "$LF/Slow - debug-log.md" "$T/evlite/.tt/Slow - Debug/debug-log.md"
export TT_EVENTS_HOME="$T/ev-lite"; LG="$TT_EVENTS_HOME/events.jsonl"
expect "reconcile the lite route" 0 bash "$EV" reconcile "$T/evlite"
has "lite brief written" "$LG" '"event":"lite.brief_written"'
has "lite route" "$LG" '"route":"lite"'
has "root cause confirmed" "$LG" '"event":"debug.root_cause_confirmed"'
has "debug route" "$LG" '"route":"debug"'
# workflow.sh state reconciles, and still prints the same state
export TT_EVENTS_HOME="$T/ev-wf"; LG="$TT_EVENTS_HOME/events.jsonl"
TT_WORKFLOW_HOME="$T/wfhome" expect "workflow.sh state" 0 bash "$WF" state "$T/evset"
has "state still prints" "$T/out" "built and validated"
has "state reconciled the ledger" "$LG" '"event":"build.complete"'
unset TT_EVENTS_HOME

echo "# plan-archive.sh"
PA="$S/plan-archive.sh"; KE="$S/keep-earlier.sh"
export TT_EVENTS_HOME="$T/ev-arch"; LG="$TT_EVENTS_HOME/events.jsonl"
# mkset <folder>: a feature folder with a plan set, its working folders and a profile
mkset() {
	rm -rf "$1"; mkdir -p "$1/.tt/Demo - Familiarisation" "$1/.tt/Demo - Plan" "$1/.tt/Demo - Task Breakdown" "$1/.tt/Demo - Questions" "$1/.tt/Demo - Task Status" "$1/.tt/Demo - Review"
	for n in "Comprehensive Tech Plan" "Tech Proposals" "Challenges" "Tech Plan" "Future Iterations" "Task Breakdown" "Task Status" "Familiarisation" "Ticket"; do echo "$n" >"$1/Demo - $n.md"; done
	echo log >"$1/.tt/Demo - Familiarisation/focus-log.md"; echo draft >"$1/.tt/Demo - Plan/draft.md"; echo wait >"$1/.tt/break"
	printf 'plan\toff\nbreakdown\toff\nscope\toff\nexplore\toff\n' >"$1/.tt/workflow-stages.tsv"
}
mkset "$T/arch"
expect "plan-archive: dry run" 0 bash "$PA" "$T/arch" Demo --dry-run
has "plan-archive: dry run lists a document" "$T/out" $'Demo - Comprehensive Tech Plan.md\tfile'
has "plan-archive: dry run lists the plan folder" "$T/out" $'Demo - Plan\tfolder'
has "plan-archive: dry run lists the status folder" "$T/out" $'Demo - Task Status\tfolder'
has "plan-archive: dry run lists the review folder" "$T/out" $'Demo - Review\tfolder'
has "plan-archive: dry run lists the break file" "$T/out" $'break\tfile'
hasnt "plan-archive: dry run leaves the write-up" "$T/out" "Familiarisation"
hasnt "plan-archive: dry run leaves the ticket" "$T/out" "Ticket"
[ -f "$T/arch/Demo - Comprehensive Tech Plan.md" ] && ok "plan-archive: dry run keeps the plan" || bad "plan-archive: dry run keeps the plan"
[ ! -e "$T/arch/.tt/Demo - Earlier versions" ] && ok "plan-archive: dry run makes no archive" || bad "plan-archive: dry run makes no archive"
has "plan-archive: dry run keeps the profile" "$T/arch/.tt/workflow-stages.tsv" $'plan\toff'
[ ! -f "$LG" ] && ok "plan-archive: dry run records no event" || bad "plan-archive: dry run records no event"

expect "plan-archive: moves the set" 0 bash "$PA" "$T/arch" Demo
[ "$(wc -l <"$T/out" | tr -d ' ')" = 1 ] && ok "plan-archive: prints only the path" || bad "plan-archive: prints only the path"
AR=$(tail -n 1 "$T/out")
case "$AR" in "$T/arch/.tt/Demo - Earlier versions/"*) ok "plan-archive: archive folder location" ;; *) bad "plan-archive: archive folder location" "$AR" ;; esac
case "${AR##*/}" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]) ok "plan-archive: archive folder is a stamp" ;; *) bad "plan-archive: archive folder is a stamp" "${AR##*/}" ;; esac
miss=""
for n in "Comprehensive Tech Plan.md" "Tech Proposals.md" "Challenges.md" "Tech Plan.md" "Future Iterations.md" "Task Breakdown.md" "Task Status.md" "Plan" "Task Breakdown" "Questions" "Task Status" "Review"; do
	[ -e "$AR/Demo - $n" ] || miss="$miss $n"
done
[ -e "$AR/break" ] || miss="$miss break"
[ -f "$AR/Demo - Plan/draft.md" ] || miss="$miss draft.md"
[ -z "$miss" ] && ok "plan-archive: everything is in the archive" || bad "plan-archive: everything is in the archive" "missing:$miss"
[ "$(ls -A "$T/arch" | LC_ALL=C sort | tr '\n' ',')" = ".tt,Demo - Familiarisation.md,Demo - Ticket.md," ] && ok "plan-archive: what is left in the folder" || bad "plan-archive: what is left in the folder" "$(ls -A "$T/arch" | tr '\n' ',')"
[ "$(ls -A "$T/arch/.tt" | LC_ALL=C sort | tr '\n' ',')" = "Demo - Earlier versions,Demo - Familiarisation,workflow-stages.tsv," ] && ok "plan-archive: what is left in .tt" || bad "plan-archive: what is left in .tt" "$(ls -A "$T/arch/.tt" | tr '\n' ',')"
[ -f "$T/arch/.tt/Demo - Familiarisation/focus-log.md" ] && ok "plan-archive: the focus log stays" || bad "plan-archive: the focus log stays"
[ "$(wc -l <"$AR/MANIFEST.tsv" | tr -d ' ')" = 13 ] && ok "plan-archive: manifest has 13 lines" || bad "plan-archive: manifest has 13 lines" "$(wc -l <"$AR/MANIFEST.tsv")"
has "plan-archive: manifest lists the break file" "$AR/MANIFEST.tsv" $'break\tfile'
has "plan-archive: copy holds plan" "$AR/workflow-stages.tsv" $'plan\toff'
has "plan-archive: copy holds breakdown" "$AR/workflow-stages.tsv" $'breakdown\toff'
has "plan-archive: copy holds scope" "$AR/workflow-stages.tsv" $'scope\toff'
hasnt "plan-archive: copy leaves explore out" "$AR/workflow-stages.tsv" "explore"
hasnt "plan-archive: live profile loses plan" "$T/arch/.tt/workflow-stages.tsv" $'plan\toff'
hasnt "plan-archive: live profile loses breakdown" "$T/arch/.tt/workflow-stages.tsv" $'breakdown\toff'
hasnt "plan-archive: live profile loses scope" "$T/arch/.tt/workflow-stages.tsv" $'scope\toff'
has "plan-archive: live profile keeps explore" "$T/arch/.tt/workflow-stages.tsv" $'explore\toff'
has "plan-archive: event recorded" "$LG" '"event":"plan.archived"'
has "plan-archive: event qualifier is the stamp" "$LG" "\"qualifier\":\"${AR##*/}\""
[ "$(grep -c '"event":"plan.archived"' "$LG")" = 1 ] && ok "plan-archive: one event" || bad "plan-archive: one event"
bash "$WS" --tsv "$T/arch" >"$T/rows"
awk -F'\t' '$1=="Demo" && $2=="primary" && $3=="explored" {f=1} END {exit !f}' "$T/rows" && ok "plan-archive: the feature is explored again" || bad "plan-archive: the feature is explored again" "$(cut -f1-3 "$T/rows" | head -n 5)"

mkdir -p "$T/archnone"; echo x >"$T/archnone/Demo - Familiarisation.md"
expect "plan-archive: no plan is refused" 1 bash "$PA" "$T/archnone" Demo
[ ! -e "$T/archnone/.tt" ] && ok "plan-archive: a refusal creates nothing" || bad "plan-archive: a refusal creates nothing"
expect "plan-archive: no arguments" 2 bash "$PA"
expect "plan-archive: missing folder" 2 bash "$PA" "$T/archmissing" Demo
expect "plan-archive: unknown option" 2 bash "$PA" "$T/arch" Demo --bogus
mkdir -p "$T/archlite"; echo x >"$T/archlite/Demo - Lite Brief.md"; echo y >"$T/archlite/Demo - Task Status.md"
expect "plan-archive: a lite brief alone" 0 bash "$PA" "$T/archlite" Demo
AL=$(tail -n 1 "$T/out")
[ -f "$AL/Demo - Lite Brief.md" ] && [ -f "$AL/Demo - Task Status.md" ] && ok "plan-archive: lite documents archived" || bad "plan-archive: lite documents archived"

# two runs in one second: a date stand-in that answers the stamp format with a fixed value
mkdir -p "$T/dateshim"; real_date=$(command -v date)
cat >"$T/dateshim/date" <<EOF
#!/usr/bin/env bash
case "\$*" in "+%Y-%m-%d-%H%M%S") echo 2030-01-02-030405 ;; *) exec "$real_date" "\$@" ;; esac
EOF
chmod +x "$T/dateshim/date"
mkset "$T/arch2"
before=$(grep -c '"event":"plan.archived"' "$LG")
PATH="$T/dateshim:$PATH" expect "plan-archive: first of two in one second" 0 bash "$PA" "$T/arch2" Demo
echo x >"$T/arch2/Demo - Comprehensive Tech Plan.md"
PATH="$T/dateshim:$PATH" expect "plan-archive: second of two in one second" 0 bash "$PA" "$T/arch2" Demo
ARD="$T/arch2/.tt/Demo - Earlier versions"
[ -d "$ARD/2030-01-02-030405" ] && [ -d "$ARD/2030-01-02-030405-2" ] && ok "plan-archive: two folders in one second" || bad "plan-archive: two folders in one second" "$(ls "$ARD")"
[ -f "$ARD/2030-01-02-030405/MANIFEST.tsv" ] && [ "$(cat "$ARD/2030-01-02-030405/Demo - Comprehensive Tech Plan.md")" = "Comprehensive Tech Plan" ] && ok "plan-archive: the first archive is not overwritten" || bad "plan-archive: the first archive is not overwritten"
[ "$(grep -c '"event":"plan.archived"' "$LG")" = $((before + 2)) ] && ok "plan-archive: two more events" || bad "plan-archive: two more events"
has "plan-archive: first qualifier" "$LG" '"qualifier":"2030-01-02-030405"'
has "plan-archive: second qualifier" "$LG" '"qualifier":"2030-01-02-030405-2"'
unset TT_EVENTS_HOME

echo "# keep-earlier.sh"
mkdir -p "$T/keep/.tt/Demo - Familiarisation" "$T/keep/.tt/Demo - Debug"
echo "focus text" >"$T/keep/.tt/Demo - Familiarisation/focus-log.md"; echo "write-up text" >"$T/keep/Demo - Familiarisation.md"
echo "debug text" >"$T/keep/.tt/Demo - Debug/debug-log.md"; echo "report text" >"$T/keep/Demo - Debug Report.md"
KP=(".tt/Demo - Familiarisation/focus-log.md" "Demo - Familiarisation.md" ".tt/Demo - Debug/debug-log.md" "Demo - Debug Report.md")
EVD="$T/keep/.tt/Demo - Earlier versions"
expect "keep-earlier: copies four" 0 bash "$KE" "$T/keep" "${KP[@]}"
[ "$(wc -l <"$T/out" | tr -d ' ')" = 4 ] && ok "keep-earlier: four lines" || bad "keep-earlier: four lines" "$(cat "$T/out")"
under=1
while IFS= read -r l; do
	case "$l" in "$EVD"/*/*) [ -f "$l" ] || under=0 ;; *) under=0 ;; esac
done <"$T/out"
[ "$under" = 1 ] && ok "keep-earlier: each copy is under the stamp folder" || bad "keep-earlier: each copy is under the stamp folder"
[ "$(sed 's#.*/##' "$T/out" | sort -u | wc -l | tr -d ' ')" = 4 ] && ok "keep-earlier: four distinct names" || bad "keep-earlier: four distinct names"
has "keep-earlier: focus log name" "$T/out" "/.tt__Demo - Familiarisation__focus-log.md"
has "keep-earlier: write-up name" "$T/out" "/Demo - Familiarisation.md"
has "keep-earlier: debug log name" "$T/out" "/.tt__Demo - Debug__debug-log.md"
has "keep-earlier: report name" "$T/out" "/Demo - Debug Report.md"
KD=$(head -n 1 "$T/out"); KD=${KD%/*}
same=1
for r in "${KP[@]}"; do
	c=${r//\//__}
	cmp -s "$T/keep/$r" "$KD/$c" || same=0
done
[ "$same" = 1 ] && ok "keep-earlier: each copy matches its original" || bad "keep-earlier: each copy matches its original"
ls "$T/keep/.tt/Demo - Familiarisation/focus-log.md" "$T/keep/Demo - Familiarisation.md" "$T/keep/.tt/Demo - Debug/debug-log.md" "$T/keep/Demo - Debug Report.md" >/dev/null 2>&1 && ok "keep-earlier: originals stay" || bad "keep-earlier: originals stay"

expect "keep-earlier: a missing file" 0 bash "$KE" "$T/keep" "Demo - Nothing.md"
[ ! -s "$T/out" ] && ok "keep-earlier: a missing file prints nothing" || bad "keep-earlier: a missing file prints nothing" "$(cat "$T/out")"
expect "keep-earlier: path with the folder in front" 0 bash "$KE" "$T/keep" "$T/keep/Demo - Familiarisation.md"
KF=$(tail -n 1 "$T/out")
cmp -s "$KF" "$T/keep/Demo - Familiarisation.md" && ok "keep-earlier: the folder-prefixed path copies the file" || bad "keep-earlier: the folder-prefixed path copies the file" "$KF"
nbefore=$(ls "$EVD" | wc -l | tr -d ' ')
expect "keep-earlier: a path outside the folder" 2 bash "$KE" "$T/keep" "$T/other.md"
expect "keep-earlier: a parent path" 2 bash "$KE" "$T/keep" "../x.md"
[ "$(ls "$EVD" | wc -l | tr -d ' ')" = "$nbefore" ] && ok "keep-earlier: refusals copy nothing" || bad "keep-earlier: refusals copy nothing"
expect "keep-earlier: missing folder" 2 bash "$KE" "$T/keepmissing" "Demo - Familiarisation.md"
expect "keep-earlier: no path" 2 bash "$KE" "$T/keep"
echo plain >"$T/keep/plain.md"
expect "keep-earlier: a name without a prefix" 0 bash "$KE" "$T/keep" "plain.md"
has "keep-earlier: skipped with a line" "$T/out" "no prefix in plain.md"

mkdir -p "$T/keep2"; echo one >"$T/keep2/Demo - Familiarisation.md"
PATH="$T/dateshim:$PATH" expect "keep-earlier: first call in one second" 0 bash "$KE" "$T/keep2" "Demo - Familiarisation.md"
echo two >"$T/keep2/Demo - Familiarisation.md"
PATH="$T/dateshim:$PATH" expect "keep-earlier: second call in one second" 0 bash "$KE" "$T/keep2" "Demo - Familiarisation.md"
K2="$T/keep2/.tt/Demo - Earlier versions"
[ "$(cat "$K2/2030-01-02-030405/Demo - Familiarisation.md" 2>/dev/null)" = one ] && ok "keep-earlier: the first copy is not overwritten" || bad "keep-earlier: the first copy is not overwritten"
[ "$(cat "$K2/2030-01-02-030405-2/Demo - Familiarisation.md" 2>/dev/null)" = two ] && ok "keep-earlier: the second call gets its own folder" || bad "keep-earlier: the second call gets its own folder"

echo "# ids.sh gloss, anchor, linkify"
ID="$root/tools/fixtures/ids"; IDS="$S/ids.sh"
mkdir -p "$T/idsv/.obsidian" "$T/idsm"
cp "$ID"/*.md "$T/idsv/"; cp "$ID"/*.md "$T/idsm/"
IP="$T/idsv/Ids - Tech Plan.md"; IC="$T/idsv/Ids - Challenges.md"; IR="$T/idsv/Ids - Tech Proposals.md"
expect "gloss the plain items" 0 bash "$IDS" gloss "$IP" R1 R2 A1 S1 C1 CD1 NB1
has "gloss R1 stops at the sentence" "$T/out" "R1	Settings are kept between runs"
has "gloss R2 stops at the semicolon" "$T/out" "R2	The loader runs once at start, never twice"
has "gloss drops the proposal cite" "$T/out" "A1	Store settings in one file per profile"
has "gloss S1" "$T/out" "S1	Not a settings editor"
has "gloss CD1 is the decision cell" "$T/out" "CD1	Where settings live"
has "gloss NB1 is the item cell" "$T/out" "NB1	File name casing"
expect "gloss a wrapped item and a removed one" 0 bash "$IDS" gloss "$IP" R3 R4 R5
has "gloss keeps e.g. inside a sentence and cuts long text" "$T/out" "R3	The save path is e.g. the user data folder, whatever the platform calls it, and…"
has "gloss marks a removed item" "$T/out" "R4	(removed) Loader retries"
has "gloss strips links and bold from R5" "$T/out" "R5	The greeting is shown"
expect "gloss an undefined ID" 1 bash "$IDS" gloss "$IP" R1 R9
has "undefined ID prints a question mark" "$T/out" "R9	?"
expect "gloss expands a range" 0 bash "$IDS" gloss "$IP" R1–R3
has "range gives R2" "$T/out" "R2	The loader"
expect "gloss with no ID" 2 bash "$IDS" gloss "$IP" nothing
expect "gloss a Challenges heading beats its glance row" 0 bash "$IDS" gloss "$IC" CH1
has "CH1 is its heading title" "$T/out" "CH1	Loader may run twice on resume"
expect "gloss a proposal heading" 0 bash "$IDS" gloss "$IR" P1
has "P1 is its question" "$T/out" "P1	Where should settings be stored?"
expect "gloss --link in a vault" 0 bash "$IDS" gloss --link "$IP" R1 C1 CD1 §1
has "link to a block id" "$T/out" "[[Ids - Tech Plan#^r1|R1]]"
has "link to the section when there is no block id" "$T/out" "[[Ids - Tech Plan#Constraints|C1]]"
has "link to the table's section" "$T/out" "#Resolved Critical Decisions|CD1]]"
has "link to a step heading" "$T/out" "#§1. Settings store|§1]]"
expect "gloss --link outside a vault" 0 bash "$IDS" gloss --link "$T/idsm/Ids - Tech Plan.md" R1
has "relative Markdown link" "$T/out" "[R1](<Ids - Tech Plan.md#requirements>)"
expect "defined gives the same words" 0 bash "$IDS" defined "$IP"
has "defined excerpt is the gloss" "$T/out" "R1	8	Settings are kept between runs."
expect "anchor reports what is missing" 1 bash "$IDS" anchor "$IP"
has "missing block id" "$T/out" "MISSING	C1	27"
has "different block id" "$T/out" "MISMATCH	C2	28	^c9"
expect "anchor --fix leaves a mismatch" 1 bash "$IDS" anchor --fix "$IP"
has "fixed the missing one" "$IP" "- **C1:** Saving takes under 50 ms on the reference device. ^c1"
has "mismatch left alone" "$IP" "- **C2:** No new third-party packages. ^c9"
has "wrapped item anchored on its last line" "$IP" "must exist before the first write is attempted by any caller. ^r3"
cp "$IP" "$T/idsv/before.txt"
bash "$IDS" anchor --fix "$IP" >/dev/null 2>&1; cmp -s "$IP" "$T/idsv/before.txt" && ok "anchor --fix again changes nothing" || bad "anchor --fix again changes nothing"
printf 'x\r\n- **R1:** A thing.\r\n' >"$T/idsv/crlf.md"
bash "$IDS" anchor --fix "$T/idsv/crlf.md" >/dev/null 2>&1
[ "$(tr -cd '\015' <"$T/idsv/crlf.md" | wc -c)" = 2 ] && has "crlf file keeps its line end" "$T/idsv/crlf.md" "- **R1:** A thing. ^r1" || bad "crlf file keeps its line end"
expect "linkify the challenges" 0 bash "$IDS" linkify --def "$IP" --def "$IR" "$IC"
has "target linked" "$IC" "**Target:** [[Ids - Tech Plan#^r2|R2]]"
has "step linked" "$IC" "[[Ids - Tech Plan#§1. Settings store|§1]]"
has "table cell link has an escaped bar" "$IC" "[[Ids - Tech Plan#^c1\\|C1]]"
has "range left bare" "$IC" "The loader (R1–R3) is assumed once"
has "code left bare" "$IC" '`R9`'
has "fence left bare" "$IC" "R1 stays in code"
has "own heading left bare" "$IC" "### CH1 — Loader may run twice on resume"
has "own glance row left bare" "$IC" "| CH1 | R2 | Accepted |"
cp "$IC" "$T/idsv/before.txt"
bash "$IDS" linkify --def "$IP" --def "$IR" "$IC" >/dev/null 2>&1; cmp -s "$IC" "$T/idsv/before.txt" && ok "linkify again changes nothing" || bad "linkify again changes nothing"
expect "linkify proposals" 0 bash "$IDS" linkify --def "$IP" "$IR"
has "decides line linked" "$IR" "**Decides:** [[Ids - Tech Plan#^a1|A1]], [[Ids - Tech Plan#Resolved Critical Decisions|CD1]]"
expect "a linked document still cites the same IDs" 0 bash "$IDS" cited "$IR"
has "linked cite A1 still seen" "$T/out" "A1	"
has "linked cite CD1 still seen" "$T/out" "CD1	"
expect "linkify needs a definition document" 2 bash "$IDS" linkify "$IC"
expect "style inside a vault" 0 bash "$IDS" style "$IP"
has "vault style" "$T/out" "obsidian"
expect "style outside a vault" 0 bash "$IDS" style "$T/idsm/Ids - Tech Plan.md"
has "plain folder style" "$T/out" "md"

echo "# ids.sh xref: the plan against itself"
mkdir -p "$T/idsq"; cp "$ID"/*.md "$T/idsq/"; IQ="$T/idsq/Ids - Tech Plan.md"
expect "xref: a plan's own cites are all defined" 0 bash "$IDS" xref --prefixes R,S,§,A,CD,NB "$IQ" "$IQ" "$T/idsq/Ids - Tech Proposals.md"
printf '\nSee R99.\n' >>"$IQ"
expect "xref: a plan cites an ID it doesn't define" 1 bash "$IDS" xref --prefixes R,S,§,A,CD,NB "$IQ" "$IQ" "$T/idsq/Ids - Tech Proposals.md"
has "xref: the bad cite is named" "$T/out" "UNDEFINED	R99"

echo "# ids.sh index"
cp -r "$ID" "$T/idsx"
expect "index a feature folder" 0 bash "$IDS" index "$T/idsx"
has "R1 is a plan item" "$T/out" "R1	Ids - Tech Plan.md	8	item	Settings are kept between runs."
has "CD1 is a plan row" "$T/out" "CD1	Ids - Tech Plan.md	33	row	Where settings live"
has "§1 is a plan heading" "$T/out" "§1	Ids - Tech Plan.md	42	heading	Settings store"
has "CH1 is its heading, not its glance row" "$T/out" "CH1	Ids - Challenges.md	8	heading	Loader may run twice on resume"
has "P1 is from the proposals" "$T/out" "P1	Ids - Tech Proposals.md	3	heading	Where should settings be stored?"
has "A1 is the plan's when there is a plan" "$T/out" "A1	Ids - Tech Plan.md	16	item"
hasnt "the lite brief's A1 gives way" "$T/out" "A1	Ids - Lite Brief.md"
has "T01 is the lite brief's when there is no breakdown" "$T/out" "T01	Ids - Lite Brief.md	9	heading	Guard the greeting"
has "D1 is a Task Status row" "$T/out" "D1	Ids - Task Status.md	6	row	Keep the loader guard"
has "H1 is a Debug Log row" "$T/out" "H1	.tt/Ids - Debug/debug-log.md	6	row	The loader runs twice on resume"
# an older folder: the plan under its old name, and the old short summary (with its own A1 row) under the new one
mkdir -p "$T/idso"; cp "$ID/Ids - Tech Plan.md" "$T/idso/Ids - Comprehensive Tech Plan.md"
printf '# Ids: Tech Plan\n\n- **Mirrors revision:** 1 of the comprehensive plan\n\n## Key decisions\n| ID | Decision | Why |\n|---|---|---|\n| A1 | A summary row | no |\n' >"$T/idso/Ids - Tech Plan.md"
expect "index an older folder" 0 bash "$IDS" index "$T/idso"
has "older folder: R1 is the Comprehensive Tech Plan's" "$T/out" "R1	Ids - Comprehensive Tech Plan.md	8	item"
has "older folder: A1 is the Comprehensive Tech Plan's" "$T/out" "A1	Ids - Comprehensive Tech Plan.md	16	item"
hasnt "older folder: the short summary owns nothing" "$T/out" "	Ids - Tech Plan.md	"
mkdir -p "$T/idsl"; cp "$ID/Ids - Lite Brief.md" "$T/idsl/"
expect "index a lite folder" 0 bash "$IDS" index "$T/idsl"
has "lite acceptance without a colon" "$T/out" "A1	Ids - Lite Brief.md	4	item	The greeting shows once per run."
has "second acceptance item" "$T/out" "A2	Ids - Lite Brief.md	5	item	A second start shows nothing."
expect "anchor a lite brief" 1 bash "$IDS" anchor "$T/idsl/Ids - Lite Brief.md"
has "lite acceptance without a block id" "$T/out" "MISSING	A2	5"
mkdir -p "$T/idse"
expect "index an empty folder" 1 bash "$IDS" index "$T/idse"
expect "index needs a folder" 2 bash "$IDS" index "$T/idse/none"

echo "# focus-summary.sh"
FS="$eng/tt-familiarise/scripts/focus-summary.sh"; FD="$root/tools/fixtures/focus"
expect "summarise a focus log" 0 bash "$FS" "$FD/.tt/Foc - Familiarisation/focus-log.md"
has "the focus statement" "$T/out" "**Focus statement:** How a setting gets from the form to the file"
has "Focus topics, with a note after the rating" "$T/out" "**Focus topics:** Settings form; Settings store"
has "background topics" "$T/out" "**Background:** Loader"
has "parked count" "$T/out" "**Parked:** 2 topics"
has "unrated count" "$T/out" "**Not yet rated:** 1 topic"
has "a Markdown link outside a vault" "$T/out" "Full focus log: [focus log](.tt/Foc%20-%20Familiarisation/focus-log.md) ("
hasnt "no wanted change in a full log" "$T/out" "Change wanted"
expect "summarise a lite log" 0 bash "$FS" "$FD/lite-focus-log.md"
has "the wanted change" "$T/out" "**Change wanted:** \"Show the greeting only on the first start\""
has "no unrated line when none" "$T/out" "**Parked:** 0 topics"
hasnt "nothing unrated to report" "$T/out" "Not yet rated"
mkdir -p "$T/vault/.obsidian" "$T/vault/f"; cp "$FD/lite-focus-log.md" "$T/vault/f/"
expect "summarise a log in a vault" 0 bash "$FS" "$T/vault/f/lite-focus-log.md"
has "a wiki link in a vault" "$T/out" "Full focus log: [[lite-focus-log]] ("
expect "a log without a focus statement" 1 bash "$FS" "$FD/empty-log.md"
expect "no such log" 2 bash "$FS" "$FD/none.md"
expect "needs a log" 2 bash "$FS"

echo "# stories.sh"
US="$root/plugins/design/skills/tt-user-stories/scripts/stories.sh"
SF="$root/tools/fixtures/stories"
SD="$T/stories"; mkdir -p "$SD"; cp "$SF/Bag - Design.md" "$SD/"
DOC="$SD/Bag - User Stories.md"
bash "$US" init "$SF/Bag - Design.md" "$SD/stdin.md" >/dev/null
us() { bash "$US" "$@"; }
expect "init" 0 us init "$SD/Bag - Design.md" "$DOC"
has "init: title from the prefix" "$DOC" "# Bag - User Stories"
has "init: wiki link to a design doc beside it" "$DOC" "- **Source:** [[Bag - Design]]"
has "init: Drafting" "$DOC" "- **Status:** Drafting "
expect "init refuses an existing document" 2 us init "$SD/Bag - Design.md" "$DOC"
expect "group add" 0 us group add "$DOC" Inventory "Carrying | holding"
has "a pipe in a cell is escaped" "$DOC" "| Inventory | Carrying \| holding |"
expect "group add: a case-insensitive duplicate" 1 us group add "$DOC" inventory
expect "group add: no pipes in names" 1 us group add "$DOC" "a|b"
expect "group add: Ungrouped is not a group" 1 us group add "$DOC" Ungrouped
expect "add" 0 us add "$DOC" "$SF/pickup.txt"
has "add prints the ID" "$T/out" "US-01"
expect "add a second, proposed" 0 us add "$DOC" "$SF/grab.txt" --proposed
has "next ID" "$T/out" "US-02"
# the rendered story is the template, filled
sed -n '/^```$/,/^```$/p' "$root/plugins/design/skills/tt-user-stories/templates/story.md" | sed '1d;$d' |
	sed -e 's/<id>/US-01/; s/<title>/Pick up an item/; s/<group>/Inventory/; s/<status>/Accepted/; s/<origin>/Design doc/' \
		-e '/<altered>/d; s/<source>/§ Pickup/; s/<article>/a/; s/<as>/player/; s/<want>/to pick up items I walk over/; s/<so_that>/I can use them later/' \
		-e 's/<details>/Walking over an item puts it in the bag.\n\nThe design doesn'"'"'t say how many slots there are./' \
		-e 's/<criteria>/- Given a free slot, when I walk over an item, then it goes in my bag\n- Given a full bag, when I walk over an item, then it stays where it is/' >"$T/us01.want"
awk '/^### US-01:/ { p = 1 } /^### US-02:/ { exit } p' "$DOC" | awk '{ l[NR] = $0 } END { n = NR; while (n > 0 && l[n] == "") n--; for (i = 1; i <= n; i++) print l[i] }' >"$T/us01.got"
cmp -s "$T/us01.want" "$T/us01.got" && ok "the story is the template, filled" || bad "the story is the template, filled" "$(diff "$T/us01.want" "$T/us01.got" | head -5)"
has "group name follows the Groups table's case" "$DOC" "- **Group:** Inventory"
has "proposed" "$DOC" "- **Status:** Proposed"
expect "add: an article in the spec is kept" 0 us add "$DOC" "$SF/sort.txt" --proposed
has "an artist" "$DOC" "**As an** artist, **I want** to sort my bag | by rarity"
has "a balanced fence in the details is kept" "$DOC" "rarity: common < rare"
expect "check a written document" 0 us check "$DOC"
# refused specs
printf 'title: X\nas: p\nwant: w\nso_that: s\ndetails:\n  # a heading\ncriteria:\n  - c\n' >"$T/s1"
expect "spec: a details line starting with #" 1 us add "$DOC" "$T/s1"
printf 'title: X\nas: p\nwant: w\nso_that: s\ndetails:\n  ```\ncriteria:\n  - c\n' >"$T/s2"
expect "spec: an unclosed fence" 1 us add "$DOC" "$T/s2"
printf 'title: X\nas: p\nwant: w\nso_that: s\ndetails:\n  - **Status:** Accepted\ncriteria:\n  - c\n' >"$T/s3"
expect "spec: a details line like a field" 1 us add "$DOC" "$T/s3"
printf 'title: X\nas: p\nwant: **w**\nso_that: s\ncriteria:\n  - c\n' >"$T/s4"
expect "spec: ** in the story line" 1 us add "$DOC" "$T/s4"
printf 'title: X\nas: p\nwant: w\nso_that: s\ncriteria:\n' >"$T/s5"
expect "spec: no criteria" 1 us add "$DOC" "$T/s5"
printf 'title: X\n' >"$T/s6"
expect "add: required fields" 1 us add "$DOC" "$T/s6"; has "names them" "$T/out" "needs: as want so_that criteria"
printf 'title: X\nas: p\nwant: w\nso_that: s\ngroup: Nope\ncriteria:\n  - c\n' >"$T/s7"
expect "add: an unknown group" 1 us add "$DOC" "$T/s7"
printf 'title: X\ncolour: red\n' >"$T/s8"
expect "spec: an unknown key" 1 us add "$DOC" "$T/s8"
hasnt "nothing refused was written" "$DOC" "### US-04"
printf 'title: From stdin
as: p
want: w
so_that: s
criteria:
  - c
' >"$T/stdin.spec"
expect "a spec on stdin" 0 bash -c 'bash "$1" add "$2" - --proposed <"$3"' _ "$US" "$SD/stdin.md" "$T/stdin.spec"
has "the stdin spec was written" "$SD/stdin.md" "### US-01: From stdin"
# hashes and edits
h=$(us show "$DOC" US-02 --tsv | awk -F'\t' '{ print $NF }')
printf 'title: Grab items\n' >"$T/e1"
expect "edit with a stale hash" 3 us edit "$DOC" US-02 "$T/e1" --if 12345
expect "edit with the current hash" 0 us edit "$DOC" US-02 "$T/e1" --altered --if "$h"
has "edit changed the title" "$DOC" "### US-02: Grab items"
has "an alteration is counted" "$DOC" "- **Altered:** 1"
has "the rest of the story is kept" "$DOC" "**I want** to grab items from the floor"
expect "set a title" 0 us set "$DOC" US-02 title "Grab items off the floor"
has "set" "$DOC" "### US-02: Grab items off the floor"
expect "set refuses a newline" 1 us set "$DOC" US-02 title $'a\nb'
# merges, accept, reject
expect "add a merge" 0 us add "$DOC" "$SF/merge.txt" --proposed
has "merge ID" "$T/out" "US-04"
printf 'title: X\norigin: Merge of US-01, US-99\nas: p\nwant: w\nso_that: s\ncriteria:\n  - c\n' >"$T/s9"
expect "add: a merge of a story that isn't there" 1 us add "$DOC" "$T/s9"
expect "accept the merge" 0 us accept "$DOC" US-04
has "merged stories are retired" "$DOC" "| US-01 | Pick up an item | Merged into US-04 |"
has "both of them" "$DOC" "| US-02 | Grab items off the floor | Merged into US-04 |"
hasnt "and gone from Stories" "$DOC" "### US-01:"
expect "accept a retired story" 1 us accept "$DOC" US-01
has "says it is retired" "$T/out" "US-01 is retired (Merged into US-04)"
expect "reject" 0 us reject "$DOC" US-03 "Out | of scope"
has "rejected stories are retired" "$DOC" "| US-03 | Sort the bag | Rejected: Out \| of scope |"
expect "an accepted merge is still valid" 0 us check "$DOC"
expect "IDs are never reused" 0 us add "$DOC" "$SF/grab.txt"
has "next after the retired" "$T/out" "US-05"
# groups
expect "group rename" 0 us group rename "$DOC" Inventory Bag
has "rename moves the stories" "$DOC" "- **Group:** Bag"
hasnt "no story keeps the old name" "$DOC" "- **Group:** Inventory"
expect "group add" 0 us group add "$DOC" Combat
expect "set a group (any case)" 0 us set "$DOC" US-05 group combat
has "set group" "$DOC" "- **Group:** Combat"
expect "group remove --to" 0 us group remove "$DOC" Combat --to Bag
hasnt "the group is gone" "$DOC" "| Combat |"
hasnt "its stories moved" "$DOC" "- **Group:** Combat"
expect "group remove to Ungrouped" 0 us group remove "$DOC" Bag
has "stories go to Ungrouped" "$DOC" "- **Group:** Ungrouped"
expect "status" 0 us status "$DOC" Ready
has "status line" "$DOC" "- **Status:** Ready "
# list --tsv
expect "list" 0 us list "$DOC" --tsv
has "list: next ID" "$T/out" "meta	next	US-06"
has "list: escaped newlines" "$T/out" "it stays where it is	"
grep -q $'^retired\tUS-03\tSort the bag\tRejected: Out | of scope$' "$T/out" && ok "list: retired rows unescaped" || bad "list: retired rows unescaped"
# US-03 vs US-030
cp "$DOC" "$SD/many.md"
printf 'title: More\nas: p\nwant: w\nso_that: s\ncriteria:\n  - c\n' >"$T/more"
for _ in $(seq 1 26); do bash "$US" add "$SD/many.md" "$T/more" >/dev/null; done
expect "show US-30" 0 us show "$SD/many.md" US-30 --tsv
expect "US-030 is not US-03 or US-30" 1 us show "$SD/many.md" US-030 --tsv
# CRLF and hand edits
sed 's/$/\r/' "$DOC" >"$SD/crlf.md"
expect "write a CRLF document" 0 us status "$SD/crlf.md" Updated
[ "$(tr -dc '\r' <"$SD/crlf.md" | wc -c | tr -d ' ')" = "$(wc -l <"$SD/crlf.md" | tr -d ' ')" ] && ok "CRLF kept on every line" || bad "CRLF kept on every line"
expect "check a CRLF document" 0 us check "$SD/crlf.md"
sed 's/^- \*\*Status:\*\* Accepted/- **Status:** Maybe/' "$DOC" >"$SD/broken.md"
expect "check a hand-broken story" 1 us check "$SD/broken.md"; has "names the problem" "$T/out" "Status is Accepted or Proposed"
expect "a write refuses a document with problems" 1 us set "$SD/broken.md" US-04 title Z
awk '/^- \*\*Origin:\*\*/ && !d { o = $0; d = 1; next } /^- \*\*Source:\*\*/ && o != "" { print; print o; o = ""; next } { print }' "$DOC" >"$SD/order.md"
expect "check: a field out of order" 1 us check "$SD/order.md"; has "says tidy" "$T/out" "stories.sh tidy"
expect "tidy" 0 us tidy "$SD/order.md"
expect "tidy lays it out again" 0 us check "$SD/order.md"
{ cat "$DOC"; printf '\n## Notes\n\nKeep this.\n'; } >"$SD/notes.md"
expect "a section of its own is fine" 0 us check "$SD/notes.md"
expect "write with a section of its own" 0 us status "$SD/notes.md" Ready
has "the section is kept" "$SD/notes.md" "Keep this."
ls -a "$SD" | grep -qE '^\..*(lock|[0-9]+)$' && bad "no lock or temp files left" || ok "no lock or temp files left"

echo "# design-review.sh"
DR="$root/plugins/design/skills/tt-design-review/scripts/design-review.sh"
DD="$T/designreview"; mkdir -p "$DD"
dr() { bash "$DR" "$@"; }
cat >"$DD/Bag.md" <<'EOF'
# Bag

## Overview

The bag holds items.

## Pickup

Walk over an item to pick it up.

### Slots

Ten slots.

## Sorting

By rarity.
EOF
RV="$DD/Bag - Design Review.md"
expect "init" 0 dr init "$DD/Bag.md" "$RV"
has "init: title" "$RV" "# Bag - Design Review"
has "init: wiki link to a design doc beside it" "$RV" "- **Source:** [[Bag]]"
has "init: no suggestions yet" "$RV" "| - | No suggestions yet | - |"
expect "init refuses an existing review" 2 dr init "$DD/Bag.md" "$RV"
expect "init needs the design doc" 2 dr init "$DD/None.md" "$DD/x.md"
cat >"$DD/spec.txt" <<'EOF'
area: Full bag behaviour
where: Pickup
why: The doc never says what happens when the bag is full.
wording:
  When the bag is full the item stays on the ground.

  - Never drops an item automatically.
  - Path C:\temp\x stays literal.
---
area: Rollout
why: No plan for shipping.
wording: Ship behind a flag.
---
area: Sorting ties
where: sorting
why: Two items of one rarity.
wording:
  Ties are broken by name.
EOF
expect "add" 0 dr add "$RV" "$DD/spec.txt"
has "add prints the IDs" "$T/out" "DR03"
has "a suggestion is Open" "$RV" "- **Status:** Open"
has "the table lists it" "$RV" "| DR01 | Full bag behaviour | Open |"
has "where defaults to end" "$RV" "- **Where:** end"
has "wording keeps a backslash" "$RV" "  - Path C:\\temp\\x stays literal."
expect "check a written review" 0 dr check "$RV"
printf 'area: A\nwhy: x\nwording: y\n' >"$DD/one.txt"
expect "add: the next ID is never reused" 0 dr add "$RV" "$DD/one.txt"; has "DR04" "$T/out" "DR04"
printf 'area: a|b\nwhy: x\nwording: y\n' >"$DD/pipe.txt"
expect "add: no pipe in an area" 1 dr add "$RV" "$DD/pipe.txt"
printf 'area: A\nwhy: x\nwording:\n  # Title\n' >"$DD/h1.txt"
printf '## A heading\n' >"$DD/h2.txt"
expect "add: no level 1 heading in the wording" 1 dr add "$RV" "$DD/h1.txt"
printf 'area: A\nwhy: x\nwording:\n  ```\n  code\n' >"$DD/fence.txt"
expect "add: a code fence must close" 1 dr add "$RV" "$DD/fence.txt"
printf 'area: A\nwording: y\n' >"$DD/nowhy.txt"
expect "add: needs a why" 1 dr add "$RV" "$DD/nowhy.txt"
expect "add: text that is not under a key" 1 dr add "$RV" "$DD/Bag.md"
: >"$DD/empty.txt"
expect "add: an empty spec" 1 dr add "$RV" "$DD/empty.txt"
expect "decide: accept" 0 dr decide "$RV" DR01 accept
has "accepted" "$RV" "| DR01 | Full bag behaviour | Accepted |"
expect "decide: accept twice" 1 dr decide "$RV" DR01 accept
expect "decide: reject with a reason" 0 dr decide "$RV" DR04 reject "out of scope | for now"
has "the reason" "$RV" "- **Reason:** out of scope | for now"
expect "decide: reopen" 0 dr decide "$RV" DR04 reopen
hasnt "reopening drops the reason" "$RV" "- **Reason:**"
expect "decide: no such suggestion" 1 dr decide "$RV" DR99 accept
expect "decide: not an ID" 1 dr decide "$RV" US-01 accept
expect "decide: an unknown action" 1 dr decide "$RV" DR04 maybe
printf 'Edited wording with \\ backslash.\n\nSecond paragraph.\n' >"$DD/new-wording.txt"
expect "wording" 0 dr wording "$RV" DR01 "$DD/new-wording.txt"
has "the edit is kept" "$RV" "  Edited wording with \\ backslash."
has "marked Edited" "$RV" "- **Edited:** yes"
expect "wording: an Open suggestion can be edited too" 0 dr wording "$RV" DR02 "$DD/new-wording.txt" --where "Overview"
has "where changed" "$RV" "- **Where:** Overview"
expect "wording: from stdin" 0 dr wording "$RV" DR03 - <<<"Ties are broken by name."
expect "wording: no level 2 heading" 1 dr wording "$RV" DR03 "$DD/h2.txt"
# list and show
expect "list" 0 dr list "$RV" --tsv --doc "$DD/Bag.md"
has "list: the doc hash" "$T/out" $'meta	doc	'
has "list: a record" "$T/out" $'dr	DR01	Full bag behaviour	Accepted'
expect "show" 0 dr show "$RV" DR01 --tsv
has "show: the record" "$T/out" $'dr	DR01'
hasnt "show: only that record" "$T/out" "DR02"
expect "show: no such suggestion" 1 dr show "$RV" DR99 --tsv
H=$(bash "$DR" show "$RV" DR04 --tsv | awk -F'\t' '{ print $NF }')
expect "decide --if with the record's hash" 0 dr decide "$RV" DR04 reject --if "$H"
expect "decide --if after it changed" 3 dr decide "$RV" DR04 accept --if "$H"
# confirm
cp "$DD/Bag.md" "$DD/Bag.orig"
expect "confirm refuses an Open suggestion" 1 dr confirm "$RV" DR03 --doc "$DD/Bag.md"
expect "confirm refuses a Rejected suggestion" 1 dr confirm "$RV" DR04 --doc "$DD/Bag.md"
cmp -s "$DD/Bag.md" "$DD/Bag.orig" && ok "a refused confirm leaves the doc alone" || bad "a refused confirm leaves the doc alone"
expect "confirm under a heading" 0 dr confirm "$RV" DR01 --doc "$DD/Bag.md"
has "says where" "$T/out" "under: Pickup"
has "added to the doc" "$DD/Bag.md" "Edited wording with \\ backslash."
awk '/^### Slots/ { s = NR } /^Edited wording/ { e = NR } /^## Sorting/ { n = NR } END { exit !(s < e && e < n) }' "$DD/Bag.md" && ok "after the section's sub-sections, before the next section" || bad "after the section's sub-sections, before the next section"
has "recorded as Added" "$RV" "- **Status:** Added"
has "records the heading" "$RV" "- **Added under:** Pickup"
has "records the text" "$RV" "- **Added text:**"
expect "an Added suggestion can't change" 1 dr decide "$RV" DR01 reject
expect "an Added suggestion's wording can't change" 1 dr wording "$RV" DR01 "$DD/new-wording.txt"
expect "confirm twice" 1 dr confirm "$RV" DR01 --doc "$DD/Bag.md"
expect "check after a confirm" 0 dr check "$RV"
# a heading that isn't there, and a stale doc
HASH=$(bash "$DR" hash "$DD/Bag.md")
expect "accept for a missing heading" 0 dr decide "$RV" DR03 accept
expect "confirm refuses a doc that changed" 3 dr confirm "$RV" DR03 --doc "$DD/Bag.md" --doc-if 1
hasnt "and writes nothing" "$DD/Bag.md" "Ties are broken by name."
expect "confirm into a heading found ignoring case" 0 dr confirm "$RV" DR03 --doc "$DD/Bag.md" --doc-if "$HASH"
has "case-insensitive heading" "$T/out" "under: Sorting"
expect "accept the rollout" 0 dr decide "$RV" DR02 accept
printf 'area: Gone\nwhere: No such heading\nwhy: x\nwording: Text.\n' >"$DD/gone.txt"
G=$(bash "$DR" add "$RV" "$DD/gone.txt" | head -1)
bash "$DR" decide "$RV" "$G" accept >/dev/null
expect "confirm into a heading that isn't there" 0 dr confirm "$RV" "$G" --doc "$DD/Bag.md"
has "a new section" "$T/out" "new section: Gone"
has "the new section is in the doc" "$DD/Bag.md" "## Gone"
has "recorded as a new section" "$RV" "- **Added under:** (new section) Gone"
# line endings
sed 's/$/\r/' "$DD/Bag.orig" >"$DD/Bagc.md"
sed 's/$/\r/' "$RV" >"$DD/Rc.md"
expect "a CRLF review can be changed" 0 dr decide "$DD/Rc.md" DR02 reject
[ "$(tr -dc '\r' <"$DD/Rc.md" | wc -c)" = "$(wc -l <"$DD/Rc.md" | tr -d ' ')" ] && ok "a CRLF review stays CRLF" || bad "a CRLF review stays CRLF"
bash "$DR" decide "$DD/Rc.md" DR02 reopen >/dev/null; bash "$DR" decide "$DD/Rc.md" DR02 accept >/dev/null
expect "confirm into a CRLF doc" 0 dr confirm "$DD/Rc.md" DR02 --doc "$DD/Bagc.md"
[ "$(tr -dc '\r' <"$DD/Bagc.md" | wc -c)" = "$(wc -l <"$DD/Bagc.md" | tr -d ' ')" ] && ok "a CRLF doc stays CRLF" || bad "a CRLF doc stays CRLF"
[ "$(bash "$DR" hash "$DD/Bag.orig")" = "$(sed 's/$/\r/' "$DD/Bag.orig" | bash -c 'tr -d "\r" | cksum | awk "{print \$1}"')" ] && ok "hash is the same with CRLF" || bad "hash is the same with CRLF"
# the layout is checked
sed 's/^- \*\*Status:\*\* Open/- **Status:** Bogus/' "$RV" >"$DD/bad.md"
printf '\n## DR07: Hand written\n\n- **Status:** Bogus\n' >>"$DD/bad.md"
expect "check: problems" 1 dr check "$DD/bad.md"
has "check: names the problem" "$T/out" "problem: DR07 has the status Bogus"
expect "a review with problems refuses a write" 1 dr decide "$DD/bad.md" DR01 reject
# a doc with no trailing newline, and a section right before a heading with no blank line
printf '# Tight\n## One\ntext\n## Two\ntail' >"$DD/Tight.md"
RT="$DD/Tight - Design Review.md"; bash "$DR" init "$DD/Tight.md" "$RT" >/dev/null
printf 'area: Into one\nwhere: One\nwhy: x\nwording: Added to one.\n---\narea: Into two\nwhere: Two\nwhy: x\nwording: Added to two.\n' | bash "$DR" add "$RT" - >/dev/null
bash "$DR" decide "$RT" DR01 accept >/dev/null; bash "$DR" decide "$RT" DR02 accept >/dev/null
expect "confirm before a heading with no blank line" 0 dr confirm "$RT" DR01 --doc "$DD/Tight.md"
expect "confirm at the end of a doc with no final newline" 0 dr confirm "$RT" DR02 --doc "$DD/Tight.md"
printf '# Tight\n## One\ntext\n\nAdded to one.\n\n## Two\ntail\n\nAdded to two.\n' >"$DD/Tight.want"
cmp -s "$DD/Tight.md" "$DD/Tight.want" && ok "tight docs come out well laid out" || bad "tight docs come out well laid out" "$(diff "$DD/Tight.want" "$DD/Tight.md" | head -6)"
# headings in a code fence are not headings
printf '# Fence\n## Real\ntext\n\n```\n## Real\n```\n\n## After\nx\n' >"$DD/Fence.md"
RF="$DD/Fence - Design Review.md"; bash "$DR" init "$DD/Fence.md" "$RF" >/dev/null
printf 'area: F\nwhere: Real\nwhy: x\nwording: Placed.\n' | bash "$DR" add "$RF" - >/dev/null
bash "$DR" decide "$RF" DR01 accept >/dev/null; bash "$DR" confirm "$RF" DR01 --doc "$DD/Fence.md" >/dev/null
awk '/^Placed\./ { p = NR } /^## After/ { a = NR } END { exit !(p && a && p < a) }' "$DD/Fence.md" && grep -c '^## Real' "$DD/Fence.md" | grep -q 2 && ok "a heading inside a code fence is skipped" || bad "a heading inside a code fence is skipped"
expect "no command" 2 dr
expect "an unknown command" 2 dr frobnicate

echo "# resolve-branch.sh"
RB="$eng/tt-branch-review/scripts/resolve-branch.sh"
BR="$T/branches"; mkdir -p "$BR"
(cd "$BR" && git init -q -b main . && git config user.email t@t && git config user.name t && git config core.autocrlf false &&
echo a >a && git add a && git commit -qm one && git checkout -q -b feature/x && echo b >b && git add b && git commit -qm two &&
git checkout -q main) >/dev/null 2>&1
rb() { bash "$RB" --repo "$BR" "$@"; }
expect "a branch against the only candidate base" 0 rb feature/x
has "names the branch" "$T/out" "branch=feature/x"; has "names the base" "$T/out" "base=main"
has "says how it chose" "$T/out" "base_how=only-candidate"; has "counts the commits" "$T/out" "commits=1"
has "counts the files" "$T/out" "files=1"; has "makes a folder-safe slug" "$T/out" "slug=feature-x"
has "no uncommitted changes" "$T/out" "dirty=no"
expect "the checked-out branch is the default" 0 bash -c "git -C '$BR' checkout -q feature/x && bash '$RB' --repo '$BR'"
has "default is the checked-out branch" "$T/out" "branch=feature/x"
(cd "$BR" && echo c >>b)
expect "uncommitted changes are flagged" 0 rb --against main; has "dirty" "$T/out" "dirty=yes"
(cd "$BR" && git checkout -q -- b && git checkout -q main && git branch develop main)
expect "two candidate bases is an exit 1" 1 rb feature/x; has "asks for --against" "$T/out" "Pass --against"
expect "--against settles it" 0 rb feature/x --against develop; has "base is as given" "$T/out" "base_how=given"
expect "main has no other base to compare with" 1 rb main
expect "an unknown branch is an exit 1" 1 rb nope; has "names the missing ref" "$T/out" "no such branch or commit: nope"
expect "an unknown base is an exit 1" 1 rb feature/x --against nope
expect "a branch at its base has nothing to review" 1 rb develop --against main; has "says so" "$T/out" "nothing to review"
(cd "$BR" && git checkout -q --orphan lone && git commit -q --allow-empty -m lone && git checkout -q main) >/dev/null 2>&1
expect "no common ancestor is an exit 1" 1 rb lone --against main; has "says no common ancestor" "$T/out" "no common ancestor"
(cd "$BR" && git checkout -q -b same main && echo z >z && git add z && git commit -qm z && git rm -q z && git commit -qm unz && git checkout -q main) >/dev/null 2>&1
expect "changes that cancel out have no diff" 1 rb same --against main; has "says no file changes" "$T/out" "no file changes"
# a clone's origin/HEAD is the base
git clone -q "$BR" "$T/clone" >/dev/null 2>&1
(cd "$T/clone" && git checkout -q -b topic origin/feature/x) >/dev/null 2>&1
expect "origin/HEAD is the base in a clone" 0 bash "$RB" --repo "$T/clone" topic; has "base is origin/HEAD" "$T/out" "base_how=origin-head"
expect "a remote-only branch is read as origin/<name>" 0 bash "$RB" --repo "$T/clone" feature/x --against main
has "uses the remote ref" "$T/out" "branch=origin/feature/x"
expect "a non-repository is an exit 1" 1 bash "$RB" --repo "$T"
expect "a bad flag is an exit 2" 2 rb --nope

echo "# challenges.sh"
CHS="$S/challenges.sh"; DEC="$S/decide.sh"
CF="$T/chf"; mkdir -p "$CF"; cp "$root/tools/fixtures/challenges/"* "$CF/"
CD="$CF/Ch - Challenges.md"; CSET="$CF/requirements.md"
expect "append a challenge set" 0 bash "$CHS" append "$CD" "$CSET"
has "an At a glance row per challenge" "$CD" "| CH2 | Requirements | significant | R3 / R4 | Open |"
has "the set is in the document" "$CD" "### CH3 — Wording of R1"
hasnt "the end marker is dropped" "$CD" "<!-- tt:end -->"
expect "the same set twice is refused" 1 bash "$CHS" append "$CD" "$CSET"
has "names the clash" "$T/out" "CH1"
printf '## X — challenged 2026-11-03 @ `a`\n\n### CH9 — t\n- **Severity:** minor · **Target:** R1\n- **Outcome:** Open\n- **Resolution:** —\n' >"$CF/part.md"
expect "an incomplete set is refused" 1 bash "$CHS" append "$CD" "$CF/part.md"
expect "a fresh document checks" 0 bash "$CHS" check "$CD"
bash "$CHS" status "$CD" >"$T/out"; has "status counts the open ones" "$T/out" "open=3"
bash "$CHS" list --tsv --stage Requirements "$CD" >"$T/out"
[ "$(wc -l <"$T/out" | tr -d ' ')" = 3 ] && ok "list --tsv --stage" || bad "list --tsv --stage" "$(cat "$T/out")"
printf 'The handler is registered\nonce per panel open.\n' >"$T/take"
expect "record a take" 0 bash "$CHS" take "$CD" CH1 accept <"$T/take"
has "the take sits above the outcome" "$CD" "- **Take:** *Recommend accept.* The handler is registered once per panel open."
expect "a take a minor one can't take" 1 bash "$CHS" take "$CD" CH3 rebut <"$T/take"
expect "a second take replaces the first" 0 bash "$CHS" take "$CD" CH1 rebut <"$T/take"
[ "$(grep -c 'Take:' "$CD")" = 1 ] && ok "one take line" || bad "one take line" "$(grep 'Take:' "$CD")"
bash "$CHS" show "$CD" CH1 >"$T/out"
has "show: the recommended option" "$T/out" "option	rebut	Rebut	The plan stands. Your reason is recorded.	1	1"
has "show: a joined field" "$T/out" "why	The handler is registered twice when the panel is reopened, so the save can run twice for one change."
has "show: the state" "$T/out" "state	open"
expect "rebut needs a reason" 1 bash "$CHS" decide "$CD" CH2 rebut
expect "rebut with a reason" 0 bash "$CHS" decide "$CD" CH2 rebut --note "A toast already shows it"
has "rebutted, with the reason" "$CD" ": A toast already shows it"
has "the row follows" "$CD" "| CH2 | Requirements | significant | R3 / R4 | Rebutted |"
expect "a blocking one can't be dismissed" 1 bash "$CHS" decide "$CD" CH1 dismiss
expect "a minor one can't be deferred" 1 bash "$CHS" decide "$CD" CH3 defer
expect "dismiss a minor one" 0 bash "$CHS" decide "$CD" CH3 dismiss
has "dismissed" "$CD" "minor, not taken up"
FI="$CF/.tt/Ch - Plan/research/fi-notes.md"
expect "defer" 0 bash "$CHS" decide "$CD" CH1 defer --note "after the release"
has "a deferred one is noted for Future Iterations" "$FI" "- CH1 (deferred "
has "with its title and note" "$FI" "A repeated trigger is not covered — after the release"
expect "change a decision: accept" 0 bash "$CHS" decide "$CD" CH1 accept --note "make the save idempotent"
hasnt "the deferral note goes" "$FI" "- CH1 (deferred "
has "accepted, to apply" "$CD" "- **Resolution:** To apply: make the save idempotent"
bash "$CHS" status "$CD" >"$T/out"; has "one to apply" "$T/out" "apply=1"
expect "applied needs the IDs" 1 bash "$CHS" applied "$CD" CH1 ""
expect "applied" 0 bash "$CHS" applied "$CD" CH1 "R2 reworded; new R7"
has "the resolution names the IDs" "$CD" ": R2 reworded; new R7"
expect "an applied one can't be re-decided" 1 bash "$CHS" decide "$CD" CH1 rebut --note x
expect "applied twice is refused" 1 bash "$CHS" applied "$CD" CH1 "again"
expect "the decided document checks" 0 bash "$CHS" check "$CD"
expect "an unknown challenge" 1 bash "$CHS" decide "$CD" CH99 accept
expect "a missing document" 2 bash "$CHS" list "$CF/none.md"
sed 's/| CH3 | Requirements | minor | R1 | Dismissed |/| CH3 | Requirements | minor | R1 | Open |/' "$CD" >"$CF/bad.md"
expect "check finds a row out of step" 1 bash "$CHS" check "$CF/bad.md"
has "says which" "$T/out" "CH3: At a glance says"
# CRLF and a BOM are kept
mkdir -p "$T/chcr"; CR="$T/chcr/Cr - Challenges.md"
{ printf '\357\273\277'; tr -d '\r' <"$root/tools/fixtures/challenges/Ch - Challenges.md" | sed 's/$/\r/'; } >"$CR"
expect "append to a CRLF document" 0 bash "$CHS" append "$CR" "$CSET"
expect "decide in a CRLF document" 0 bash "$CHS" decide "$CR" CH2 accept
[ "$(tr -cd '\r' <"$CR" | wc -c | tr -d ' ')" = "$(wc -l <"$CR" | tr -d ' ')" ] && ok "CRLFs kept" || bad "CRLFs kept"
[ "$(head -c 3 "$CR" | od -An -tx1 | tr -d ' \n')" = efbbbf ] && ok "the BOM is kept" || bad "the BOM is kept"
[ "$(grep -c $'^\357\273\277' "$CR")" = 1 ] && ok "only one BOM" || bad "only one BOM"
# a lock left by a crash is taken over; a fresh one waits, then gives up
mkdir "$T/chcr/.Cr - Challenges.md.lock"; touch -d '5 minutes ago' "$T/chcr/.Cr - Challenges.md.lock"
expect "an old lock is taken over" 0 bash "$CHS" decide "$CR" CH3 dismiss
[ ! -d "$T/chcr/.Cr - Challenges.md.lock" ] && ok "the lock is released" || bad "the lock is released"

echo "# proposals.sh"
PRS="$S/proposals.sh"
PF="$T/prf"; mkdir -p "$PF"; cp "$root/tools/fixtures/proposals/"* "$PF/"
PD="$PF/Pr - Tech Proposals.md"
expect "a document in the template's layout checks" 0 bash "$PRS" check "$PD"
expect "add two proposals" 0 bash "$PRS" add "$PD" "$PF/P2.md" "$PF/P3.md"
has "says which" "$T/out" "added P2 P3"
has "an At a glance row, with the recommendation" "$PD" "| P2 | Where does a failed save go? | Blocking decision | Open | A: Show the error | — |"
hasnt "the end marker is dropped" "$PD" "<!-- tt:end -->"
hasnt "Last updated moves on" "$PD" "- **Last updated:** 2026-11-01 10:00"
expect "the same part twice is refused" 1 bash "$PRS" add "$PD" "$PF/P2.md"
printf '## P9 — x\n\n| | |\n|---|---|\n| **Status** | Decided |\n| **Type** | Approach |\n\n<!-- tt:end -->\n' >"$PF/bad.md"
expect "a part that isn't a new proposal is refused" 1 bash "$PRS" add "$PD" "$PF/bad.md"
expect "the document still checks" 0 bash "$PRS" check "$PD"
bash "$PRS" status "$PD" >"$T/out"; has "one open" "$T/out" "open=1"; has "two done" "$T/out" "done=2"
bash "$PRS" show "$PD" P2 >"$T/out"
has "show: the question" "$T/out" "context	A save can fail on a full disk. Should the error be shown, or the save retried until it works?"
has "show: the recommended option, with its line, benefit and risk" "$T/out" "option	A	Show the error	A toast says the save failed. Benefit: Nothing is lost without a word. Risk: One more message	1	0"
has "show: something else needs words" "$T/out" "option	other	Something else"
hasnt "show: an Open one can't be left" "$T/out" "option	leave"
expect "a Default applied one waits only once asked" 0 bash "$PRS" ask "$PD" P3
bash "$PRS" list --tsv "$PD" >"$T/out"; has "asked: open" "$T/out" "P3	Review item	Default applied	open"
expect "an Open one can't be asked" 1 bash "$PRS" ask "$PD" P2
expect "leave a Default applied one" 0 bash "$PRS" decide "$PD" P3 leave
hasnt "the asked line goes" "$PD" "**Asked:**"
has "and what was applied stays" "$PD" "**Applied for now:** Option A"
expect "an Open one can't be left" 1 bash "$PRS" decide "$PD" P2 leave
expect "an option it doesn't have" 1 bash "$PRS" decide "$PD" P2 Z
expect "other needs words" 1 bash "$PRS" decide "$PD" P2 other
expect "decide" 0 bash "$PRS" decide "$PD" P2 B --note "less noise" --by Sam
has "the status" "$PD" "| **Status** | Decided "
has "the chosen column" "$PD" "| | A: Show the error (Recommended) | B: Retry quietly (Chosen) | C: Both |"
has "the chosen heading line" "$PD" "- **Chosen:** Option B: Retry quietly"
has "who" "$PD" "- **By / when:** Sam, "
has "why" "$PD" "- **Why:** less noise"
has "not chosen" "$PD" "- **Not chosen:** A: Show the error · C: Both"
has "to apply" "$PD" "- **Applied:** not yet"
has "the row follows" "$PD" "| P2 | Where does a failed save go? | Blocking decision | Decided | A: Show the error | B: Retry quietly |"
expect "change it before it is applied" 0 bash "$PRS" decide "$PD" P2 A
has "the mark moves" "$PD" "| | A: Show the error (Recommended) (Chosen) | B: Retry quietly | C: Both |"
[ "$(grep -c 'Chosen:\*\*' "$PD")" = 2 ] && ok "one Decision per proposal" || bad "one Decision per proposal" "$(grep 'Chosen:' "$PD")"
expect "applied" 0 bash "$PRS" applied "$PD" P2
hasnt "the applied line goes" "$PD" "**Applied:** not yet"
expect "a decided one is superseded, not decided again" 1 bash "$PRS" decide "$PD" P2 B
expect "applied twice is refused" 1 bash "$PRS" applied "$PD" P2
expect "other, with words" 0 bash "$PRS" decide "$PD" P3 other --note "make it a setting after all"
has "other is recorded" "$PD" "- **Chosen:** Other: make it a setting after all"
bash "$PRS" list --tsv "$PD" >"$T/out"; has "other waits to be settled" "$T/out" "P3	Review item	Default applied	apply"
expect "supersede" 0 bash "$PRS" supersede "$PD" P1 P2
has "superseded" "$PD" "| **Status** | Superseded by P2 ("
expect "supersede by a proposal that isn't there" 1 bash "$PRS" supersede "$PD" P2 P9
expect "the decided document checks" 0 bash "$PRS" check "$PD"
sed 's/| P2 | Where does a failed save go? | Blocking decision | Decided |/| P2 | Where does a failed save go? | Blocking decision | Open |/' "$PD" >"$PF/bad - Tech Proposals.md"
expect "check finds a row out of step" 1 bash "$PRS" check "$PF/bad - Tech Proposals.md"
has "says which" "$T/out" "P2: At a glance says"
# CRLF and a BOM are kept, and a "|" inside a [[link|label]] stays in its cell
mkdir -p "$T/prcr"; PCR="$T/prcr/Cr - Tech Proposals.md"
{ printf '\357\273\277'; tr -d '\r' <"$root/tools/fixtures/proposals/Pr - Tech Proposals.md" | sed 's/$/\r/'; } >"$PCR"
sed 's/| \*\*Decides\*\* | CD1 |/| **Decides** | [[Cr - Tech Plan#^cd1|CD1]] |/' "$PF/P2.md" >"$T/prcr/P2.md"
expect "add to a CRLF document" 0 bash "$PRS" add "$PCR" "$T/prcr/P2.md"
expect "decide in a CRLF document" 0 bash "$PRS" decide "$PCR" P2 C
[ "$(tr -cd '\r' <"$PCR" | wc -c | tr -d ' ')" = "$(wc -l <"$PCR" | tr -d ' ')" ] && ok "CRLFs kept" || bad "CRLFs kept"
[ "$(head -c 3 "$PCR" | od -An -tx1 | tr -d ' \n')" = efbbbf ] && ok "the BOM is kept" || bad "the BOM is kept"
bash "$PRS" show "$PCR" P2 >"$T/out"; has "a link with a label is read whole" "$T/out" "decides	[[Cr - Tech Plan#^cd1|CD1]]"
# an older document, not in the template's layout, is read without harm
printf '# Old: Tech Proposals\n\n## At a glance\n| # | Question | Status | Decides |\n|---|---|---|---|\n| P1 | Q? | Decided | CD1 |\n\n## P1 — Q?\n**Decides:** CD1 · **Status:** Decided\n\nText.\n' >"$PF/Old - Tech Proposals.md"
bash "$PRS" status "$PF/Old - Tech Proposals.md" >"$T/out"; has "an older document: nothing waits" "$T/out" "open=0"

echo "# questions.sh"
QS="$S/questions.sh"
QF="$T/qf"; QL="$QF/.tt/Qa - Questions/validation-WU3.md"
expect "init a list" 0 bash "$QS" init "$QL" --title "Qa: WU3 engineer checks" --for "the Task Status, WU3" --feature Qa
has "with its title" "$QL" "# Qa: WU3 engineer checks"
expect "init twice is refused" 1 bash "$QS" init "$QL" --title x
expect "init needs a title" 1 bash "$QS" init "$QF/other.md"
printf '%s\n' 'title: The panel shows a toast on a failed save' 'ref: WU3 check 2' 'context: Fill the disk, then save.' \
	'  You should see: "Couldn'"'"'t save".' 'take: The toast code is in src/greet.sh:1.' \
	'option: passed | Passed | It showed as described | recommended' 'option: failed | Failed | Say what you saw | note' '---' \
	'title: Pick a colour' 'option: A | Red: warm | Like a stop sign' 'option: B | Blue | Calm' >"$T/qspec"
expect "add two questions" 0 bash "$QS" add "$QL" <"$T/qspec"
has "numbered" "$T/out" "added Q1 Q2"
has "the context keeps its lines" "$QL" '  You should see: "Couldn'"'"'t save".'
has "an option, marked" "$QL" "  - **passed** — Passed: It showed as described *(recommended)*"
has "a needs-a-note option" "$QL" "  - **failed** — Failed: Say what you saw *(needs a note)*"
has "a colon in a title is kept apart from the detail" "$QL" "  - **A** — Red - warm: Like a stop sign"
printf 'title: One option\noption: a | A\n' >"$T/qbad"
expect "one option is refused" 1 bash "$QS" add "$QL" <"$T/qbad"
printf 'title: Two picks\noption: a | A | x | recommended\noption: b | B | y | recommended\n' >"$T/qbad"
expect "two recommended is refused" 1 bash "$QS" add "$QL" <"$T/qbad"
printf 'title: Odd\nwhat: x\noption: a | A\noption: b | B\n' >"$T/qbad"
expect "an unknown field is refused" 1 bash "$QS" add "$QL" <"$T/qbad"
expect "the list checks" 0 bash "$QS" check "$QL"
bash "$QS" show "$QL" Q1 >"$T/out"
has "show: the context, joined" "$T/out" 'context	Fill the disk, then save. / You should see: "Couldn'"'"'t save".'
has "show: the ref" "$T/out" "ref	WU3 check 2"
has "show: an option" "$T/out" "option	failed	Failed	Say what you saw	0	1"
has "show: the list it is in" "$T/out" "list	Qa: WU3 engineer checks"
expect "a needs-a-note option without one" 1 bash "$QS" decide "$QL" Q1 failed
expect "an option it doesn't have" 1 bash "$QS" decide "$QL" Q1 nope
expect "decide" 0 bash "$QS" decide "$QL" Q1 failed --note "no toast, a beep"
has "the decision, with its title" "$QL" "- **Decision:** failed (Failed)"
has "the note" "$QL" "- **Note:** no toast, a beep"
has "the list's status follows" "$QL" "- **Decided:** 1 of 2"
expect "change it" 0 bash "$QS" decide "$QL" Q1 passed
bash "$QS" list --tsv "$QL" >"$T/out"; has "list: decided, to apply" "$T/out" "Q1	apply	passed	WU3 check 2	The panel shows a toast on a failed save"
expect "applied needs a decision" 1 bash "$QS" applied "$QL" Q2
expect "applied" 0 bash "$QS" applied "$QL" Q1 "check 2 passed"
has "applied, with how" "$QL" ": check 2 passed"
expect "an applied one can't be decided again" 1 bash "$QS" decide "$QL" Q1 failed --note x
expect "decide the other" 0 bash "$QS" decide "$QL" Q2 B
expect "and apply it" 0 bash "$QS" applied "$QL" Q2
has "every one done: the list is Done" "$QL" "- **Status:** Done"
ls "$QF/.tt/Qa - Questions/" | grep -q 'model\|tmp' && bad "no temp files left" "$(ls -a "$QF/.tt/Qa - Questions/")" || ok "no temp files left"
# CRLF and a BOM are kept
QC="$QF/.tt/Qa - Questions/crlf.md"; bash "$QS" init "$QC" --title Crlf >/dev/null
{ printf '\357\273\277'; sed 's/$/\r/' "$QC"; } >"$QC.x" && mv "$QC.x" "$QC"
expect "add to a CRLF list" 0 bash "$QS" add "$QC" <"$T/qspec"
[ "$(tr -cd '\r' <"$QC" | wc -c | tr -d ' ')" = "$(wc -l <"$QC" | tr -d ' ')" ] && ok "CRLFs kept" || bad "CRLFs kept"
[ "$(head -c 3 "$QC" | od -An -tx1 | tr -d ' \n')" = efbbbf ] && ok "the BOM is kept" || bad "the BOM is kept"
# decide.sh finds the lists, and workflow-state.sh says they wait
expect "pending in a folder with a list" 0 bash "$DEC" pending --tsv "$QF"
has "pending: a question, with its list and ref" "$T/out" "$QC	question	Q1	open	Crlf	WU3 check 2	The panel shows a toast on a failed save"
expect "set a question through decide.sh" 0 bash "$DEC" set "$QC" Q2 A
has "recorded" "$QC" "- **Decision:** A (Red - warm)"
expect "show a question through decide.sh" 0 bash "$DEC" show "$QC" Q1; has "with its options" "$T/out" "option	passed"
printf -- '- **Status:** Draft · **Stage:** Requirements\n\n**Stages**\n\n| Stage | Status | Output | Challenges |\n|---|---|---|---|\n| Requirements | In progress | R | |\n' >"$QF/Qa - Tech Plan.md"
bash "$WS" --tsv "$QF" >"$T/rows"; has "workflow-state: questions wait" "$T/rows" "1 question waits for a decision."

echo "# decide.sh"
expect "mode is chat by default" 0 env -u TT_DECIDE bash "$DEC" mode; has "chat" "$T/out" "chat"
TT_DECIDE=elsewhere expect "mode elsewhere" 0 bash "$DEC" mode; has "elsewhere" "$T/out" "elsewhere"
TT_DECIDE=nonsense expect "an unknown mode is chat" 0 bash "$DEC" mode; has "falls back to chat" "$T/out" "chat"
DF="$T/decf"; mkdir -p "$DF"; cp "$root/tools/fixtures/challenges/Ch - Challenges.md" "$DF/"
DD="$DF/Ch - Challenges.md"; bash "$CHS" append "$DD" "$CSET" >/dev/null
expect "pending" 0 bash "$DEC" pending --tsv "$DF"
has "pending: one row per open item" "$T/out" "$DD	challenge	CH1	open	Requirements	blocking	A repeated trigger is not covered"
expect "set through decide.sh" 0 bash "$DEC" set "$DD" CH1 accept
expect "set passes the note" 0 bash "$DEC" set "$DD" CH2 rebut --note "no need"
expect "set refuses what the writer refuses" 1 bash "$DEC" set "$DD" CH3 rebut
bash "$DEC" status "$DF" >"$T/out"
has "status: open" "$T/out" "open=1"; has "status: apply" "$T/out" "apply=1"; has "status: docs" "$T/out" "docs=1"
bash "$DEC" pending --tsv "$DF" >"$T/out"; hasnt "a done item is not pending" "$T/out" "CH2"
expect "show through decide.sh" 0 bash "$DEC" show "$DD" CH3; has "show lists the options" "$T/out" "option	dismiss"
expect "not a decision document" 2 bash "$DEC" show "$DF/../rows" CH1
expect "an empty folder has nothing pending" 0 bash "$DEC" status "$T/stg"; has "nothing open" "$T/out" "open=0"
# workflow-state.sh says so on a draft plan
printf -- '- **Status:** Draft · **Stage:** Requirements\n\n**Stages**\n\n| Stage | Status | Output | Challenges |\n|---|---|---|---|\n| Requirements | Challenge pending | R | |\n' >"$DF/Ch - Tech Plan.md"
bash "$WS" --tsv "$DF" >"$T/rows"; has "workflow-state: challenges wait" "$T/rows" "1 challenge waits for a decision."
bash "$CHS" decide "$DD" CH3 accept >/dev/null
bash "$WS" --tsv "$DF" >"$T/rows"; has "workflow-state: decided ones wait to be applied" "$T/rows" "2 challenges wait to be applied."
cp "$root/tools/fixtures/proposals/Pr - Tech Proposals.md" "$DF/Ch - Tech Proposals.md"
bash "$S/proposals.sh" add "$DF/Ch - Tech Proposals.md" "$root/tools/fixtures/proposals/P2.md" >/dev/null
bash "$WS" --tsv "$DF" >"$T/rows"; has "workflow-state: proposals wait too" "$T/rows" "1 proposal waits for a decision."
bash "$DEC" pending --tsv "$DF" >"$T/out"
has "pending: a proposal" "$T/out" "$DF/Ch - Tech Proposals.md	proposal	P2	open	Blocking decision	blocking	Where does a failed save go?"
expect "set a proposal through decide.sh" 0 bash "$DEC" set "$DF/Ch - Tech Proposals.md" P2 A --note "a toast is enough"
has "the proposal is decided" "$DF/Ch - Tech Proposals.md" "- **Why:** a toast is enough"
bash "$WS" --tsv "$DF" >"$T/rows"; has "workflow-state: both wait to be applied" "$T/rows" "2 challenges and 1 proposal wait to be applied."

echo "# bug.sh"
BUG="$root/plugins/qa/skills/tt-qa-bug/scripts/bug.sh"
BD2="$T/qa-bugs"
cat >"$T/bug-spec.txt" <<'EOF'
title: Login button does nothing on second tap
severity: Critical
feature: T-0042
area: Login
source: A1.2
environment: Android 14, build 1.2.3
summary:
  Tapping Login a second time after a failed attempt does nothing.
steps:
  1. Open the app
  - Enter a wrong password and tap Login
  3. Tap Login again
expected:
  The login is retried.
actual:
  Nothing happens; no spinner.
EOF
expect "bug: validate a good spec" 0 bash "$BUG" validate "$T/bug-spec.txt"
expect "bug: validate refuses a thin spec" 1 bash "$BUG" validate <(printf 'title: x\n')
expect "bug: new" 0 bash "$BUG" new "$BD2" "$T/bug-spec.txt"
has "bug: first ID" "$T/out" "BUG-01"
BF="$BD2/BUG-01 - Login button does nothing on second tap.md"
has "bug: title line" "$BF" "# BUG-01: Login button does nothing on second tap"
has "bug: severity" "$BF" "- **Severity:** Critical"
has "bug: status starts New" "$BF" "- **Status:** New"
has "bug: steps are numbered" "$BF" "2. Enter a wrong password and tap Login"
has "bug: no jira yet" "$BF" "- **Jira:** none"
expect "bug: second bug gets the next ID" 0 bash "$BUG" new "$BD2" "$T/bug-spec.txt"
has "bug: BUG-02" "$T/out" "BUG-02"
expect "bug: check" 0 bash "$BUG" check "$BD2"
bash "$BUG" list "$BD2" --tsv >"$T/out"
has "bug: list row" "$T/out" "BUG-01	Login button does nothing on second tap	Critical	New	T-0042	Login	A1.2	none"
BH=$(grep '^BUG-01' "$T/out" | cut -f11)
expect "bug: set jira with the hash" 0 bash "$BUG" set "$BD2" BUG-01 jira STAR-9 --if "$BH"
has "bug: jira set" "$BF" "- **Jira:** STAR-9"
expect "bug: a stale hash is refused" 3 bash "$BUG" set "$BD2" BUG-01 status Fixed --if "$BH"
expect "bug: bad status refused" 1 bash "$BUG" set "$BD2" BUG-01 status Done
expect "bug: edit renames the file" 0 bash "$BUG" edit "$BD2" BUG-01 <(printf 'title: Login retry does nothing\nactual: still nothing\n')
has "bug: edited actual" "$BD2/BUG-01 - Login retry does nothing.md" "still nothing"
has "bug: edit keeps the steps" "$BD2/BUG-01 - Login retry does nothing.md" "3. Tap Login again"
[ ! -e "$BF" ] && ok "bug: the old file name is gone" || bad "bug: the old file name is gone"
expect "bug: unknown ID" 1 bash "$BUG" show "$BD2" BUG-99
expect "bug: unknown spec field" 1 bash "$BUG" validate <(printf 'colour: red\n')
bash "$BUG" show "$BD2" BUG-01 --tsv >"$T/out"; has "bug: show --tsv" "$T/out" "Tap Login again"
rm "$BD2/BUG-01 - "*.md; bash "$BUG" new "$BD2" "$T/bug-spec.txt" >"$T/out"
has "bug: a deleted lower ID is not reused" "$T/out" "BUG-03"

echo "# test.sh"
TST="$root/plugins/qa/skills/tt-qa-test-plan/scripts/test.sh"
TP="$T/qa-plan/Login - Test Plan.md"
expect "test: init" 0 bash "$TST" init "$TP" --feature T-0042 --title Login
expect "test: init refuses an existing plan" 1 bash "$TST" init "$TP" --feature T-0042
printf 'title: Login\nwhy: The core entry path.\n' | bash "$TST" area add "$TP" - >"$T/out"; has "test: first area" "$T/out" "A1"
printf 'title: Profile\n' | bash "$TST" area add "$TP" - >"$T/out"; has "test: second area" "$T/out" "A2"
bash "$TST" item add "$TP" A1 - >"$T/out" <<'EOF'
title: Wrong password retry
how:
  1. Open the app
  - Enter a wrong password
  3. Tap Login twice
expect:
  The second tap retries.
EOF
has "test: first item" "$T/out" "A1.1"
printf 'title: Right password\nhow: Log in with good credentials\nexpect: The home screen shows\n' | bash "$TST" item add "$TP" A1 - >"$T/out"
has "test: second item" "$T/out" "A1.2"
printf 'title: Avatar\nhow: Open the profile\nexpect: The avatar shows\n' | bash "$TST" item add "$TP" A2 - >"$T/out"
has "test: item in the last area" "$T/out" "A2.1"
has "test: area heading" "$TP" "## A2 - Profile"
has "test: steps are numbered" "$TP" "2. Enter a wrong password"
expect "test: item needs how and expect" 1 bash "$TST" item add "$TP" A1 <(printf 'title: x\n')
expect "test: item in an unknown area" 1 bash "$TST" item add "$TP" A9 <(printf 'title: x\nhow: y\nexpect: z\n')
expect "test: verify" 0 bash "$TST" verify "$TP"
expect "test: check fail with a note and a bug" 0 bash "$TST" check "$TP" A1.1 fail --note "no spinner" --bug BUG-01
expect "test: check pass" 0 bash "$TST" check "$TP" A1.2 pass
expect "test: check blocked" 0 bash "$TST" check "$TP" A2.1 blocked --note "no test account"
expect "test: unknown item" 1 bash "$TST" check "$TP" A1.9 pass
expect "test: unknown result" 1 bash "$TST" check "$TP" A1.1 great
bash "$TST" summary "$TP" --tsv >"$T/out"
has "test: summary total" "$T/out" "total	3	1	1	1	0	0"
has "test: summary area" "$T/out" "area	A1	Login	2	1	1	0	0	0"
bash "$TST" list "$TP" --tsv >"$T/out"
has "test: list a failed item" "$T/out" "item	A1.1	A1	Wrong password retry	1. Open the app\\n2. Enter a wrong password\\n3. Tap Login twice	The second tap retries.	fail	"
has "test: the bug and note ride along" "$T/out" "BUG-01	no spinner"
expect "test: remove refuses an item with results" 1 bash "$TST" remove "$TP" A1.1
expect "test: edit an item" 0 bash "$TST" edit "$TP" A1.1 <(printf 'expect:\n  A spinner shows and a retry is sent.\n')
has "test: edited expect" "$TP" "A spinner shows and a retry is sent."
has "test: edit keeps the steps" "$TP" "3. Tap Login twice"
expect "test: reset puts an item back" 0 bash "$TST" check "$TP" A1.1 reset
bash "$TST" summary "$TP" --tsv >"$T/out"; has "test: reset counts as untested" "$T/out" "total	3	1	0	1	0	1"
expect "test: remove an item without results" 0 bash "$TST" remove "$TP" A1.1
printf 'title: Again\nhow: h\nexpect: e\n' | bash "$TST" item add "$TP" A1 - >"$T/out"
has "test: item IDs are never reused" "$T/out" "A1.3"
expect "test: status Ready" 0 bash "$TST" status "$TP" Ready
has "test: status written" "$TP" "- **Status:** Ready"
expect "test: remove an area with results is refused" 1 bash "$TST" remove "$TP" A2
expect "test: verify after the edits" 0 bash "$TST" verify "$TP"

echo
echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
