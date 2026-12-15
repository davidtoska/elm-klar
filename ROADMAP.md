# Roadmap

Klar is ready for its first release (1.0.0), which the owner publishes. Once published, the API is a promise: changes follow semantic versioning.
This file tracks future decisions, not completed work or a second component catalog.
Development rules live in [AGENTS.md](AGENTS.md); current public contracts live in
the [module reference](ai/modules/README.md).

## Before the first release and after

These were the priorities before freezing the API. Those that remain open are either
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

### Release gate

- Run `npm run check` and `npm run check:compat` (separate; the second needs the network).
- Review the independent [kitchen-sink trial](apps/kitchen-sink/FINDINGS.md),
  resolve confirmed gaps and preserve its distinction between rendering and
  interaction coverage. Keep the [HTTP integration guide](website/HTTP.md) tied
  to the runnable consumer when its application protocol changes.
- Review README, AI.md, public contracts and the first-release changelog.
- Publish only at the owner's request, following [AGENTS.md](AGENTS.md#releasing).


## On demand (not in 1.0.0)

Cut from the first release after the survey of what the ten applications asked for.
Each can come later without breaking 1.0.0: as a new function or module next to
the current one (typed `ConflictResolver` values would be a typed sibling, since changing
`Field`, `resolved` and `onApply` themselves is a major release). Start one when
a real application needs it.

| Item | Workaround today |
| --- | --- |
| `Form` kinds for `Tree`, `DataGrid` and `PermissionMatrix` | Render the component beside the form and hand its problems to `Form.outside`; the application keeps the component's state and checks it before submit |
| `TimeGrid` uneven slots (breaks, such as a lunch gap) and more than 10 resources | Use `workingHours` and `resourceWorkingHours` to shade unavailable time, and `slotMinutes` for one even step; page the resources into groups of up to 10 |
| `ConflictResolver` typed values (fields carry their own type, not text) | Convert to and from text at the application boundary when building each `field`; `showUnchangedFields` controls whether unchanged fields are listed |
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

`Klar.DataGrid` (editable cells, range selection, copy and paste, undo, virtual scrolling) is built;
its design is in [website/GRID.md](website/GRID.md). Formulas and merged cells stay outside
its scope until a real application needs them. `Klar.TimeGrid` is described in
[website/TIMEGRID.md](website/TIMEGRID.md). Also built since the first draft of this
list: `Klar.Menubar`, menu submenus and checkable items, hoverable and Escape-dismissable
tooltips, `Klar.PinInput`, `Klar.Indicator`, `Klar.ShowMore`, `Klar.PermissionMatrix`, the Form kinds
autocomplete, tree select, transfer and recurrence, and DataGrid pinned and computed columns.

Rich-text editing, maps, embedded PDF viewers, signature pads and image cropping
remain outside the library's current scope. Application integrations may supply
capabilities that require JavaScript, canvas or an iframe at the app boundary.
