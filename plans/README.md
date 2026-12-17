# Plans

Working plans for Klar beyond the library itself: the automated build runs, the ten
example applications and the fullstack platform. They were kept outside git until
18 December 2026 and copied here so the plans exist somewhere other than one machine.
They describe intent and decisions, not public contracts; the code, [AGENTS.md](../AGENTS.md)
and [ROADMAP.md](../ROADMAP.md) win where they disagree. `<workspace>` stands for the folder
that holds the `elm-klar` checkout and its worktrees.

| File | What it holds |
| --- | --- |
| [DESIGN-FULLSTACK.md](DESIGN-FULLSTACK.md) | The fullstack design and the owner's decisions: no generator, modular monolith, a database per tenant, admin panels, platform staff, user access |
| [PLAN.md](PLAN.md) | The task list: what remains for the library (track A), the fullstack order F1-F10, the application tasks (track B) |
| [apps/](apps/INDEX.md) | One plan per example application, the shared architecture and the quality bar |
| [DECISIONS.md](DECISIONS.md) | Decisions taken by automated runs without the owner, each with how to undo it; for the owner to review |
| [HANDOFF-B.md](HANDOFF-B.md) | Library requests from the application track |
| [GAPS.md](GAPS.md) | Klar compared with other component libraries, gaps ranked |
| [STATUS.md](STATUS.md), [PAUSE-2026-12-17.md](PAUSE-2026-12-17.md), [REPORT-draft.md](REPORT-draft.md) | Where the work stood when the runs were paused, and the restart checklist |
| [BRIEF.md](BRIEF.md) | The rules for the automated build runs; only needed if they resume |

The automated runs still read their own copies in `.autobuild/` of the build worktree.
Before they resume, either point them here or copy changes back, so there is one source.
