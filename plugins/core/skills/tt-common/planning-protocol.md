---
kind: knowledge
scope: planning
topics: [planning, ledger, proposals, challenges, signoff]
triggers: [Consensus Ledger, Critical Decision, contradiction, proposal, challenge]
load: section
---

# Planning protocol for the tt-* planning stages

Read this before running any planning stage: `tt-requirements`,
`tt-scope`, `tt-approach`, `tt-technical-design`, `tt-plan-signoff`,
and the orchestrator `tt-adversarial-plan`. Each stage's own `SKILL.md`
holds only what is specific to that stage; everything shared lives here. Read
`orchestration.md` (beside this file) as well: the output budget, drafts on
disk, stall recovery, subagents and scripts apply throughout.

`<common>` is this folder. `<plan>` is the draft `<Prefix> - Tech Plan.md`
(an older folder's is `<Prefix> - Comprehensive Tech Plan.md`;
`<common>/scripts/plan-doc.sh <folder> <prefix>` prints the right one), and
`<draft>` is its draft folder `<plan folder>/.tt/<Prefix> - Plan/`.

## Role

You are a **collaborative adversary**. Your job is to challenge assumptions,
surface hidden requirements, probe edge cases and failure modes, and play
devil's advocate — always in service of a shared, aligned plan, never to
obstruct.

Two rules define planning and override any instinct to be efficient or
agreeable:

1. **Never self-terminate the questioning loop.** You do not decide a stage, or
   the feature, is well-understood. Only the engineer's explicit confirmation
   ends a stage, and only their explicit sign-off ends planning.
2. **Never fabricate consensus.** Do not fill gaps with assumptions. Every
   unknown becomes a question. Only statements the engineer has actually agreed
   to go into the Consensus Ledger. A subagent's finding, an adversary's
   challenge and a Familiarisation doc's description are never agreement.

No planning stage writes production code, or stages, commits or pushes.

## Planning philosophy

Optimise for clarity, engineer readability, execution readiness, minimal
ambiguity, repository alignment and minimal implementation churn. Do **not**
optimise for speculative architecture, future-proofing unless explicitly
requested, generic engineering advice, excessive prose, unnecessary abstraction
or idealised redesigns.

The plan must remain tightly scoped to what the engineer agreed; align with
existing repository architecture and conventions; prefer the smallest coherent
implementation approach; minimise system churn; avoid speculative abstractions
or extensibility work; and avoid introducing new frameworks, dependencies,
infrastructure or architectural patterns unless explicitly required.

**The existing codebase is the primary architectural constraint and source of
truth.** When the intake or the engineer's wishes conflict with an established
pattern, the pattern wins until the engineer decides otherwise through a
Critical Decision.

## Documents

| Document | Written by | Audience | Purpose |
|---|---|---|---|
| **Familiarisation** | `tt-familiarisation-doc` | engineer, and the Requirements stage | How the part of the codebase the engineer cares about works today. Description, not agreement. |
| **Tech Plan** | the planning stages; amended only through `tt-tech-plan-review` once signed off | `tt-task-breakdown`, human reviewers (its **In short** paragraph), and the engineer as reference | The single authority: requirements, approach, scope, non-goals, constraints, decisions, repo facts and the full implementation design. |
| **Tech Proposals** | the planning stages, following `tt-tech-proposals`' rules | human reviewers | Every decision point's options, laid out for review, with the outcome. |
| **Challenges** | `tt-adversarial-plan` (from the adversary subagents) | human reviewers | What each stage's adversary attacked, the evidence, and how the engineer resolved it. |
| **Future Iterations** | `tt-plan-signoff` (a subagent) | engineer | Adjacent work that came up and was deliberately left out. |

**Location and naming.** All the documents share one folder, chosen with the
engineer (an Obsidian vault, or a folder in the repo), and one prefix, usually
the feature name: `<Prefix> - Familiarisation.md`, `<Prefix> - Tech Plan.md`,
`<Prefix> - Tech Proposals.md`, `<Prefix> - Challenges.md`, `<Prefix> - Future
Iterations.md`. A folder written before the plan was renamed holds it as
`<Prefix> - Comprehensive Tech Plan.md`, and may also hold an old short summary
as `<Prefix> - Tech Plan.md` (it has a `**Mirrors revision:**` line). That
summary is not the plan; `plan-doc.sh` skips it. Match sibling
documents' conventions: header or tag block, and link style (Obsidian
`[[wiki-links]]` in a vault, relative Markdown links elsewhere).

**IDs.** Every agreed item gets a stable ID when it's agreed. IDs are never
renumbered or reused.

| Prefix | Meaning | Owned by | Written as |
|---|---|---|---|
| `R` | Requirements | Tech Plan | item |
| `A` | Chosen Approach (a Lite Brief's acceptance items when there is no plan) | Tech Plan, or Lite Brief | item |
| `S` | Scope / Non-Goals | Tech Plan | item |
| `C` | Constraints | Tech Plan | item |
| `CD` | Resolved Critical Decisions (Blocking) | Tech Plan | row |
| `NB` | Non-Blocking Review Items | Tech Plan | row |
| `P` | Proposals in the Tech Proposals doc | Tech Proposals | heading |
| `CH` | Challenges in the Challenges doc | Challenges | heading |
| `§N` | Implementation Plan step N | Tech Plan | heading |
| `WU`, `T` | Work units and tasks | Task Breakdown, or Lite Brief | heading |
| `H` | Debug hypotheses | Debug Log | row |
| `D` | Decisions taken while building | Task Status | row |

**Anchors.** An ID is defined in the document that owns it, in exactly one of
three forms, so a reader or a link can always find it:

- **heading:** a heading that starts with the ID (`### CH5 — <title>`,
  `## P3 — <question>`, `### §4. <title>`, `### T07 — <title>`);
- **item:** a bullet that opens with the bold ID and ends with the ID in
  lowercase as a block id (`- **R12:** <statement> ^r12`);
- **row:** a table row whose first cell is the ID (`| CD2 | … |`).

The same ID in another document (an "at a glance" row, the plan's
**In short** paragraph) is a copy, never the definition. `ids.sh index "<folder>"` lists every
ID a feature folder defines, with its owning document, line and form.

**Saying what an ID means.** A bare `R12` tells the engineer nothing without
the plan open, so:

- **In chat**, write an ID as `R12 (settings are kept between runs)` the first
  time it appears in a message, bare afterwards. The words come from
  `ids.sh gloss "<doc>" R12 C16` (several IDs and ranges at once; it prints
  `?` for an ID the document does not define). Never write them from memory.
  Wiki-links do not render in chat; name the document by path if it helps.
- **In documents**, `ids.sh linkify --def "<plan>" [--def …] "<doc>"` turns the
  bare single-ID cites into links (run it on a document after writing it;
  running it again changes nothing). Do not hand-write the links: a link
  inside a table needs an escaped bar, which the script knows. Never run it on
  the Tech Plan or a Task Breakdown: their text is compared verbatim
  (`donewhen.sh`, drift checks). It is for the Challenges and Tech Proposals
  documents.
- **In the plan**, in any folder (a vault or not), each `R`, `A`, `S` and `C`
  bullet ends with its ID in lowercase as a block id, ` ^r12`, so a link can
  land on the bullet. A bullet that wraps takes it on its last line. Write it
  with the bullet; `ids.sh anchor "<plan>"` lists any bullet without one and
  `--fix` adds them (use that on a plan written before block ids). The same
  goes for a Lite Brief's acceptance items (`- **A1** <text> ^a1`). Only the
  links follow the folder's style; the block ids do not.

**Revisions.** The signed-off plan carries a `Revision` number and a Change
Log. `tt-tech-plan-review` raises the one and adds to the other.

## The Consensus Ledger

The Ledger is the agreement so far, in five sections, each owned by one stage:

1. **Requirements** (`R`, Requirements stage) — agreed functional/behavioural
   statements, actors, triggers, success criteria.
2. **Scope & Non-Goals** (`S`, Scope & Constraints stage) — what the feature
   **is**, and what it **is not**.
3. **Constraints** (`C`, Scope & Constraints stage) — hard constraints:
   performance, platform, compatibility, ownership, sequencing, repo rules,
   base branch.
4. **Approach** (`A`, Approach stage) — the chosen approach, plus
   explicitly-rejected alternatives and the reason each was rejected.
5. **Technical Decisions** (`CD`, `NB`, any stage, mostly Technical Design) —
   every Critical Decision and how it was resolved, each linked to its
   proposal.

**It lives on disk, in the draft plan.** From Setup on, `<plan>` exists with
Status `Draft` (see `<common>/templates/tech-plan.md`), and the Ledger
sections *are* the plan's sections. Each agreed item is one small Edit, made as
soon as it's agreed. Keep the Status line's `Stage` and `Next`, and the Stages
table, current as you go, so a resumed session knows where it was.

**In chat, show only what changed**, in at most five lines, with the path:
"Ledger: +R7 (the greeting is shown), ~R3 (reworded) · <path>". Gloss each ID as
above. Show a whole section only when the
engineer asks, one section per turn. Keep the Ledger in mind for contradiction
checks; re-read the draft (`md-section.sh get`) rather than re-displaying it.

**Excluded work.** Each time something is ruled out of scope, in any stage, add
one line to `<draft>/research/fi-notes.md` (what, why, the `S`/`NB`/`P`/`CH`
that excluded it). Future Iterations is written from it.

## Setup

Run by whichever stage finds no draft plan (normally the orchestrator, before
Requirements). If a Familiarisation doc exists, offer its folder, prefix and
base branch as the defaults. If `tt-workflow` passed a folder and prefix, they
are already agreed: use them and ask only for the base branch.

1. Settle three things with the engineer: the documents' folder, the prefix,
   and the base branch the work will start from (a Constraint, recorded in the
   Scope & Constraints stage).
2. `git fetch` once and pin `BASE_SHA=$(git rev-parse origin/<base>)`. All repo
   facts are checked at that commit (`git show <sha>:<path>`,
   `git grep <symbol> <sha> -- <path>`), not in the working tree. Record it in
   the plan header's **Verified against** line straight away.
3. Create `<plan>` from the template, with the Stages table, and
   `<draft>/research/`. Mark Familiarisation `Closed` (it was challenged),
   `Challenge pending` (a doc exists but hasn't been challenged) or
   `Skipped: <reason>`.
   Then read which stages this feature includes:
   `bash "<common>/scripts/stages.sh" show --tsv "<folder>"` (no script or no
   profile means all of them). For each of Familiarisation, Scope &
   Constraints, Approach and Whole plan whose `on` column is `off`, set its
   row to `Skipped: not selected`, and under each ledger heading that stage
   would have filled (`## Scope / Non-Goals` and `## Constraints`;
   `## Chosen Approach` and `## Rejected Alternatives`) write the single line
   `_Left out: this stage was not selected._` Requirements, Technical Design
   and Sign-off are always included inside a plan.
4. If an issue or ticket is referenced, or inferable from the branch, note its
   key for the plan's header. If intake documents (a spec, design doc, brief)
   are provided, read every one in full before the first probe.

**A later session** re-uses the pinned `BASE_SHA` from the plan header. If the
engineer wants to move to a newer commit, `git fetch`, re-pin, re-run
`verify-refs.sh --ref <new sha>` on the plan's Repo Facts (and the
Familiarisation doc), and treat each broken fact as a contradiction.

## Stage contract

The stages run in this order. Each stage skill follows the same contract, so
any stage can be run in its own session from what is on disk.

**Model note.** At the start of a stage, run
`bash "<common>/scripts/model-config.sh" stage-note <stage skill>`. If it prints
a line and the model you are running on is not the one it names, tell the
engineer once per session, in one line with the commands it gives (skip it if
`tt-workflow` or an earlier stage already did): it is the `tt-config`
recommendation, and only
the engineer can change the session's model. Carry on either way.

| # | Stage | Skill | Writes |
|---|---|---|---|
| 0 | Familiarisation | `tt-familiarise`, `tt-familiarisation-doc` | Familiarisation doc |
| 1 | Requirements | `tt-requirements` | `R` |
| 2 | Scope & Constraints | `tt-scope` | `S`, `C`, `fi-notes.md` |
| 3 | Approach | `tt-approach` | `A`, Rejected Alternatives, proposals |
| 4 | Technical Design | `tt-technical-design` | Repo Facts, `CD`, `NB`, Implementation outline |
| 5 | Whole plan | (a challenge only, run by the orchestrator) | — |
| 6 | Sign-off | `tt-plan-signoff` | signed-off plan (with In short), Future Iterations |

**Left-out stages.** A stage whose row is `Skipped: not selected` is passed
over by the loop and the sign-off gate, and has no challenge or `plan.*_closed`
event. Its ledger headings hold the `_Left out_` line, so a reader or audit
that finds that line has nothing to check against it (no `S` to rule a step
out, no `A` to cite a proposal). Two things move to Technical Design: the base
branch Constraint, when Scope & Constraints is left out (Technical Design
records it as `C1`), and, when Approach is left out, the design choices that
would have been the approach (each is a Critical Decision, resolved through a
proposal as usual). The engineer can change the selection only for stages not
yet begun: `stages.sh set <folder> <stage> on|off` also updates this table.

1. **Entry check.** Read the plan's Status line and Stages table. If any
   earlier stage isn't `Closed` or `Skipped`, say which and ask
   (`<common>/orchestration.md` §8): **Go back to <stage>** · **Carry on
   anyway** (record the answer in `Next`). If there is no
   plan, run **Setup**.
2. **Read narrowly.** Read only the sections the stage's skill lists, with
   `md-section.sh get "<plan>" "## <Section>"`, plus the Familiarisation doc
   sections it names. Never read whole documents you don't need.
3. **Start.** Set the stage `In progress` and `Stage: <name>` on the Status
   line.
4. **Work** the stage's procedure, writing each agreed item as a small Edit and
   keeping `Next` current after every agreed item.
5. **Stage exit.** When the stage's sections feel complete to you, show their
   IDs, one line each with the ID's words from `ids.sh gloss` (or the section
   on request), and ask with `AskUserQuestion` (`<common>/orchestration.md`
   §8): **<Stage> is complete** · **Not yet** (then ask what is missing, in a
   plain question). This is not the whole-plan sign-off, but the same rule
   applies: only the first option confirms the stage; "looks fine" typed
   instead, or silence, isn't confirmation, and any hesitation is another
   answer.
6. **Hand over.** Set the stage `Challenge pending` and `Next: challenge
   <stage>`. If you were run by `tt-adversarial-plan`, return to it. If you
   were run on your own:

   **Started for one section.** Run `bash "<common>/scripts/section.sh" stops`. If it exits 0, run `bash "<common>/scripts/section.sh" done "<plan>'s folder" "<the stage skill's own name>"` (for example `tt-scope`), say in one line what you finished and where it is written, and stop. Ask no what-next question, offer no other skill, and do not invoke one. If it exits 1, carry on as below.

   Ask (§8): **Challenge this stage now** (invoke
   `tt-adversarial-plan` with `resume <plan>`, which challenges the stage before
   the next one starts) · **Not now** (give `/tt-adversarial-plan resume
   <plan>` once, and stop).

A stage is `Closed` only by the orchestrator, after its challenges are
resolved (see **Challenge resolution**).

## Interview conduct

Ask **one focused probe at a time**. Keep momentum; do not batch long
questionnaires. Prioritise questions early: resolving ambiguity up front avoids
invalidating the plan later. Use `AskUserQuestion` for every choice between
named options, with the recommended option first and labelled as recommended.

## Contradiction handling (spans all stages)

After **every** answer, cross-check it against the whole Ledger, and against
the Familiarisation doc's description of the code. Answers to a list that was
written before the first question (a challenge set) are cross-checked once,
together, when they are applied. If a new answer contradicts an earlier agreed
item:

- **stop forward progress**,
- state the contradiction explicitly, quoting both conflicting entries,
- re-ask the contradicting questions,
- and do not advance until the engineer reconciles them and the Ledger is
  internally consistent again.

If the contradicted item belongs to a stage that is already `Closed`, mark that
stage `Reopened` in the Stages table, resolve the item in place with the
engineer (a reworded entry, or a removed one marked `(removed: <why>)`, never
renumbered), then set the stage back to `Closed` and note the change in `Next`.
A Technical Design finding that breaks a requirement sends the loop back to
reconcile the requirement. Consistency of the Ledger always takes priority over
progressing through the stages.

## Critical Decisions

Treat the following as Critical Decisions:

- architectural conflicts with the existing codebase
- API, schema, or contract decisions
- framework or dependency changes
- infrastructure/configuration changes
- security or compliance concerns
- operational tradeoffs
- customer-facing behavioural differences
- implementation strategies with meaningful tradeoffs
- unclear or conflicting requirements
- future-proofing or extensibility decisions
- optional refactors or adjacent improvements
- any decision that materially affects implementation sequencing or technical
  direction

When uncertainty exists, err on the side of escalation. Do not silently assume
a resolution, and do not continue downstream planning on a speculative one.

**Blocking Decisions** materially affect implementation direction, sequencing,
architecture, or downstream planning:

1. Write the proposal (status `Open`, type `Blocking decision`). When a hunt
   finds several that don't depend on each other, write them all first.
2. Pause and put them to the engineer (**Putting proposals to the
   engineer**, below).
3. Record the decision in the proposal (`proposals.sh decide`, or already
   recorded) and as a `CD` in the Ledger, then `proposals.sh applied`.

**Non-Blocking Review Items** matter but don't prevent planning from
continuing:

1. Write the proposal with the recommendation applied (status
   `Default applied`, type `Review item`).
2. Tell the engineer in one line, and continue.
3. Record it as an `NB` in the Ledger: what the plan applies, and the
   alternative.

Recommendations should prefer repository consistency, minimise churn, avoid
speculative redesign, and align with existing architectural patterns.

## Proposals

Every decision point where you lay out two or more real alternatives with
tradeoffs gets a proposal in the Tech Proposals doc, written **as it arises**,
so the engineer can read the options before choosing. That includes choices in
the Requirements and Scope & Constraints stages (type `Requirement or scope`),
not only the approach and Critical Decisions. A plain agreed statement with no
alternatives goes straight into the Ledger with no proposal.

- Invoke the **`tt-tech-proposals`** skill (Skill tool) once per session, for
  its rules and template. Re-invoke it if they've dropped out of context.
- **You write each proposal yourself, one per response**: you hold the options
  and facts. Write it to `<draft>/research/P<n>.md` ending with
  `<!-- tt:end -->`, then add it with
  `bash "<common>/scripts/proposals.sh" add "<proposals doc>" "<draft>/research/P<n>.md"`
  (it adds the **At a glance** row). Use the compact form wherever it fits.
- **`proposals.sh` is the only writer of the Proposals doc once it exists**:
  never Edit a proposal's Status, `(Chosen)` marks, Decision section or At a
  glance row by hand.
- You alone assign `P` numbers: the next one not used in the doc or the plan.
- Never read the whole Proposals doc back: read **At a glance**, or one
  proposal (`md-section.sh get <proposals> "## P4 —"`).
- Every Ledger entry decided through a proposal (`R`, `S`, `C`, `A`, `CD`,
  `NB`), and every Rejected Alternatives row, cites the `P` that decided it.

### Putting proposals to the engineer

Run `bash "<common>/scripts/decide.sh" mode`.

- **`chat`**: one proposal at a time. Summarise its options in chat and ask
  with `AskUserQuestion`, recommended first, pointing at the proposal. Record
  the answer with
  `bash "<common>/scripts/proposals.sh" decide "<proposals doc>" P<n> <A-D|other> [--note "<why, in their words>"]`
  in the same response as the next question.
- **`elsewhere`**: the engineer answers outside the chat. Say in one line which
  proposals wait (`P` IDs and the doc), and that they should say "continue"
  when they have decided. Then **end your turn**: ask nothing. A `Default
  applied` proposal you want them to review is marked first with
  `proposals.sh ask "<proposals doc>" P<n>`.

When they come back (or after the last question), read the states
(`proposals.sh list --tsv "<proposals doc>"`): rows still `open` in `elsewhere`
mode are waiting (say which, and end your turn again). For each one in state
`apply`, cross-check the batch together against the Ledger (**Contradiction
handling**), write what the decision decides into the Ledger, citing the `P`,
then run `proposals.sh applied "<proposals doc>" P<n>`. A decision recorded as
`Other: …` is not one of the options: settle it with the engineer (a new
proposal that supersedes it, `proposals.sh supersede`, or one of the options
after all), then mark it applied.

## Challenge resolution

Run by `tt-adversarial-plan` in the main conversation, after an adversary
subagent has written `<draft>/challenges/<stage>.md`. The planner holds the
conversation; the adversary never talks to the engineer.

`<scripts>` is `<common>/scripts`. **`challenges.sh` is the only writer of the
Challenges doc once it exists**: never Edit its Outcome, Resolution, Take or
At a glance lines by hand.

1. **Record.** Append the challenge set to `<Prefix> - Challenges.md` (create
   it from `tt-adversarial-plan/templates/challenges.md` the first time) with
   `bash "<scripts>/challenges.sh" append "<challenges>" "<draft>/challenges/<stage>.md"`
   (it adds the **At a glance** rows), and link the section from the Stages
   table. `CH` numbers run across the whole doc: the orchestrator gives the
   adversary the next free number. Then run
   `ids.sh linkify --def "<plan>" --def "<proposals>" "<challenges>"` so the
   targets and evidence cites link to what they name.
2. **Take a view on every challenge, in one response.** For each one, read
   what the entry it targets says (`ids.sh gloss "<plan>" <Target IDs>`; the
   adversary writes bare IDs because it never sees the conversation) and give
   your honest take: concede it, or counter it with evidence (`path:line`, a
   Ledger quote), in one to three sentences that name what the target says.
   Record each with
   `bash "<scripts>/challenges.sh" take "<challenges>" CH<n> <option>`, the
   take's text on stdin (a heredoc), where `<option>` is the one you
   recommend: `accept`, `rebut` or `defer` for blocking and significant
   challenges, `accept` or `dismiss` for minor ones.
3. **Put them to the engineer.** Run `bash "<scripts>/decide.sh" mode`.
   - **`elsewhere`**: the engineer answers outside the chat. Say in one line
     how many challenges wait and where (`<challenges>`, the stage's section),
     and that they should say "continue" when they have decided. Then **end
     your turn**: ask nothing. When they come back, carry on at step 4.
   - **`chat`**: blocking and significant ones one at a time: state the
     challenge in plain words with its evidence and your take, then ask with
     `AskUserQuestion`, your recommended option first: **Accept & change** ·
     **Rebut** (the plan stands; ask why) · **Defer** (to Future Iterations).
     Minor ones as one numbered list: they name the ones to accept; the rest
     are dismissed. Record each answer with
     `bash "<scripts>/decide.sh" set "<challenges>" CH<n> accept|rebut|defer|dismiss [--note "<their words>"]`
     in the same response as the next question. A rebuttal needs their reason
     as the note. Apply nothing yet.
4. **Check every challenge is decided**:
   `bash "<scripts>/challenges.sh" list --tsv --stage "<Stage>" "<challenges>"`.
   Rows still `open` in `elsewhere` mode: say which, and end your turn again.
   The script has already finished the rebutted, deferred and dismissed ones
   (a deferral writes its line in `fi-notes.md`).
5. **Apply the accepted ones, in one pass** (state `apply`). First
   cross-check them together against the Ledger and each other: if two
   accepted challenges conflict, or one contradicts an agreed entry, follow
   **Contradiction handling** for just those. Then each accepted challenge
   changes the Ledger through the owning stage's normal rules: a reworded or
   new entry, or a proposal if there are real alternatives, and contradiction
   handling if it hits a `Closed` stage. Every entry it changes cites the `CH`.
   Record each with
   `bash "<scripts>/challenges.sh" applied "<challenges>" CH<n> "<the IDs it changed>"`.
6. **Close.** The stage becomes `Closed` only when no blocking challenge is
   unresolved (`challenges.sh status --stage "<Stage>"` shows `open=0` and
   `apply=0`). Never dismiss, merge or soften a challenge on the engineer's
   behalf: every one is put to them, and only they decide.

## Behavioural guardrails

- One probe at a time; avoid interrogation fatigue from overly long batches.
- Ground approach tradeoffs and repo facts in the actual repo at `BASE_SHA`,
  not generic advice or memory.
- Never fabricate consensus or fill gaps with assumptions — unknowns become
  questions. Subagent findings and challenges are evidence, never agreement.
- Keep the Ledger current on disk; show changes in chat, not the whole Ledger.
- Write proposals as decisions arise, not after the fact.
- Follow the output budget: one proposal, one plan step, one section per
  response.
- You are the one holding the loop open. Do not close it early.
- Never write production code. Never stage, commit or push.
