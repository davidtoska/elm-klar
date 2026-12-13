# Analyse: hva kan Klar lære av Mantine?

Dato: 13. desember 2026. Kilder: [ui.mantine.dev](https://ui.mantine.dev/) (123 ferdige
blokker i 24 kategorier) og [mantine.dev](https://mantine.dev/) (docs v9.9.1: ca. 130
kjernekomponenter, 85 hooks, utvidelsespakker, temasystem og Styles API).

Internt arbeidsnotat, ikke en del av pakken. Det er skrevet på norsk; det som eventuelt
blir bygd, skrives på engelsk som resten av Klar.

## Kort oppsummert

1. **Klar dekker allerede det meste av Mantine.** Nesten alle Mantine-komponenter som
   hører hjemme i en forretningsapp, har en Klar-motpart, ofte med mer innhold
   (tilgjengelighet, `Remote`, lokaler, store datamengder).
2. **Det største hullet er ikke en komponent, men et format.** ui.mantine.dev er en katalog
   av *sammensatte blokker*: en innloggingsside, et innstillingskort med brytere, et
   KPI-rutenett, en brukertabell med roller. Klar har [RECIPES.md](../website/RECIPES.md)
   med ni oppskrifter, men ikke et visuelt galleri av slike blokker. For en AI som
   hovedbruker er det den mest verdifulle ideen å ta med seg.
3. **Noen små, rene Elm-komponenter mangler** og er billige å legge til: en egen
   kopier-knapp, `Highlight` (uthevede treff i tekst), «vis mer» (Spoiler), indikator-prikk,
   PIN/OTP, rating, fargevelger og en navigasjonsprogresslinje.
4. **Det vi bør la være:** markedsføringsseksjoner (hero, features, karuseller, Tilt,
   Marquee, gradienter), emoji-velger og WYSIWYG-redigering (Tiptap). De passer ikke
   Klars mål eller krever JavaScript.

## Hva Klar allerede har (Mantine → Klar)

| Mantine | Klar |
| --- | --- |
| AppShell, Group/Stack/Grid/SimpleGrid/Container | `AppShell`, `Layout` |
| Splitter, Toolbar, Menubar, Menu, Popover, Tooltip, Modal, Drawer, Overlay | Samme navn i Klar |
| Spotlight | `CommandPalette` |
| Notifications, Notification | `Toast`, `NotificationCenter` |
| @mantine/modals (bekreft fra kode) | `ConfirmDialog` |
| Dropzone, FileInput, FileButton | `FileDrop`, `UploadQueue` |
| Select, MultiSelect, Autocomplete, TagsInput, Cascader, TreeSelect | Samme i Klar |
| MaskInput, NumberInput, PasswordInput (med styrkesjekk), SegmentedControl, Slider, Switch, Checkbox, Radio, Textarea | Samme i Klar |
| CurrencyInput (blokk) | `MoneyInput` |
| Chip (filtervalg) | `ToggleGroup.multiple`, `Tag` |
| Stepper, Tabs, Breadcrumbs, Pagination, NavLink, Tree | `Stepper`, `Tabs`, `Breadcrumbs`, `Pagination`, `SideNav`, `Tree` |
| Alert, EmptyState, Loader, Progress, RingProgress, Skeleton | `Alert`, `EmptyState`, `Spinner`, `Progress` (med `ring` og `segments`), `Skeleton` |
| Stat, StatsGrid, StatsRing, StatsSegments (blokker) | `Stat` (delta, trend), `Progress.ring`, `Progress.segments` |
| Accordion, Avatar, Badge, Card, Kbd, Timeline, DataList | `Accordion`, `Avatar` (+ gruppe), `Badge`, `Card`, `Kbd`, `Timeline`, `DescriptionList` |
| Table, TableSort, TableSelection, TableScrollArea | `Table`, `DataGrid`, `BulkBar` |
| DndList, DndTable | `Sortable`, `Kanban` |
| @mantine/dates (DatePicker, DateTimePicker, TimePicker, TimeGrid …) | `DatePicker`, `DateRangePicker`, `DateTimePicker`, `TimePicker`, `TimeGrid`, `Calendar`, `RecurrencePicker` |
| @mantine/charts (Area, Bar, Line, Composite, Donut, Scatter, Sparkline, Heatmap) | `Chart` (Line, Bar, Combo, Donut, Scatter, Sparkline, Heatmap) |
| @mantine/code-highlight (CodeHighlight, JsonViewer, Diff) | `CodeBlock`, `JsonViewer`, `Diff`, `Compare` |
| @mantine/form | `Form`, `Field`, `Validate`, `LeaveGuard` |
| ServerError / NotFound-sider (blokker) | `StatusPage`, `ErrorState` |
| use-hotkeys, use-state-history | `Shortcut`, `ShortcutHelp`, `History` |

Klar har også mye Mantine ikke har: `ApprovalFlow`, `AuditLog`, `PermissionMatrix`,
`RuleBuilder`, `Workflow*`, `WorkQueue`, `ConflictResolver`, `SavedViews`, `FilterBar`,
`AiChat`, `AiReview`, `ServerList`.

## Kandidater, sortert etter verdi og kostnad

### A. Små og billige (ren Elm, ingen JavaScript)

| Forslag | Hva det er | Hvorfor | Merknad |
| --- | --- | --- | --- |
| ~~`CopyButton`~~ | Knapp som kopierer en tekst og viser «Kopiert» en stund | Droppet: ren Elm har ingen tilgang til utklippstavlen (krever `navigator.clipboard` via port). Klar viser i stedet teksten i et skrivebeskyttet felt som brukeren kopierer selv (`SavedViews`, `CodeBlock`) | Kun mulig med JavaScript |
| `Text.highlight` | Uthev treff i en tekst (`<mark>`) | Klar uthever allerede treff internt i Search, Select, Menu, CommandPalette; appen trenger det i egne lister og søkeresultater | Bør bruke samme matching som Search (ordstart, avstand) |
| `Spoiler` / «vis mer» | Kutter lang tekst etter n linjer med vis mer/mindre | Vanlig i beskrivelser, kommentarer, logger | Må måle høyde (`Browser.Dom`) eller bruke `line-clamp` + knapp |
| `Indicator` | Prikk eller tall i hjørnet av et element | Roadmapen nevner en varslingsklokke; samme byggestein for ulest-tall på ikoner og avatarer | Må ha tekst for skjermlesere |
| `PinInput` | Rad av ett-tegns-felt for engangskoder | Roadmapen: «OTP/PIN only when needed». Vanlig i innlogging og 2FA | Lim inn hele koden, `autocomplete="one-time-code"` |
| `Rating` | Stjerner som input og visning | Roadmapen: «ratings … only when needed» | Radio-gruppe under panseret |
| `NavigationProgress` | Tynn linje øverst mens en side laster | Passer med `Remote` og ruteskifter i `AppShell` | Må ikke annonseres hver gang |
| `Fieldset` | Gruppe av felt med legend | Sjekk om `Form`/`Field` allerede dekker dette før bygging | Mulig at det finnes |

### B. Middels (mer design, fortsatt ren Elm)

| Forslag | Hva det er | Merknad |
| --- | --- | --- |
| `ColorInput` / `ColorPicker` | Fargefelt med velger og forhåndsvalgte farger | Står allerede under «Forms» i roadmapen. Start med `<input type="color">` + swatches, ikke et eget fargehjul |
| `HoverCard`, `Tour` | Kort ved hover; guidet omvisning | Står allerede i roadmapen |
| `OverflowList` | Vis det som får plass, resten som «+N» | Gjenbrukbart for tagger i tabellceller, brødsmule-kollaps (roadmap), Toolbar-overflyt. Krever måling via `Browser.Dom` |
| `TableOfContents` med scroll-spy | Innholdsfortegnelse som markerer aktiv seksjon | `Markdown.headings` finnes. Scroll-spy uten JS må lytte på scroll og måle; vurder om aktiv markering er verdt det |
| `CommentThread` med `@mentions` | Mantine har `Mentions` | Står i roadmapen |
| Nye diagramtyper | Funnel, Gauge/Bullet, BarsList, Waffle, Treemap, Radar | Treemap står i roadmapen. Funnel og BarsList er nyttigst i forretningsapper; Radar og Candlestick sjelden |
| Kalendervisninger | `@mantine/schedule`: Month, Agenda, Resources-visninger | Month og agenda står i roadmapen; ressursvisning (rom, personer) er et eget prosjekt |
| `Persona` | Avatar + navn + rolle/e-post i én linje | Finnes trolig som komposisjon av `Avatar` + `ListItem`; kan bli en oppskrift heller enn en komponent |

### C. Ideer som ikke er komponenter

1. **Blokkgalleri for AI-byggere (anbefales først).** ui.mantine.dev er i praksis
   «kopier denne skjermbiten». Klar kan få et tilsvarende galleri i showcase/website:
   kjørbare, kompilerte blokker som AI-en kan kopiere. Gode første kandidater, valgt etter
   hva forretningsapper trenger:
   - innloggingsside, glemt passord, 2FA-kode (med `PinInput`)
   - innstillingskort med brytere (SwitchesCard), varslingsinnstillinger
   - KPI-rutenett med delta og ring (StatsGrid/StatsRing), målkort med fremdrift
   - brukertabell med rollevalg og status (UsersRolesTable), brukermeny i toppen
   - sidemenyvarianter: ikonrail, nestet, med søk (Klar har `SideNav`; vis variantene)
   - 404/500/503 med `StatusPage`
   - FAQ med `Accordion`, kontaktskjema
   Dette utvider [RECIPES.md](../website/RECIPES.md) (som er wiring-oppskrifter) med
   *visuelle* oppskrifter, og blokkene kan sjekkes av `npm run check:doc-examples`.
2. **Navngitte deler og stabile klassenavn (Styles API).** Mantine eksponerer hver del av en
   komponent (`root`, `label`, `section` …) med stabile klasser. Klar bør i det minste
   dokumentere hvilke klasser og CSS-variabler appen trygt kan overstyre, slik at tilpasning
   ikke skjer mot interne navn som kan endres etter 1.0.
3. **Auto-kontrast for egne farger.** Mantines `autoContrast` velger hvit eller svart tekst
   ut fra fargens luminans. Relevant for `Tag.color` og andre steder appen gir en egen farge.
4. **Hooks → Elm-byggesteiner.** De fleste React-hooks er unødvendige i Elm, men noen peker
   på reelle behov:
   - `use-idle` → sesjonstimeout (står i roadmapen)
   - `use-network` → «Du er frakoblet»-banner (`Browser.Events` + `navigator.onLine` krever
     en port eller custom element; sjekk først)
   - `use-headroom` → topplinje som skjules ved scrolling ned i `AppShell`
   - `use-document-title` → finnes i Elm via `Browser.Document`
5. **Hver komponent med `unstyled`/headless-modus** er ikke en god idé for Klar: Klar
   sin styrke er at ting ser riktige og tilgjengelige ut uten valg.

### D. Ikke for Klar

Hero-, feature-, banner- og bloggseksjoner, karuseller, `Tilt`, `Marquee`,
`BackgroundImage`, gradientvarianter, sosiale innloggingsknapper med merkevarer,
emoji-velger, `QRCode` (eget prosjekt), `RollingNumber`, `FloatingWindow`, lightbox og
rik tekst-redigering (Tiptap). Klar er for datatunge forretningsapper, og flere av disse
krever JavaScript-biblioteker.

## Om tekstredigering

Mantine har rik tekst via `@mantine/tiptap`, som er bygd på et JavaScript-bibliotek
(Tiptap/ProseMirror) rundt `contenteditable`. I ren Elm kan man ikke styre
`contenteditable` pålitelig (markør, markering, IME og angre ligger i nettleseren, og Elms
virtuelle DOM kolliderer med endringene brukeren gjør). Derfor står rik tekst utenfor
Klars omfang i roadmapen.

Det Klar har i ren Elm:

- `Klar.MarkdownEditor`: tekstområde med verktøylinje og levende forhåndsvisning (side om
  side eller faner), etikett, hint, feil, `maxLength`, `rows`, `readOnly`. Verktøylinjen
  kan ikke konfigureres (hvilke knapper som vises).
- `Klar.TextArea` for ren tekst, `Klar.InlineEdit` for redigering på stedet.

Mulige neste steg innenfor ren Elm, hvis det trengs:

1. Konfigurerbar verktøylinje i `MarkdownEditor` (velg knapper, egne knapper som setter inn
   tekst rundt markeringen). Additivt.
2. Skrivehistorikk (angre/gjør om) i `MarkdownEditor`, står allerede i roadmapen.
3. En kodeeditor med syntaksfarger er mulig i ren Elm med et gjennomsiktig `textarea` over
   en farget `pre` (samme teknikk som enkle kodeeditorer bruker). Det er et eget prosjekt.

## Forslag til rekkefølge

1. Blokkgalleri (C1), startet med 6–8 blokker fra listen over. Det gir mest for AI-bruk og
   avdekker hvilke små komponenter som faktisk mangler.
2. Små komponenter blokkene trenger: `Text.highlight`, `Indicator`, `PinInput`,
   `Spoiler`, og en konfigurerbar verktøylinje i `MarkdownEditor`.

## Status (13. desember, kveld)

Punkt 1 og 2 ble satt i gang samme kveld på grenen `claude/mantine-ideas`, med én
subagent per komponent og én for blokkgalleriet.
3. Dokumentere stabile klasser og CSS-variabler (C2) før 1.0, fordi det binder API-et.
4. Resten (B) etter behov fra en reell app, i tråd med roadmapens «On demand».
