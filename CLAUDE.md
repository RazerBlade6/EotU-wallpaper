# Eye of the Universe — project rules

## Step references

Steps are referred to as numbered in `docs/ROADMAP.md`. A reference like `M2.3.1` means M2, Step 3,
Substep 1; `M5.2` means M5, Step 2.

## Starting a step

When the user asks to start a step:

1. Reason out the design yourself, then present it to the user for approval. Nothing is implemented
   before they approve.
2. Once approved, hand the work off:
   - implementation work goes to an Opus subagent;
   - documentation work (updating or syncing docs) goes to a Sonnet subagent.
3. Subagents are not allowed to change test tolerances, or to make changes outside the bounds of
   the work handed to them. State this in every brief.
4. After a subagent has finished, review its work and make sure these rules were followed.

This rule is enforced unless a change is very small or trivial, where the cost of briefing a
subagent would exceed just doing the work yourself.

## Git

- Work on the `dev` branch, not on `main`. `main` is a release branch and is only ever
  fast-forwarded from `dev`.
- Local commits may be made automatically. Pushes to the remote require the user's word.
- If the user says "push to prod", "ship it", or an equivalent phrase: commit and push `dev`, then
  fast-forward `main` from it and push `main` too.
- Commit messages are kept short: one sentence at most.

## Milestones

After every milestone, stop for a review session with the user.
