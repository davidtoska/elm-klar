# Roadmap

Klar is ready for its first release (1.0.0), which the owner publishes after the review
on 22 December. Once published, the API is a promise: changes follow semantic versioning.
This file tracks decisions, not a second component catalog.
Development rules live in [AGENTS.md](AGENTS.md); current public contracts live in
the [module reference](ai/modules/README.md); what changed is in [CHANGELOG.md](CHANGELOG.md).

## Before publishing

- Run `npm run check` and `npm run check:compat` (separate; the second needs the network;
  first green on 15 Dec 2026), the browser checks and the AI docs generation.
- Review README, AI.md, public contracts and the changelog.
- Review the independent [kitchen-sink trial](apps/kitchen-sink/FINDINGS.md) and resolve
  confirmed gaps. Keep the [HTTP integration guide](website/HTTP.md) tied to the runnable
  consumer when its application protocol changes.
- Publish only at the owner's request, following [AGENTS.md](AGENTS.md#releasing).

## Open after the first release

The priorities that were open when the API froze. Those that remain are either
additive (they can ship in a minor version) or need a breaking change, which waits for
2.0.0. Investigate existing reports against the current code before fixing them; a
roadmap item is not a confirmed test.

### 1. Input, remote state and API consistency

- Make `Settings` the source of the language too: components with built-in text
  take `settings` instead of their own `locale` attribute.
- Audit growing exposed records/unions (`Select.Option`, `Field.Config`, table
  filters). Finish naming consistency (`onSelect`/`onActivate`,
  tree/picking node vocabulary) before the API is published.
- Finish the form audit of control-specific refusal texts in error summaries,
  including repeating rows and custom controls. Application record/session
  correlation remains separate from the shared submission lifecycle.

### 2. Accessibility and focus

- Try Firefox, Safari, a screen reader, touch/pen, Windows high contrast and a Mac
  keyboard. Chromium checks alone do not establish support for these combinations.
- Extend real browser checks beyond Orders/customer forms: lost-focus guards,
  toast recovery and shell focus after route changes. Run axe on showcase pages
  as part of the normal check.
- Design a persistent page-level announcer. Newly inserted status regions may not
  be read, and several failing dashboard panels can announce over one another.
- Use roving focus where Tab currently visits every item: selectable chart
  categories, `ListItem`, `ToggleGroup`, `MultiSelect` chips and table cells.

### 3. Scale and shared internals

- Large-data checks exist (`npm run perf:large`, 100 000+ rows; prepared Table rows,
  `Table.virtual`, `Table.serverScroll`, virtual Tree, VirtualList and PermissionMatrix).
  Keep them current and extend them to Select when a real list needs it.
- Audit per-file upload failure/retry/cancel presentation in `FileDrop` and its
  composition with `UploadQueue`; keep transport and actual uploading in the app.

### 4. The size of main.js

Measured 24 December 2026 with `node scripts/measure-bundle.mjs apps/ledger/public/main.js`: 6.8 MB with
`--optimize`, of which Klar is 4.5 MB (67 %), and 1.11 MB on the wire with gzip. The other large applications are
6.0 to 7.7 MB, 1.02 to 1.26 MB with gzip. About a third of the bytes are qualified names, which is why
they compress so well.

- **For the owner to decide:** the plans hold an application to a `main.js` of 3.5 MB, unminified. Klar alone is
  more than that in an application that uses most of it, so none of them can meet the bar.
  The alternative is to measure what is transferred, for example at most 1.3 MB with gzip.
- The ten largest modules of Klar in Ledger, the place to cut later (KB, unminified):

  | Module | KB | Module | KB |
  | --- | --- | --- | --- |
  | `Klar.Form.Core` | 96 | `Klar.MultiSelect` | 52 |
  | `Klar.PermissionMatrix` | 86 | `Klar.Markdown.Parse` | 51 |
  | `Klar.Markdown.Inline` | 64 | `Klar.RuleBuilder.Editor` | 49 |
  | `Klar.Internal.Css.Display` | 57 | `Klar.Table.Body` | 47 |
  | `Klar.SavedViews` | 55 | `Klar.Menu.Popup` | 47 |

  No module is above 1.5 % of the file. The whole stylesheet (`Klar.Internal.Css.*`, 485 KB) and the
  `Klar.Table` family (438 KB) are the two large groups.

## On demand (not in 1.0.0)

Cut from the first release after the survey of what the ten applications asked for.
Each can come later without breaking 1.0.0, as a new function or module next to the
current one. Start one when
a real application needs it.

| Item | Workaround today |
| --- | --- |
| `Form` kinds for `Tree`, `DataGrid` and `PermissionMatrix` | Render the component beside the form and hand its problems to `Form.outside`; the application keeps the component's state and checks it before submit |
| `TimeGrid` uneven slots (breaks, such as a lunch gap) and more than 10 resources | Use `workingHours` and `resourceWorkingHours` to shade unavailable time, and `slotMinutes` for one even step; page the resources into groups of up to 10 |
| `Workflow` drawn from a per-node server status | Map the server status into a `WorkflowRun` snapshot in the application, or list the statuses in a `Table` next to the diagram |
| A named-shares control (n shares that add up to 100) | Build it from `NumberInput` rows and check the sum in the application before submit |
| `Tree.prepare` (prepare a big tree once) | Keep the number of open rows in the low thousands with `Tree.virtual`; for very large trees filter on the server and show the result |

## On demand

Start these when a real application needs them. Each is a scope decision, not a
commitment to build the whole list before publication.

| Area | Possible work |
| --- | --- |
| Navigation and overlays | NavigationMenu, Popconfirm, HoverCard, Tour; tab overflow/closing/reordering, breadcrumb collapse, cursor pagination, workspace switching, favourites/recent items, Anchor/Affix and a notification bell |
| Table family | TreeTable and PivotTable; shared typed column concepts where useful, card/table interoperability, conditional formatting and Stat target views (`Klar.DataGrid` and Stat trends exist) |
| Review and rules | Typed query language for FilterBar, mention suggestions in CommentThread, user/role pickers and sharing dialogs |
| Existing interaction components | non-modal Drawer, Kanban pointer dragging/swimlanes, MarkdownEditor typing history beyond the toolbar buttons |
| AI conversation | Grouping, date separators, jump-to-latest, virtualization, composer attachments/slash commands, typed turn parts, tool/reasoning cards, citations, provenance and usage displays |
| AI editing | Natural language to a reviewable Rule, per-hunk proposals, suggested form values, message regeneration/branches/feedback, schema forms, prompt variables, history and recorded redaction reveals |
| Forms | Persistable wizard drafts, ColorPicker, remaining conditional field-group needs, time-zone-aware fields, session timeout; ratings and watermarks only when needed |
| Files and media | Upload previews, CSV import/mapping/validation, media metadata, native audio/video compositions, ICS/vCard export; ZIP/XLSX/PDF generation, file management and lightboxes are separate projects |
| Planning and graphics | An agenda event view, a second time zone in the TimeGrid gutter, chart curves and treemaps (`Klar.TimeGrid` with its month view, chart time axes and heat maps exist); Scheduler, Gantt, Sankey, org charts and barcodes are separate projects |
| Cross-cutting | More locales, right-to-left CSS/keyboard behavior and report printing refinements |

Formulas and merged cells stay outside `Klar.DataGrid`'s scope ([website/GRID.md](website/GRID.md))
until a real application needs them. `Klar.TimeGrid` is described in
[website/TIMEGRID.md](website/TIMEGRID.md).

Rich-text editing, maps, embedded PDF viewers, signature pads and image cropping
remain outside the library's current scope. Application integrations may supply
capabilities that require JavaScript, canvas or an iframe at the app boundary.

## Long-term goals (ask the owner before starting)

Directions the owner has chosen to keep in view. None of them is scheduled. Do not
start, plan in detail or build any part of one without asking the owner first, and
do not add it to an automated run's plan on your own.

### An application specification format

A language-independent specification of a whole application that AI writes first and
implements later. Recorded 17 December 2026.

- **Form.** A restricted set of TypeScript types, checked by `tsc`, with no arbitrary
  TypeScript: entities and their traits, DTOs as projections of entities (`Pick`/`Omit`),
  actions and queries (input, output, errors, permissions, audit), views (what is
  shown, actions, states such as empty/error/no access, short web and mobile
  variants), permissions and roles.
- **Behaviour.** Business logic as `string[]` pseudocode, one step per line, starting
  with a fixed verb (`load`, `require`, `set`, `create`, `delete`, `audit`, `notify`,
  `fail`, `return`), so names and errors in the steps can be checked against the types.
  Each action carries a few given/when/then examples that become tests.
- **Views describe intent, not layout.** Klar decides how things look; the
  specification never holds CSS or class names.
- **Implementation.** The first target is Klar and klar-go. The specification does not
  replace the framework: the framework keeps the generated code thin, predictable and
  cheap, and the specification keeps the application free of any one implementation.
  Other targets (React, Svelte, Java, ...) need a foundation of their own and come
  later, if ever.
- **No generator.** AI implements; a checker compares the running server's contract
  (klar-go reads its entities at startup) with the specification, and the examples
  run as tests, so drift is caught rather than prevented by generation.
- **Open decision.** Whether the specification replaces the Go struct with `klar` tags
  as the source of truth, or sits above it as a contract that is checked against it.
- **Suggested first step.** Write a specification for one existing application (such
  as Campus) after the fact and see whether the checker catches deliberate drift.
