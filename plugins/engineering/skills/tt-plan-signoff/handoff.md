# Hand-off: from signed-off Ledger to finished plan set

Run this after the engineer's explicit sign-off. `<skill>`, `<common>` and
`<draft>` are as in `SKILL.md`. Every step follows the output budget: the plan
is completed one part per response, never written whole.

## 1. Implementation steps (main, one step per response)

For each step in the draft's outline, in order, write the full step to
`<draft>/parts/§<N>.md`, ending with `<!-- tt:end -->`, using the step
layout in `<common>/templates/tech-plan.md`. Then replace the outline
entry with it: delete the step's outline lines from the draft (a small Edit),
and when every part is complete,

```
bash "<common>/scripts/assemble.sh" insert "<plan>" "## Affected Files" "<draft>/parts/§1.md" "<draft>/parts/§2.md" …
```

If drafting a step surfaces a decision that isn't settled, stop: it goes
through a proposal and the engineer before the step is written. Never resolve
it silently, and get the engineer's sign-off on the change.

### Plan content rules

The Implementation Plan should:

- be concise and skimmable;
- contain coherent, engineer-executable steps (call them **steps**, never "work
  units", which belong to `tt-task-breakdown`);
- avoid excessive micro-steps, and avoid vague high-level statements;
- clearly identify affected systems/components, and impacted contracts,
  schemas, services or infrastructure where relevant;
- preserve sequencing where sequencing matters, and say which steps can run in
  parallel (in the Implementation Plan's opening lines);
- put every detail the implementer needs in the step: signatures, constants,
  exact strings, snippets, gotchas, precedent `path:line`;
- keep planning IDs out of snippets' code comments (no `// R14`, `(CD1)`, `L0`):
  snippets are copied into cards and then into committed code. Cite the IDs in
  the prose around the snippet instead;
- give every step a **Done when** list of observable checks, each citing the
  IDs it proves.

Do **not** include the following unless the engineer explicitly asked for them:
test plans, QA procedures, rollout plans, monitoring plans, generic
documentation tasks, project-management process, speculative future work,
unrelated refactors, architectural redesign proposals.

## 2. Closing sections (main, one response)

Write **Affected Files**, **Architectural Pressure Points** (if not already
filled) and **Open Items** into the draft with targeted Edits.

## 3. Audits (subagents, in parallel, read-only)

- `<skill>/briefs/plan-audit.md` (`model-config.sh get plan-audit`): the plan, the Challenges
  doc, `<common>`, repo and `BASE_SHA`.
- `<skill>/briefs/proposals-audit.md` (`model-config.sh get plan-audit`): the plan, the
  proposals doc and `<common>`.

Fix each defect with a targeted Edit. A defect that needs a decision goes back
to the loop: a proposal, the engineer's choice, and their sign-off on the
change.

## 4. Sign off the plan (main)

Edit the header: Status `Signed off <YYYY-MM-DD> · Revision: 1`, the
`Verified against` commit and date, the links lines (Tech Proposals, Future
Iterations, Familiarisation, Challenges), and the Change Log row
(`| 1 | <date> | Signed off | — | tt-adversarial-plan |`). Delete the draft-only
**Stages** table. Then record the sign-off (silent, best-effort;
`<common>/events.md`):
`bash "<common>/scripts/tt-event.sh" emit plan.signed_off --prefix "<Prefix>" --folder "<folder>" --skill tt-plan-signoff`.

## 5. In short and Future Iterations

- **Future Iterations** (subagent): only if `<draft>/research/fi-notes.md` has
  entries. A subagent (`model-config.sh get doc-writer`) following
  `<skill>/briefs/write-future-iterations.md`, with the notes, the plan path and
  the template `<skill>/templates/future-iterations.md`. Don't blend it into the
  plan. Spawn it first, then write the In short while it runs.
- **In short** (main): replace `_(written at sign-off)_` under the plan's
  `## In short` heading with one paragraph, in a small Edit. (A plan started
  before the section existed has no heading: add it after the **Context.**
  paragraph, before the first `---`.) The paragraph is for a reader with five
  minutes: 3–5 sentences in plain words saying what is being built, for whom,
  what it lets them do, and the overall approach. It summarises the plan and
  adds, infers and reinterprets nothing; something you'd need that the plan
  doesn't say is a gap to report, not to fill in. End it with the IDs it
  covers, once, in parentheses (`(R1–R6, S1–S3, A1)`). Check each with
  `bash "<common>/scripts/ids.sh" gloss "<plan>" <IDs>`: a `?` is an ID the
  plan doesn't define; fix the citation.

Report anything the subagent escalated, and any gap the In short found.

## 6. Hand off

First check the In short is written: `grep -nF '_(written at sign-off)_'
"<plan>"` must print nothing, and `grep -n '^## In short' "<plan>"` must print
the heading. If either fails, go back to step 5; sign-off isn't finished.

Delete `<draft>` and, if there is one, the Familiarisation draft folder
(`.tt/<Prefix> - Familiarisation/`, holding the Focus Log), and say so. Never
delete the Familiarisation or Challenges docs. Give the engineer the paths of
every document in the set (the Tech Plan, Tech Proposals, Future Iterations if
written, Familiarisation if any, Challenges).

**Started for one section.** Run `bash "<common>/scripts/section.sh" stops`. If it exits 0, run `bash "<common>/scripts/section.sh" done "<folder>" "tt-plan-signoff"`, say in one line what you finished and where it is written, and stop. Ask no what-next question, offer no other skill, and do not invoke one. If it exits 1, carry on as below.

Then ask what next
(`AskUserQuestion`, `<common>/orchestration.md` §8):

- **Break it into tasks now**: invoke `tt-task-breakdown` with the Tech Plan;
- **Review the plan first**: invoke `tt-tech-plan-review` with the Tech Plan
  (the engineer reads its In short and the Tech Proposals, and amends anything
  there);
- **Continue in a new session** (`<common>/session-handoff.md`; recommended,
  and listed first, because planning has made this conversation long);
- **Not now**: give the two commands once, `/tt-tech-plan-review <tech plan>`
  and `/tt-task-breakdown <tech plan>`, and stop.

## Resume

If a session stops during hand-off:

- the plan still says `Draft` and `<draft>/parts/` has step files: run
  `assemble.sh status` on them (or check each ends with `<!-- tt:end -->`),
  write the missing ones, and carry on from step 1;
- the plan says `Signed off`: check whether its In short still holds
  `_(written at sign-off)_` and whether Future Iterations exists (when
  `fi-notes.md` has entries), and carry on from step 5.
