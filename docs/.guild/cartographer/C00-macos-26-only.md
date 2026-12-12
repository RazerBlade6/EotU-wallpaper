# macOS 26 only for now; macOS 27 deferred

While approving the roadmap on 2026-12-12, the user confirmed that the friend's Mac is on macOS 26.7.3, the same version as the development Mac, and decided that building and verifying happens on that version only. The user's reason: both machines run 26.7.3, and the user will update their own Mac to macOS 27 once the wallpaper is done, so "if anything breaks then we can address it then on my laptop".

This resolves the open item in I03 (the friend's macOS version) and supersedes the planner's requirement that the app must also run on macOS 27.

## Consequences

- `docs/PLAN.md` was updated in three places to match: the fact table, the platform target (section 1.3) and the risk table (row 13 reworded, row 14 added for the deferred macOS 27 check).
- The macOS 27 follow-up is not a roadmap step, since it happens after the project is finished.
- The design still uses only APIs present in both the 26 and 27 SDKs, which costs nothing and should make the later update easier.
