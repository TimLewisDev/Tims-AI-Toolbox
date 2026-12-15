# One Tech Plan: the plan and its summary become one document

- **Date:** 2026-12-15
- **Plugins:** core 0.13.0, engineering 0.10.0

## Why
A feature had two plan documents: the Comprehensive Tech Plan, which was the authority, and the Tech Plan, a short summary for reviewers that mirrored it. Keeping the two in step cost a subagent at sign-off and a re-sync after every review change, and a reader had to know which one to open. Now there is one plan, called the Tech Plan, and its summary is one paragraph at the top of it.

## Added
- `## In short` in the plan, after the **Context.** paragraph: one paragraph of 3–5 sentences in plain words (what is being built, for whom, what it lets them do, and the overall approach), ending with the IDs it covers. A draft holds `_(written at sign-off)_`. `tt-plan-signoff` writes it in hand-off step 5, and won't finish sign-off while the placeholder is there.
- `plan-doc.sh <folder> <prefix>` (or source it for `plan_doc`): prints a feature's plan, `<Prefix> - Tech Plan.md`, or an older folder's `<Prefix> - Comprehensive Tech Plan.md`. It never returns an old short summary (a file with a `**Mirrors revision:**` line). The scripts that read the plan use it.
- `guide.sh update` reports a Copilot CLI or Codex CLI `tt-*` link whose skill has been retired (`STALE`), and `update apply` removes it. Only a link whose target is gone, under a name the toolbox no longer has, is touched.

## Changed
- The plan is `<Prefix> - Tech Plan.md`, titled `# <Feature>: Tech Plan`. Its template is `tt-common/templates/tech-plan.md` (was `comprehensive-plan.md`), and its header no longer links a summary.
- `tt-plan-signoff` writes the In short itself; the `doc-writer` subagent writes only Future Iterations. Sign-off's outputs are the signed-off plan (with In short) and Future Iterations.
- `tt-tech-plan-review` keeps its name and takes one path: `/tt-tech-plan-review [tech plan]`. It amends the plan, the Proposals and Future Iterations, and updates the In short when a change alters what it says. The sync check, the re-sync offer and `Mirrors revision` are gone, and the walkthrough goes through the plan's own sections as short digests.
- `/tt-task-breakdown <tech plan>`. The breakdown's header line is `**Tech plan:** <link> (plan read: …)`, and its `Also:` line no longer lists a summary. The Task Status's Documents line reads `Tech plan <link>`.
- `tt-tech-proposals` no longer asks for a summary update after a backfill.
- The skill texts, the templates, the planning protocol, `tt-guide` and `docs/script-workflow.md` call the plan the Tech Plan.

## Removed
- The `tt-tech-plan` skill, with its brief and its summary template. Its rules for the one-paragraph summary live on in the plan's In short.
- The `Mirrors revision` line, and the planning protocol's Sync paragraph.

## Notes
- Older folders keep working with no migration. The old name, `<Prefix> - Comprehensive Tech Plan.md`, is still read, and an old short summary (a `<Prefix> - Tech Plan.md` with a `**Mirrors revision:**` line) is ignored and stays where it is. A plan signed off before this change has no In short, and nothing adds one to it.
- A companion app that reads plan files by name has to read both names, and pass over a `Tech Plan.md` that has a `**Mirrors revision:**` line.
- Copilot CLI and Codex CLI: run `link-copilot-codex` (or `guide.sh update apply`) once after pulling, to remove the old `tt-tech-plan` link.
