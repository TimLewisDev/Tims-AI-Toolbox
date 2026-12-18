---
name: tt-execute
description: >
  Work through a Task Breakdown (from tt-task-breakdown) one work unit at a
  time, from its Task Status document: reconcile the status with the repo,
  report progress, run each Agent task in its own tt-coder subagent and each
  Engineer task as a checklist, then validate the unit (the agent checks by
  script, the engineer's inline in chat). It is the only writer of the Task
  Status while it runs (the answer script and status-set.sh --reopen write it
  only while no tt-execute session runs), and amends the breakdown only through
  logged amendments. Never writes production code itself and never commits.
  Use when asked to continue, resume, execute or report progress on an existing
  breakdown.
metadata:
  version: "1.0"
---

# tt-execute

## Usage

```
/tt-execute <task status doc> [touched <unit>,<unit>]          # report, then work the current unit
/tt-execute status <task status doc> [touched <unit>,<unit>]   # report only (steps 1–3)
/tt-execute <task status doc> confirmed [touched <unit>,<unit>]  # as the first, but step 4 doesn't ask
```

`confirmed` is for a skill that has just asked the engineer to start this unit
(`tt-task-breakdown`), so they are not asked twice.

`touched` lists the Done units a plan revision may have affected; the caller
(the companion app) works it out and passes it in. When it is absent, nothing
below changes.

If the argument is missing, or isn't a Task Status document, ask and stop. Do
not guess from the working tree. If you're handed a Tech Plan, that's
`/tt-task-breakdown`.

## How to run this skill

The Task Status document is the resume point. Assume the session starting now
knows nothing else. `<skill>` is this skill's folder (`${CLAUDE_SKILL_DIR}`),
`<common>` is `~/.claude/tt-plugins/core/skills/tt-common` (or `<skill>/../tt-common` when the skills are linked into one folder), `<scripts>` is `<common>/scripts`, and
`<run>` is `<doc folder>/.tt/<Prefix> - Task Status/` (snapshots, result files
and validation logs).

1. Read `<common>/orchestration.md`: the output budget, stall recovery,
   subagents and scripts.
2. Read `<common>/breakdown-rules-compact.md`. Consult only the matching
   sections of `<common>/breakdown-rules.md` when a definition or example is
   needed. Read the task/work-unit and plain-English sections only when
   writing a fix task.
3. Then follow the steps below. Briefs are in `<skill>/briefs/` and templates
   in `<skill>/templates/` and `<common>/templates/`.

You are the orchestrator and the **only writer of the Task Status** while a
session runs. The one exception is the answer script
(`status-record.sh <status> answer`) and `status-set.sh --reopen`: they write
the document only while no `tt-execute` session runs, which the companion app
guarantees by refusing the click while a session of the section runs. Keep your
context small: never load cards you aren't about to hand over, never implement
a task yourself, never read whole documents when a section will do, and
**never type into a document or a prompt what a script can write**. Every
routine update is one script call:

| Update | Script |
|---|---|
| A task's or unit's status (with the unit and header following) | `status-set.sh <status> <ID> "<Status>" [--note <text>]` |
| A task's Step Log entry, risks and improvements, from its result file | `status-log.sh <status> <run>/results/<ID>.md` |
| A decision, breakdown change, risk, improvement, validation attempt or one check's result | `status-record.sh <status> <kind> …` |

Each prints one line per change, never the document. Run any of them with `-h`
for its options. If one exits `2` (it can't parse the document), make that
update by hand under `tt-task-status`'s rules and tell the engineer which
script failed.

## 1. Load

- `bash "<scripts>/execute-load.sh" "<status>" "<breakdown>"`. It prints the
  status header, Resume Here and both boards, the breakdown's header and Work
  Units table, and the current unit's block up to its first card. Read the plan
  sections the cards cite only when a step needs them.
- `git fetch` once and pin `BASE_SHA`.
- Invoke `tt-task-status` only when you need an operation no script covers
  (a reconcile correction that needs judgement, a hand-made update after a
  script failed).

## 2. Pre-flight: reconcile and plan drift

```
bash "<scripts>/continue-preflight.sh" "<status>" "<breakdown>"
```

When `touched` was given, add `--touched <unit>,<unit>` to the command. The
output then may carry `plan-hold: <unit> has no answer for revision <N>` lines
after the `plan:` line.

It checks, without a model: the boards against the breakdown, the branch,
files on disk for Implemented, Done and Todo tasks, git changes to In Progress
tasks' files, validation evidence made stale by later commits, the header's
derived fields, and the plan's revision against "Plan read". Read its TSV and
its two summary lines.

- `derived` rows: fix with `status-set.sh <status> --refresh`, no confirmation
  needed.
- `fact` rows: present each with its proposed correction and ask
  (`<common>/orchestration.md` §8): **Apply it** · **Leave it**. Apply it only
  after **Apply it** (through the scripts, and log it with
  `status-record.sh <status> change …`).
- `judge` rows (an In Progress task): read `git diff` on that task's card files
  against its Steps and say how far it got.
- `plan: … (drift)`: only now spawn the plan-drift subagent (`model-config.sh get plan-drift`,
  `<skill>/briefs/plan-drift.md`), given the plan, the "Plan read" revision,
  the current unit and the later units' IDs. A plan change that affects a card
  or a unit's checks goes through the amendment rules. While the "Plan read"
  line is held, drift for cards already amended is reported again on the next
  run; the drift brief's "already Implemented or Done?" column is how to tell
  those cards from new ones.
- `plan-hold: …` lines: name the units that wait for an answer, leave "Plan
  read" where it is, and carry on with the current unit.
- moving the line: once the engineer has approved the drift amendments and
  each is logged with `status-record.sh <status> change …`, and the pre-flight
  shows no `plan-hold` line, run
  `bash "<scripts>/plan-read.sh" set "<breakdown>" <the plan revision>` (the
  number after `->` in the `plan:` line). Never run it while a `plan-hold`
  line is present.
- `needs_model: no` and no rows: nothing to reconcile; say so in one line.

If the script exits `2`, fall back to the reconcile subagent (`model-config.sh get status-reconcile`,
`<skill>/../tt-task-status/briefs/reconcile.md`) and, if the plan's revision
can't be read, the plan-drift one.

## 3. Report

Give the engineer the `tt-task-status summary` (from what `execute-load.sh`
printed), plus:

- for a unit that is `Ready to Validate`: go straight to step 6 and give the
  inline validation checklist;
- the next action: the next task in the current unit, or the next unit (ID,
  outcome, plain-English summary, who validates it).

Wherever you name a plan ID (a unit's or task's `Traces to`, a requirement a
check proves), write it with its words the first time, from
`ids.sh gloss "<plan>" R12 C16` in `<common>/scripts` (the plan path is in the
breakdown's header). The engineer has not got the plan open.

With `status`, stop here.

## 4. Choose the next work

**Coder mode.** Once, at the start, run `bash "<scripts>/coder-mode.sh" verify` and
`bash "<scripts>/coder-mode.sh" critics` (a toolbox without the script, or no
setting, gives `per-unit` and `none`: everything below behaves as written).
`verify` says how a validated unit is handled (step 6.8); `critics` says whether
critic agents read each task's diff (step 5.5) and what happens with what they find.

- Finish the current unit (all its tasks, then its validation) before starting
  another.
- Otherwise take the first `Todo` unit whose dependencies are all `Done`.
  Ask **once, before starting the unit**, with `AskUserQuestion`
  (`<common>/orchestration.md` §8), naming the unit (ID and outcome): **Start
  WU2** (recommended) · **Continue in a new session**
  (`<common>/session-handoff.md`; the status is already written, so the
  session is named `<Prefix> : Build` and resumes from it) · **Not now**. On
  **Start WU2**, begin; don't ask again. On **Not now**, say where it stands and
  give `/tt-execute <status doc>` once, then stop. Leave out **Continue in a new
  session** when this session began with this command. With `confirmed`, don't
  ask: the engineer has just chosen to start this unit.
- Within the unit, work its tasks in ID order as their dependencies allow,
  back to back, without per-task confirmation. Stop at every Critical Decision
  and every Engineer task that goes to the engineer (step 5.3 says which are
  tried with an agent first). Pause between tasks only if the engineer asks.

## 5. Each task

1. **Pre-flight.** Check the card's references against the working tree:
   `md-section.sh get <breakdown> "### T07 —" | verify-refs.sh --worktree --only-problems -`.
   If something moved, correct the card and log it. If it changed materially,
   escalate.
2. **Start.** `task-files.sh snapshot <breakdown> <run> T07`, then
   `status-set.sh <status> T07 "In Progress"` (the unit follows). Both happen
   **before** the subagent starts.
3. **Execute.**
   - **Agent task:** `handoff.sh <breakdown> <status> T07 --run <run> --base-sha <BASE_SHA>`
     prints the whole prompt. Spawn one coder subagent (model and effort from `model-config.sh get coder`)
     (general-purpose, foreground) with that output, unchanged. It reads the
     card from the breakdown and writes its result to `<run>/results/T07.md`.
     If the script fails, fill in `<skill>/templates/handoff.md` by hand.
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
        `AskUserQuestion`: `<common>/orchestration.md` §8). In `elsewhere` mode
        the engineer is not watching this terminal, so **never print the
        checklist and wait**: write it as the question list
        `<feature folder>/.tt/<Prefix> - Questions/task-T07.md`
        (`<common>/question-lists.md`; one question, its `ref` the task ID, its
        context the Steps and what to report back, options **done**
        (recommended), **blocked** (`note`: what stopped them) and **skip**
        (`note`: why)), set the task `Blocked --note "waiting for the engineer"`,
        say it waits and end your turn. On return, carry on from the answer.
     Then
     `result-scaffold.sh <breakdown> T07 --run <run> > <run>/results/T07.md`,
     fill in its markers with what the engineer reports, and record it as in
     step 4.
4. **Scope check.** `task-files.sh diff <breakdown> <run> T07`. Exit `1` means
   the task changed a file that isn't on its card: name it to the engineer and
   ask (`<common>/orchestration.md` §8): **Keep it** (log a card correction) ·
   **Revert it**. A card file left `untouched` with the task `implemented` is
   worth one question the same way: **It's fine** (log why) · **Send it back
   to the coder**.
5. **Record.** `status-log.sh <status> <run>/results/T07.md`. It writes the
   Step Log entry, adds each risk and improvement, and sets the task
   `Implemented` (`Blocked` or `In Progress` if it stopped early). Don't read
   the result file back unless the script reports a critical decision or
   fails.
6. **Escalation.** If `status-log.sh` reports `critical decision: yes`: read
   only that section of the result file, check its evidence, and present it
   with `<common>/templates/critical-decision.md`. Record the choice with
   `status-record.sh <status> decision …` (it prints the decision's ID), and
   name it on the task: `status-set.sh <status> T07 Blocked --note "<D-ID>: <one line>"`
   while waiting, then `"In Progress" --note ""` once decided. Continue the
   same subagent with SendMessage, giving the decision; it rewrites its result
   file when it finishes. If it can't be continued, spawn a new one with the
   handoff, the decision, and "inspect `git diff` on the card's Files to see
   the work so far".
5. **Critics** (only when `critics` is not `none`). After the task is recorded,
   spawn the critics in the background, each read-only (model and effort from
   `model-config.sh get critic`), given the task card, `task-files.sh diff` and the
   repo: `<skill>/briefs/critic-correctness.md` and `<skill>/briefs/critic-conventions.md`.
   Each writes `<run>/critics/T07-<correctness|conventions>.md` (findings only, or
   "no findings"); they never edit. Don't wait for them before starting the next
   task, but collect them before the unit is validated. What happens to findings:
   - `auto`: send each real finding back to the task's coder (SendMessage, as in
     step 6 of this procedure; a new coder with the handoff if it can't be
     continued), then run the scope check again. Say in a line what was applied.
   - `choose`: write the findings as the question list
     `<feature folder>/.tt/<Prefix> - Questions/critics-T07.md`
     (`<common>/question-lists.md`; one question per finding, options **apply**
     (recommended when the finding is clear), **skip**, **apply with a note**
     (`note`)), say how many wait and end your turn, as validation does in
     `elsewhere` mode. On return, send the applied ones to the coder.
   - `end`: leave the files in `<run>/critics/`. After the last unit is
     validated (before step 9), present them once, grouped by task, and ask
     (`<common>/orchestration.md` §8): **Apply them** (a fix task for each, through
     the amendment rules) · **Leave them**.
6. **Next.** Continue with the unit's next task, or go to step 6 of this
   procedure ("Validate the work unit") if this was the last.

**Two at once (optional).** Two Agent tasks may run side by side only when all
of these hold: they're in the same unit, the breakdown marks them as parallel,
their Files lists don't overlap, and neither depends on the other. Never more
than two. Snapshot and set both `In Progress` first; apply each result file as
it returns. Their scope checks can't tell the two apart, so check each against
the union of both cards. If either escalates, start nothing new until it's
resolved. Otherwise, one at a time.

## 6. Validate the work unit

When every task in the unit is `Implemented`:

1. `status-set.sh <status> WU3 "Ready to Validate"`.
2. **Agent checks:**
   ```
   bash "<scripts>/run-checks.sh" "<breakdown>" WU3 "<run>/validation/WU3-attempt<n>" --why "<first run | after fix T09 | evidence stale>"
   ```
   It runs the commands in the unit's `checks` block, saves each output to
   `check-<n>.log`, prints one row per check, and writes `attempt.md`: agent
   checks passed or failed, engineer checks pending. Check by hand any it
   reports `blocked` (an Agent check with no command), and record the result
   as in step 5. If it exits `2` (the unit has no `checks` block, as in
   breakdowns written before it existed), use a subagent (`model-config.sh get agent-checks`,
   `<skill>/briefs/run-agent-checks.md`) instead, given the breakdown path and
   unit ID, the Build check, the same log folder and the repo, and write its
   results as an attempt file in the same format. Agent results from an
   earlier session count only if the pre-flight reported nothing stale for the
   unit; otherwise run them again as a new attempt.
3. **Record and report.** `status-record.sh <status> validation WU3 --file <run>/validation/WU3-attempt<n>/attempt.md`.
   Report the agent results inline: the check, what was run, passed or failed,
   and the evidence (the rows `run-checks.sh` printed).
4. **Verification setting.** If `verify` is `per-unit` (or the script is
   missing), go on to the engineer's checks below. If it is `off`: don't ask the
   engineer. Record each pending engineer check as waived
   (`status-record.sh <status> check WU3 <n> waived --evidence "waived by the coder setting (verification off)"`)
   and treat the unit as validated if the agent checks all passed. If it is
   `agent`: run `bash "<scripts>/coder-mode.sh" unit-pause --engineer-pending <n> --agent-failed <n> --files <changed files in the unit> --scope-flag <1 if any scope check this unit found something off the card, else 0>`;
   on `go`, treat it as `off`; on `pause: <reason>`, say the reason in one line and
   go on to the engineer's checks below. A failed agent check is handled by
   step 7 whatever the setting.
   If the unit needs the engineer, run `bash "<scripts>/decide.sh" mode` first,
   then draft the checklist with
   `validation-checklist.sh <breakdown> <status> WU3`. It gathers the open
   Engineer checks, the unit's engineer steps and its tasks' To validate notes.
   **In `elsewhere` mode, never print the checklist in the chat**: write it as
   the question list described below (the person is given a page for it). In
   `chat` mode turn it into the inline checklist, **in chat**:
   - a numbered list, one check per item;
   - each item: what to open and do (exact steps), what they should see, and
     what to report back;
   - name everything concretely: file and asset paths, menu items, field
     names, values to set and expect. If the draft is vague, look the concrete
     target up in the repo first (a quick `git grep`);
   - edge cases worth trying, as their own items;
   - end with: "Ask me about any step if you need more detail."

   This is not an `AskUserQuestion` (`<common>/orchestration.md` §8): end the
   turn with the checklist and take the results as they come.

   A check marked **Agent + Engineer** passes only when both parts pass.
   When `decide.sh mode` says **`elsewhere`**, write the checklist instead as
   the question list `<feature folder>/.tt/<Prefix> - Questions/validation-WU3.md`
   (`<common>/question-lists.md`): one question per check, its `ref`
   `WU3 check <n>`, its context the steps, what they should see and what to
   report, its options **passed** (recommended), **failed** (`note`: what they
   saw) and **waived** (`note`: why). Say how many checks wait and end your
   turn. When they come back, record each answered one as in step 5 (the note
   is the evidence) and mark it applied.
5. Wait for the answers, and answer follow-up questions in the same session. A
   question isn't a result: keep the check open until the engineer reports it.
   Record each answer as it arrives:
   `status-record.sh <status> check WU3 <n> passed|failed|waived --evidence "<what they reported>"`.
   It recomputes the attempt's Outcome.
6. **Outcome Done:** `status-set.sh <status> WU3 Done`, which marks each of its
   tasks `Done`.
7. **Any check fails:** `status-set.sh <status> WU3 Failed --note "check <n>"`.
   Trace the failure to the task that caused it, and propose a fix task:
   `fix-card.sh <breakdown> WU3 --after <cause> --check <n>` prints its ID,
   the rows for the Task Map, the Work Units table and both status boards, and
   the card with every known field filled in. Fill in the rest of the card
   (the card-writing rules in `tt-task-breakdown/templates/task-card.md`
   apply), show it and ask (`<common>/orchestration.md` §8): **Add the fix
   task** · **I'll change it first**. On the first, add it through the
   amendment rules.
   Once it's implemented, re-run the **whole** unit's validation as a new
   attempt.
8. Stop and report: the unit's check results, what changed, and the next unit.
   **Started for one section.** Run `bash "<common>/scripts/section.sh" stops`. If it exits 0, run `bash "<common>/scripts/section.sh" done "<feature folder>" "tt-execute"`, say in one line what you finished and where it is written, and stop. Ask no what-next question, offer no other skill, and do not invoke one. If it exits 1, carry on as below.
   Report as this step says, but leave out the next-unit question; when `status-set.sh` reported `header State: Complete`, run step 9 first (the celebration and the closing lines), then record `done`.
   **Unit validated without the engineer** (`verify` `off`, or `agent` on `go`): no
   stop. Say the unit's results in two lines, and take the next unit straight
   away (step 4's question is not asked; this is the engineer's standing choice),
   or run step 9 if it was the last. Stop only on a Critical Decision, a failed
   check, a `choose` critic list or a `pause`. Run `section.sh done` only when the
   build ends or stops.
   If there is a next unit, finish with step 4's question for it (**Start
   WU4** · **Continue in a new session** · **Not now**; the status is already
   written, so a new session is named `<Prefix> : Build` and resumes from it).
   That question is the confirmation for the unit, so step 4 doesn't ask again.
9. **The last unit.** If `status-set.sh` reported `header State: Complete`, the
   feature is finished. Run `bash "<scripts>/tatty.sh" celebrate` and show its
   output in a code block, then congratulate the engineer in a sentence or two:
   what was built, what the checks showed, and the risks still outstanding.
   Say plainly that the feature is finished and that committing and the MR are
   theirs. There is no next unit, so offer no new session.

## Guardrails

The shared guardrails in `<common>/breakdown-rules-compact.md` apply. In
addition:

- One unit at a time. Within it, tasks run one at a time unless the two-at-once
  rules allow two. Never mark a unit `Done` while a check still needs the
  engineer.
- Never write production code, even for a one-line fix: that's a task for a
  coder subagent, or a fix task.
- Never offer to commit. When a unit is `Done`, say so; the engineer decides
  what to commit and when.
