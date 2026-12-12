# Issue tracker: Local Markdown

Issues and specs for this repo live as markdown files in `docs/issues/`. If this directory does not exist, create it on demand.

## Conventions

- One feature per directory: `issues/<feature-slug>/`
- The spec is `issues/<feature-slug>/spec.md`
- Implementation issues are one file per ticket at `issues/<feature-slug>/<NN>-<slug>.md`, numbered from `00`, never a single combined tickets file.
- Triage state is recorded as a `State: (ready | blocked | needs-review | rejected | resolved)`.
- Comments and conversation history append to the bottom of the file under a `## Comments` heading

## When a skill says "publish to the issue tracker"

Create a new file under `issues/<feature-slug>/` (creating the directory if needed).

## When a skill says "fetch the relevant ticket"

Read the file at the referenced path. The user will normally pass the path or the issue number directly.

## Scout Operations

**PLACEHOLDER UNTIL SCOUT IS FINISHED**. Ignore until then.

Used by `scout`. The **map** is a file with one **child** file per ticket.

- **Map**: `docs/.guild/scout/map.md` (the Notes / Decisions-so-far / Fog body).
- **Claim**: set `Location: claimed` and save before any work.
- **Child ticket**: `.guild/scout/issues/NN-<slug>.md`, numbered from `00`, with the question in the body. A `Type:` line records the ticket type (`research`/`physician`/`critic`/`scout`); a `Status:` line records `claimed`/`resolved`.
- **Blocking**: a `Blocked by: NN, NN` line near the top. A ticket is unblocked when every file it lists is `resolved`.
- **Frontier**: scan `.guild/*/issues/spec.md` for files that are open, unblocked, and unclaimed; first by number wins.
- **Resolve**: append the answer under an `## Answer` heading, set `Location: scouted`, then append a context pointer (gist + link) as a summary to the map's Decisions-so-far in `map.md`.
