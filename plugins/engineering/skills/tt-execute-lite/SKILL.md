---
name: tt-execute-lite
description: >
  Build a small change from a Lite Brief (from tt-lite-brief): create or resume
  its Task Status, run each Agent task in its own tt-coder subagent and each
  Engineer task as a checklist, then validate the work unit (the agent checks
  by script, the engineer's inline in chat). The Lite Brief is its own plan and
  there is no breakdown to amend; a later revision of the brief is noticed
  through the status's Brief read line, and a change to the goal, the
  acceptance or a decision goes back to tt-lite-brief. It is the only writer of
  the Task Status while it runs (the answer script and status-set.sh --reopen
  write it only while no tt-execute-lite session runs). Never writes
  production code itself and never commits. Use when asked to build, continue,
  resume or report on a Lite Brief. For a Task Breakdown or Task Status from
  the full pipeline, use tt-execute.
argument-hint: "[status] <lite brief> [touched <unit>,<unit>]"
metadata:
  version: "1.0"
---

# tt-execute-lite

## Usage

```
/tt-execute-lite <lite brief> [touched <unit>,<unit>]          # report, then work the unit
/tt-execute-lite status <lite brief> [touched <unit>,<unit>]   # report only (steps 1–3)
/tt-execute-lite <lite brief> confirmed [touched <unit>,<unit>]  # as the first, but step 3 doesn't ask
```

`confirmed` is for a skill that has just asked the engineer to start the build
(`tt-lite-brief`), so they are not asked twice. It is also started with the brief and `confirmed` by a caller that has just written the brief from a `brief-log.sh` log (`brief-log.sh`, then `tt-lite-brief`, then this skill); nothing else in its flow changes.

`touched` lists the Done units a brief revision may have affected; the caller
(the companion app) works it out and passes it in. When it is absent, nothing
below changes.

If the argument is missing, or isn't a Lite Brief (its title doesn't end
"Lite Brief", or `lite-check.sh` can't read it), ask and stop. A Tech Plan
means `/tt-task-breakdown`; a Task Breakdown or Task Status means
`/tt-execute`. Do not guess from the working tree.

## How to run this skill

The Lite Brief is the plan, the breakdown and the source of every card; the
Task Status beside it (`<doc folder>/<Prefix> - Task Status.md`) is the resume
point. Assume the session starting now knows nothing else. `<skill>` is this
skill's folder (`${CLAUDE_SKILL_DIR}`), `<common>` is `~/.claude/tt-plugins/core/skills/tt-common` (or `<skill>/../tt-common` when the skills are linked into one folder),
`<scripts>` is `<common>/scripts`, and `<run>` is
`<doc folder>/.tt/<Prefix> - Task Status/` (snapshots, result files and
validation logs).

1. Read `<common>/orchestration.md`: the output budget, stall recovery,
   subagents and scripts.
2. Read `<common>/breakdown-rules-compact.md`. Consult only the matching
   sections of `<common>/breakdown-rules.md` when a definition or example is
   needed.
3. Then follow the steps below. The handoff template is
   `<skill>/../tt-execute/templates/handoff.md` (`handoff.sh` fills it).

You are the orchestrator and the **only writer of the Task Status** while a
session runs. The one exception is the answer script
(`status-record.sh <status> answer`) and `status-set.sh --reopen`: they write
the document only while no `tt-execute-lite` session runs, which the companion
app guarantees by refusing the click while a session of the section runs. Keep
your context small: never load cards you aren't about to hand over, never implement
a task yourself, never read whole documents when a section will do, and
**never type into a document or a prompt what a script can write**. In every
script call below the Lite Brief is the `<brief>`; it plays the breakdown and
the plan. Routine updates:

| Update | Script |
|---|---|
| A task's or unit's status (the unit and header follow) | `status-set.sh <status> <ID> "<Status>" [--note <text>]` |
| A task's Step Log entry, risks and improvements, from its result file | `status-log.sh <status> <run>/results/<ID>.md` |
| A decision, change, risk, improvement, validation attempt or one check's result | `status-record.sh <status> <kind> …` |

Each prints one line per change, never the document. Run any with `-h`. If one
exits `2` (it can't parse the document), make that update by hand under
`tt-task-status`'s rules and tell the engineer which script failed.

## 1. Load

- Check the brief: `bash "<scripts>/lite-check.sh" "<brief>"`. Findings mean the
  brief isn't ready: show them and send the engineer to
  `/tt-lite-brief revise "<brief>"`; stop.
- No Task Status beside it yet (with `status`: say so and stop, creating nothing): `bash "<scripts>/status-init.sh" --label "Lite Brief" "<brief>" "<status>"`.
  There is only ever one.
- `bash "<scripts>/execute-load.sh" "<status>" "<brief>"` prints the status
  header, Resume Here and boards, the brief's header and Work Units, and the
  current unit's block. Read the rest of the brief only when a step needs it.
- `git fetch` once and pin `BASE_SHA`.

## 2. Pre-flight

```
bash "<scripts>/continue-preflight.sh" "<status>" "<brief>" --plan "<brief>"
```

When `touched` was given, add `--touched <unit>,<unit>` to the command. The
output then may carry `plan-hold: <unit> has no answer for revision <N>` lines
after the `plan:` line.

It checks, without a model: the boards against the brief, the branch, files on
disk for Implemented, Done and Todo tasks, git changes to In Progress tasks'
files, validation evidence made stale by later commits, the header's derived
fields, and the brief's revision against `Brief read:`. Its `plan:` line says:

- `plan: brief revision A -> B (drift)`: the brief was revised after the status
  last read it (`Brief read:` is A, the brief's `Revision:` is B);
- `plan: brief revision A (unchanged)`: nothing to do;
- `plan: not checked (the document is its own plan)`: an older status with no
  `Brief read:` line, so there is nothing to compare.

- `derived` rows: fix with `status-set.sh <status> --refresh`, no confirmation.
- `fact` rows: present each with its proposed correction and ask
  (`<common>/orchestration.md` §8): **Apply it** · **Leave it**. Apply it only
  after **Apply it** (through the scripts), and log it with
  `status-record.sh <status> change …`.
- `judge` rows (an In Progress task): read `git diff` on that task's card files
  against its Steps and say how far it got.
- `plan: … (drift)`: tell the engineer the brief changed from revision A to B.
  There is no plan-drift subagent and no breakdown to amend (the brief holds
  the cards, and `execute-load.sh` reads them from it), so a card or board row
  that no longer agrees with the brief already shows as a `fact` row above:
  settle those first.
- `plan-hold: …` lines (only when `touched` was given): name the units that
  wait for an answer, leave `Brief read:` where it is and carry on with the
  current unit.
- moving the line: once the `fact` rows are settled and no `plan-hold` line is
  shown, run `bash "<scripts>/plan-read.sh" set "<status>" <B>` (the number
  after `->` in the `plan:` line). It moves `Brief read:` in the Task Status,
  not in the brief. Never run it while a `plan-hold` line is present.
- `needs_model: no` and no rows: say so in one line.

If the script exits `2`, reconcile by hand with `tt-task-status` and tell the
engineer. There are no reconcile or plan-drift subagents here.

## 3. Report and confirm

Give the `tt-task-status summary` (from what `execute-load.sh` printed): the
goal in a line, the unit's outcome and who validates it, the tasks with their
executors, and what is done. For a unit that is `Ready to Validate`, go
straight to step 5. With `status`, stop here: it never creates anything, so if no Task Status exists
yet (step 1), say so, give the `lite-check.sh` result and the task list from the
brief, and stop.

Otherwise ask **once** (`AskUserQuestion`, `<common>/orchestration.md` §8),
naming the unit: **Start <WU>** (recommended) · **Continue in a new session**
(`<common>/session-handoff.md`; leave it out when this session began with this
command) · **Not now**. On **Not now**, say where it stands and give
`/tt-execute-lite <brief>` once, then stop. With `confirmed`, don't ask: the
engineer has just chosen to start. After **Start**,
work the tasks in ID order as their dependencies allow, back to back, without
per-task confirmation. Stop at every Critical Decision and every Engineer task that goes to the engineer (task step 3 says which are tried with an agent first).
Tasks run one at a time.

**Coder mode.** Once, run `bash "<scripts>/coder-mode.sh" verify` and
`bash "<scripts>/coder-mode.sh" critics` (no script or no setting: `per-unit` and
`none`, and everything below is as written). `verify` changes step 5.4;
`critics` adds task step 7.

## 4. Each task

1. **Pre-flight.** `md-section.sh get "<brief>" "### T01 —" | verify-refs.sh --worktree --only-problems -`.
   If something moved, correct the card, log it, and escalate if it changed
   materially.
2. **Start.** `task-files.sh snapshot "<brief>" "<run>" T01`, then
   `status-set.sh "<status>" T01 "In Progress"`. Both **before** the subagent.
3. **Execute.**
   - **Agent task:** `handoff.sh "<brief>" "<status>" T01 --run "<run>" --base-sha "<BASE_SHA>" --plan "<brief>"`
     prints the whole prompt. Spawn one coder subagent (model and effort from `model-config.sh get coder`)
     (general-purpose, foreground) with that output, unchanged. It reads the
     card from the brief and writes `<run>/results/T01.md`. If the script
     fails, fill in `<skill>/../tt-execute/templates/handoff.md` by hand.
   - **Engineer task:**
     1. *Try it with an agent first when the engineer isn't verifying* (`verify`
        is `off`, or `agent` and nothing about the task needs a person): treat
        it as an Agent task (the Agent bullet above), whatever the card says.
        Only a step that truly needs a person (a device, an account or
        credential, a visual or feel judgement, a decision) goes to the
        engineer, and then only that step: the coder says which in its result
        file, and the task is recorded as Blocked until the engineer answers.
     2. *Otherwise the engineer does it.* Run `bash "<scripts>/decide.sh" mode`.
        In `chat` mode show the card's Steps as a checklist and wait (not an
        `AskUserQuestion`: §8). In `elsewhere` mode
        the engineer is not watching this terminal, so **never print the
        checklist and wait**: write it as the question list
        `<feature folder>/.tt/<Prefix> - Questions/task-T01.md`
        (`<common>/question-lists.md`; one question, its `ref` the task ID, its
        context the Steps and what to report back, options **done**
        (recommended), **blocked** (`note`: what stopped them) and **skip**
        (`note`: why)), set the task `Blocked --note "waiting for the engineer"`,
        say it waits and end your turn. On return, carry on from the answer.
     Then
     `result-scaffold.sh "<brief>" T01 --run "<run>" > "<run>/results/T01.md"`,
     fill in its markers with what the engineer reports.
4. **Scope check.** `task-files.sh diff "<brief>" "<run>" T01`. Exit `1` means a
   file changed that isn't on the card: name it and ask (§8): **Keep it** (log
   a card correction) · **Revert it**. A card file left `untouched` with the
   task `implemented` is worth one question the same way: **It's fine** (log
   why) · **Send it back to the coder**.
5. **Record.** `status-log.sh "<status>" "<run>/results/T01.md"`. Don't read the
   result file back unless the script reports a critical decision or fails.
6. **Escalation.** If it reports `critical decision: yes`: read only that
   section, check its evidence, present it with
   `<common>/templates/critical-decision.md`, record the choice with
   `status-record.sh … decision …`, name it on the task
   (`status-set.sh … T01 Blocked --note "<D-ID>: <line>"`, then
   `"In Progress" --note ""` once decided). Continue the same subagent with
   SendMessage, giving the decision; if it can't be continued, spawn a new one
   with the handoff, the decision and "inspect `git diff` on the card's Files to
   see the work so far". If the decision changes the goal, the acceptance or an
   earlier decision, stop and ask (§8): **Revise the brief now** (invoke
   `tt-lite-brief` with `revise "<brief>"`) · **Stop here** (give
   `/tt-lite-brief revise "<brief>"` once).
7. **Critics** (only when `critics` is not `none`). Spawn read-only critics in the
   background (model and effort from `model-config.sh get critic`), given the card,
   `task-files.sh diff` and the repo: `<skill>/../tt-execute/briefs/critic-correctness.md`
   and `critic-conventions.md`. Each writes `<run>/critics/T01-<name>.md`
   (findings or "no findings") and never edits. Collect them before step 5.
   `auto`: send each real finding to the task's coder (SendMessage), then repeat
   the scope check. `choose`: write one question list
   `<feature folder>/.tt/<Prefix> - Questions/critics-T01.md` (one question per
   finding; options **apply**, **skip**, **apply with a note**), say how many wait
   and end your turn; send the applied ones to the coder on return. `end`: leave the
   files, and present them once after validation (before step 6): **Apply them**
   (a fix task each) · **Leave them**.
8. **Next.** The unit's next task, or step 5 if this was the last.

## 5. Validate the unit

A brief usually has one unit (`WU1`); if it has two, finish and validate the first
before starting the second (Load shows the current one). `<WU>` below is the
current unit. When every task in it is `Implemented`:

1. `status-set.sh "<status>" <WU> "Ready to Validate"`.
2. **Agent checks:**
   ```
   bash "<scripts>/run-checks.sh" "<brief>" <WU> "<run>/validation/<WU>-attempt<n>" --why "<first run | after fix T03 | evidence stale>"
   ```
   It runs the unit's `checks` block, saves each output, prints one row per
   check, and writes `attempt.md`. Check by hand any it reports `blocked`. If it
   exits `2` (no `checks` block), run the Agent checks by hand and write the
   attempt file in the same format.
3. **Record and report.** `status-record.sh "<status>" validation <WU> --file "<run>/validation/<WU>-attempt<n>/attempt.md"`;
   report each agent check inline: what was run, passed or failed, the evidence.
4. **Verification setting.** If `verify` is `off`: don't ask the engineer; record
   each pending engineer check as waived (`status-record.sh "<status>" check <WU> <n> waived --evidence "waived by the coder setting (verification off)"`)
   and treat the unit as validated if the agent checks passed. If `agent`: run
   `bash "<scripts>/coder-mode.sh" unit-pause --engineer-pending <n> --agent-failed <n> --files <n> --scope-flag <0|1>`;
   on `go`, as `off`; on `pause: <reason>`, say it in one line and carry on below.
   A failed agent check is handled by the fix steps whatever the setting.
   If the unit needs the engineer, run `bash "<scripts>/decide.sh" mode` first,
   then `validation-checklist.sh "<brief>" "<status>" <WU>`, which
   gathers the open Engineer checks, the unit's engineer steps and the tasks'
   To validate notes. **In `elsewhere` mode, never print the checklist in the
   chat**: write it as the question list below (the person is given a page for
   it). In `chat` mode turn it into the checklist **in chat**: numbered, one
   check per item; for each, exactly what to open and do, what they should see
   and what to report back; concrete file paths, menu items, field names and
   values (look the target up with a quick `git grep` if the draft is vague);
   edge cases as their own items; end with "Ask me about any step if you need
   more detail." This is not an `AskUserQuestion` (`<common>/orchestration.md`
   §8): end the turn with the checklist and take the results as they come. An
   **Agent + Engineer** check passes only when both parts pass.
   When `decide.sh mode` says **`elsewhere`**, write it instead as the question
   list `<feature folder>/.tt/<Prefix> - Questions/validation-<WU>.md`
   (`<common>/question-lists.md`): one question per check (`ref`
   `<WU> check <n>`; context: the steps, what they should see, what to report;
   options **passed** (recommended), **failed** (`note`: what they saw),
   **waived** (`note`: why)), say how many wait, and end your turn. When they
   come back, record each answered one as below (the note is the evidence) and
   mark it applied.
5. Wait for the answers; a question isn't a result. Record each as it arrives:
   `status-record.sh "<status>" check <WU> <n> passed|failed|waived --evidence "<what they reported>"`.
6. **All pass:** `status-set.sh "<status>" <WU> Done`.
7. **Any check fails:** `status-set.sh "<status>" <WU> Failed --note "check <n>"`.
   Trace it to the task that caused it and propose a fix task:
   `fix-card.sh "<brief>" <WU> --after <cause> --check <n>` prints its ID, the
   rows for the tables and boards, and the card with the known fields filled.
   Fill in the rest (card rules in `tt-task-breakdown/templates/task-card.md`),
   dropping the **Plan step** and **Traces to** rows and the plan lines under
   **Read first**, which a Lite Brief doesn't have. Show it and ask (§8): **Add
   the fix task** · **I'll change it first**. On the first, add the card to the
   brief, run `lite-index.sh "<brief>"`, add the board rows, and log it with
   `status-record.sh … change …`. When it is implemented, re-run the **whole**
   unit's validation as a new attempt.

## 6. Done

**Started for one section.** Run `bash "<common>/scripts/section.sh" stops`. If it exits 0, run `bash "<common>/scripts/section.sh" done "<feature folder>" "tt-execute-lite"`, say in one line what you finished and where it is written, and stop. Ask no what-next question, offer no other skill, and do not invoke one. If it exits 1, carry on as below.

Report as this step says, but leave out step 3's question for a later unit; when `status-set.sh` reported `header State: Complete`, run the celebration and the closing lines of this step first, then record `done`.

If the brief has a later unit whose dependencies are now `Done`, report it as the
next one and finish with step 3's question for it (**Start <WU>** · **Continue
in a new session** · **Not now**); on **Start**, go back to step 4 for it. Otherwise
say what was built, what the checks showed, and anything left (risks and
improvements recorded in the Step Log). Do not offer to commit: the engineer
decides what to commit and when.

If that was the last unit and `status-set.sh` reported `header State: Complete`,
the change is finished: run `bash "<scripts>/tatty.sh" celebrate`, show its
output in a code block, and congratulate the engineer in a sentence or two
before the summary. Say plainly that the change is finished and that
committing is theirs.

## Amending the brief

A path, a line reference or a card step the code has outgrown may be corrected
on the card and logged with `status-record.sh … change …`; fixing a reference
needs no approval, but is still logged. Anything that changes the goal, an
acceptance item, a decision or a unit's checks stops the run: the engineer
amends it with `/tt-lite-brief revise "<brief>"`, then resumes here. IDs are
stable; a removed task is marked `Dropped`, never deleted.

## Guardrails

The shared guardrails in `<common>/breakdown-rules-compact.md` apply. In
addition:

- One unit at a time, one task at a time. Never mark a unit `Done` while a
  check still needs the engineer.
- Never write production code, even for a one-line fix: that is a task for a
  coder subagent, or a fix task.
- Never stage, commit, push or create branches, and never offer to.
