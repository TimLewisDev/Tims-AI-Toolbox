---
name: tt-lite-brief
description: >
  Write the Lite Brief for a small change: one short document that is both the
  plan and the task breakdown, ready for tt-execute-lite. Works from a lite
  Focus Log (a feature explored with tt-familiarise in lite mode) or from a
  Debug Log whose root cause the engineer has confirmed (a bug fix). Puts every
  design choice to the engineer, outlines the tasks for their approval, writes
  the brief (goal, acceptance, how the code works today, the decisions taken,
  one work unit with its checks, and the task cards), checks it mechanically,
  has one independent subagent test it against the code, and hands over the
  tt-execute-lite command. Never writes production code and never commits.
  In quick mode (run by tt-workflow-quick, after the engineer's go-ahead) it
  asks nothing about the shape: the recommended answer is taken for small
  design choices and recorded; a Critical Decision is still put to the engineer.
  Use when a small feature or a bug fix needs a plan before it is built, and a
  full tt-adversarial-plan would be too heavy.
argument-hint: "<focus log | brief log | debug log> [quick] | revise <lite brief>"
metadata:
  version: "1.0"
---

# tt-lite-brief

## Usage

```
/tt-lite-brief <focus log or debug log>   # write the brief
/tt-lite-brief <focus log> quick          # as above, with no questions about its shape (see Quick mode)
/tt-lite-brief revise <lite brief>        # change an existing brief (bumps the revision)
```

If the argument is missing, ask for it and stop. A Focus Log from a normal (not
lite) exploration is fine too, but then ask the engineer for the wanted change
and acceptance in step 1. A change that needs more than about six tasks is not
lite: say so and suggest `/tt-workflow`.

The log may also have been written by `brief-log.sh` from a plan or a ticket (its header says `Pace: quick` and `Focus confirmed`, and its Base is `working tree`): it is read as in Quick mode below. A `Background:` line in its header names a document to read first, as background only; it is not the source of the change.

## How to run this skill

`<skill>` is this skill's folder (`${CLAUDE_SKILL_DIR}`), `<common>` is
`~/.claude/tt-plugins/core/skills/tt-common` (or `<skill>/../tt-common` when the skills are linked into one folder), `<scripts>` is `<common>/scripts`. The brief is
`<doc folder>/<Prefix> - Lite Brief.md`, and the draft folder is
`<doc folder>/.tt/<Prefix> - Lite Brief/` (`parts/`, `manifest.txt`, `verify/`).
The doc folder and prefix come from the log's header. `BASE_SHA` is the full sha
in a Focus Log's **Base** line, or "working tree" when the log says so; a Debug
Log always reads the working tree (its **Repo** line is the repo), as does a
log written by `brief-log.sh`.

- Read `<common>/orchestration.md` first: output budget, drafts on disk, stall
  recovery, subagents.
- The template is `<skill>/templates/lite-brief.md`, with the writing rules.
  The independent check is `<skill>/briefs/brief-check.md`. Read each only when
  you reach it.
- **You hold the conversation and the pen.** The engineer decides; you slice
  their decisions into tasks and record them. Only the subagent in step 6 reads
  code for you, and it never talks to the engineer.

## Role

You are a **planner for small work**. The Goal, the Acceptance and each design
choice are the engineer's; the tasks are your slicing of them.

- **Never fabricate.** Every statement traces to the log, the engineer's words,
  or code you read at the commit, cited `path:line`.
- **Never resolve a Critical Decision yourself.** Anything on `tt-coder`'s
  Critical Decision list, and any choice with more than one reasonable option,
  goes to the engineer with a recommendation.
- **Slice, don't redesign.** If the engineer's wanted change conflicts with the
  code, say so and let them decide; don't reconcile it quietly.
- Never write production code. Never stage, commit or push.

## Quick mode

When the arguments end with `quick` (from `tt-workflow-quick`), or the Focus Log's
header has `**Pace:** quick`. The engineer has already said Go to the report of
what the exploration found, so nobody is asked about the brief's shape. The
template, the checks and every rule above stand, **including the Critical
Decision rule**: it cannot be waived by being quick. The differences from Flow:

- **Step 1.** The log is confirmed by that go-ahead: don't ask to confirm it. Read
  the document a `Background:` line names before the Change facts. Its
  acceptance items marked `(proposed)` were shown at the go-ahead: record them as
  the brief's Acceptance without the prefix. A `Build / check` value marked
  `(proposed)` was shown at the go-ahead the same way: record it, without the
  prefix, as the brief's **Build check**, and add this bullet to **The change**:
  `Default applied (quick): Build check: <value>; proposed from the repo's
  instructions by brief-log.sh, not confirmed by the engineer.` If the wanted
  change, the acceptance or the build method is missing (a `Build / check` of
  `unknown` counts as missing), don't ask: stop and hand back, saying
  which.
- **Step 2.** A choice with more than one reasonable option and a recommended one
  takes the recommended; record it in **The change**, in that section's usual
  bullet (what was chosen, the options considered, who chose), with "chosen by
  default (quick)" as who: `Default applied (quick): <the choice>: <the option
  taken>; considered: <the others>`. A choice on
  `tt-coder`'s Critical Decision list, or with no sound recommendation, is a
  question as normal (the question list; put it to the engineer, carry it out),
  and the brief goes on after it.
- **Step 3.** Skip the outline: the go-ahead stood in for it.
- **Size.** More than about six tasks, or a second work unit that isn't an
  Engineer-in-a-tool step, means it isn't quick: write nothing, and hand back
  saying so (the caller offers the lite route).
- **Step 6.** Skip the independent check, and say so as the last bullet of
  **The change**: `Independent check: skipped (quick).` The mechanical checks of
  step 5 still run.
- **Step 7.** Record the event and delete the draft folder as usual, then report
  the Goal, the Acceptance, the task list and each default applied in a few lines
  of chat. The report names every item that was proposed rather than stated (each
  `(proposed)` acceptance item and a proposed build check), so the engineer sees
  them when the brief is written. Ask no what-next question, recommend no fresh session and offer no
  hand-off, and do not end the turn: `tt-workflow-quick` reads this section and
  runs it as its own step 5 (it does not start this skill), and its step 6, the
  build with `tt-execute-lite`, follows in this same response. When
  `section.sh stops` exits 0 (the skill was started for one section, not by the
  quick shortcut), run the guard of step 7 instead: record `done` and end the
  turn after the brief is written.

## Flow

### 1. Read and check (one response)

Read the log's header and the sections that matter: for a Focus Log, the focus
statement, the **Change facts** (wanted change, acceptance, seams, precedents,
tool-managed files, build or check method, constraints) and the research files
of the Focus and Context topics; for a Debug Log, the root cause, the
observations and the fix direction. Check:

- the log is confirmed (its Status line starts `Focus confirmed …`, or contains
  `Root cause confirmed …`). If
  not, show what's draft and ask (`<common>/orchestration.md` §8): **Confirm
  it** · **Correct it**;
- no topic is `Unrated`;
- the wanted change and its acceptance are recorded, in the engineer's words.
  If either is missing, ask for it now (one `AskUserQuestion`);
- the build or compile-check method: from the log, else the repo's agent
  instructions, else ask. It becomes the brief's **Build check**.

A Debug Log is a bug fix: the Goal is "fix <symptom>", Acceptance A1 is the
original *Expected* behaviour, and A2 is that the cause no longer holds (a
regression check). Don't invent more.

### 2. Decide (a question list)

List the design choices the change needs. Each one with more than one
reasonable option, or on `tt-coder`'s Critical Decision list, is a question in
the list `<doc folder>/.tt/<Prefix> - Questions/design-choices.md`, written,
put to the engineer and carried out as `<common>/question-lists.md` says: its
context gives the options' benefits and risks and the repo's precedent where
one exists, and the recommended option comes first. A choice that only arises
from an earlier answer goes in a second round. Carrying them out means writing
each choice (what was chosen, the options considered, who chose, and their
note) into `<draft>/context.md`, so the brief's **The change** can be written
from it. Never put the choices to the engineer as one wall of text.

### 3. Outline (one response)

At most 15 lines: the unit's outcome, the tasks (title, executor, files, one
line each), the checks, and what is out of scope. Usually one unit and 1–4
tasks; a second unit only when an Engineer-in-a-tool step must happen midway.
Then ask (§8): **Write the brief** · **Adjust the outline**. This is the last
cheap point to change the shape.

### 4. Write (one part per response)

Write each part into `<draft>/parts/` ending with `<!-- tt:end -->`, list them
in `manifest.txt`, then build:

```
bash "<scripts>/assemble.sh" build "<brief>" "<draft>/manifest.txt"
bash "<scripts>/lite-index.sh" "<brief>"
bash "<scripts>/ids.sh" anchor --fix "<brief>"
```

Parts, in this order: header + Goal + Acceptance; How it works today + The
change + Not in scope + Open items; the unit block; one part per card. Follow
the template's order and rules exactly, including `Revision: 1`. Match sibling
documents' header or tag block and link style. Each Acceptance item ends with
its lowercase ID as a block id (`- **A1** <text> ^a1`), in a vault or not;
`ids.sh anchor --fix` adds any that are missing.

### 5. Verify (one response)

```
bash "<scripts>/lite-check.sh" "<brief>"
bash "<scripts>/verify-refs.sh" --ref "<BASE_SHA>" --only-problems "<brief>"   # --worktree for a Debug Log or a "working tree" log
bash "<scripts>/check-planning-ids.sh" --md "<brief>"
```

Fix every finding with a targeted Edit (re-run `lite-index.sh` after changing
a card heading or its table).

### 6. Independent check (one subagent)

Spawn one subagent (model and effort from `model-config.sh get brief-check`,
general-purpose, foreground) with
`<skill>/briefs/brief-check.md`, the brief, the repo, `BASE_SHA` (or "working
tree") and `<common>`. It never sees the conversation. It writes
`<draft>/verify/brief-check.md`. Turn its findings into the question list
`<doc folder>/.tt/<Prefix> - Questions/brief-check.md` (`<common>/question-lists.md`),
one question per finding: its context is the problem, where, the evidence
(`path:line`) and the severity; its options are **fix** (what the fix would
change; recommended for `blocks` and `should fix`), **leave** (with `note`: the
engineer's reason) and **discuss** (with `note`: what to talk over). Put them
to the engineer and carry them out: apply the fixes with targeted Edits, record
each finding left as it is (with its reason) as a decision in the brief's
**The change**, talk the `discuss` ones through, then bump `Revision` and
re-run step 5. If it finds nothing, say so in one line.

### 7. Hand off

Record that the brief is written (silent, best-effort; `<common>/events.md`):
`bash "<common>/scripts/tt-event.sh" emit lite.brief_written --prefix "<Prefix>" --folder "<feature folder>" --skill tt-lite-brief`.

Delete the draft folder (say so). Give the path and the **Goal**,
**Acceptance** and task list in chat.

**Started for one section.** Run `bash "<common>/scripts/section.sh" stops`. If it exits 0, run `bash "<common>/scripts/section.sh" done "<feature folder>" "tt-lite-brief"`, say in one line what you finished and where it is written, and stop. Ask no what-next question, offer no other skill, and do not invoke one. If it exits 1, carry on as below.

Then ask (`AskUserQuestion`,
`<common>/orchestration.md` §8): **Start building now** · **Continue in a new
session** · **Not now**. Recommend **Continue in a new session** (and list it
first) once the conversation has run two or more skills or is long, which a
brief usually has.

- **Start building now:** invoke `tt-execute-lite` with the brief and
  `confirmed` (`"<brief>" confirmed`), so it doesn't ask again.
- **Continue in a new session:** follow `<common>/session-handoff.md`
  (no `--entry`, `--prefix` for this brief's feature). The brief is written,
  so the session is named `<Prefix> : Build` and starts with the command that
  carries on (`/tt-workflow-lite` if the folder is linked, else
  `/tt-execute-lite "<brief>"`).
- **Not now:** give the command once, `/tt-execute-lite "<brief>"`, and stop.

## Revising

`/tt-lite-brief revise <brief>`: read the brief, ask what changes, apply it with
targeted Edits (a card, a decision, an acceptance item), bump `Revision`, add a
line to **Open items** or **The change** saying what changed and why, then
re-run `lite-index.sh` and step 5. If a Task Status already exists beside the
brief, tell the engineer `/tt-execute-lite` will reconcile it and show any
board differences before it carries on. Never edit a card whose task is `Done`
without the engineer's say-so.

## Resuming

After a stall or "continue": if a question list in
`<doc folder>/.tt/<Prefix> - Questions/` (`design-choices`, `brief-check`) still
has questions open or to carry out (`questions.sh status`), finish that step
first (`<common>/question-lists.md` §3). Otherwise `assemble.sh status
"<draft>/manifest.txt"`, read `<draft>/context.md` for the decisions already
taken, write the next missing part (smaller than the one that failed), and
carry on from step 4.

## Guardrails

- One bounded task per response; parts on disk; never re-emit what is written.
- Every decision is the engineer's; record who chose.
- Keep planning IDs (`T01`, `A1`, `WU1`) out of code snippets on the cards.
- Never write production code. Never stage, commit, push or create branches.
