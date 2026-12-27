# Status: Klar autobuild

## 27. des 2026: de ti appene er ferdige (gren `klar-utbedring`)

Dette avløser kjørenotatene under, som er historikk fram til pausen 17. des.

- **Appene:** Alle ti er bygget ferdig og prøvd i nettleser med alle rollene, i flere runder med ny tester hver gang. Alle alvorlige funn er rettet og kontrollert.
- **Biblioteket:** Feilene som appene, rolletestene og åtte AI-prøver fant, er rettet. Alle åtte prøvene ga en app som virker, bygget bare fra dokumentasjonen.
- **Siste runde:** Et felt som forsvinner når siden byttes, sender ikke lenger melding til neste side (`Event.onBlur`, `onFocusOut`, `onFocusEnd`; regel i AGENTS.md og `check:rules`).
- **Kontroll 27. des:** 16 848 enhetstester i biblioteket, 1 801 i appene og 301 nettleserfiler er grønne. Go-testene er sist kjørt 26. des; ingen Go-kode er endret siden.

Kjente avvik, ingen av dem stopper bruk:

- `main.js` er 6–7 MB i de største appene (ca. 1,2 MB gzip) mot planens 3,5 MB. Det meste er Klar.
- Northstar beholder sin egen server (K1, E7). Overgang til `klar-go` ville logget ut alle og kortet økten fra 30 dager til 12 timer.
- Harbor regner dager i UTC: rett etter midnatt norsk tid er «i dag» fortsatt i går.
- Northstar, romforespørsler (`Page/Rooms/Requests.elm`): en godkjenning som avslår andre, flytter fokus når listen er lest på nytt. Samme mønster ga en feil i invitasjonene; her er ingen feil sett.
- Chrome sender ingen `onBlur` for et felt som koden skjuler med `display:none`.
- Når kode bytter steg i et skjema: et tall med desimaler satt bare i visningen avrundes ikke, en dato som skrives i regelbygger eller gjentakelse leses ikke, og en halv periode går videre uten feilmelding.
- Bare Chrome er prøvd. Firefox og Safari er ikke kjørt.

## Fram til 17. des

- **17. des 20:10: main pushet til GitHub (883eb079). CI er rød: 16 av 878 nettlesertester. Begge spor tar «CI first» (PLAN, CI-A og CI-B) før alt annet.** Disken ryddet til 17,8 GB ledig. Spor A rettet sin del (CI-A) i kjøring 42.

- **17. des: fullstack-designet er lagt inn i planen etter 22. des** (PLAN «Fullstack order» F1–F10, BRIEF §0 «Fullstack phase»). Spor A fortsetter etter T902, eier klar-go fra 23. des; spor B tar i bruk delene i appene (TBF). Ingen generator. F9-piloten stopper for eiers vurdering; F10 (plattform) er låst opp 17. des: modulær monolitt og database per leietaker; sikkerhetsgjennomgang (F10f) før noen app tar den i bruk.
- **16. des: sporene bytter nå på, ett om gangen** (A, B, A, B …). Hvem sin tur det er, står i .autobuild/turn. Etter tirsdag 22. des kjører bare B.
- Siste kjøring: 42 (spor A, 17. des 20:58–22:03). **CI-A rettet:** GitHubs Linux-maskin har ingen mus, så Chrome der sa «(hover: none)» som en berøringsskjerm: verktøytips viste seg aldri og SideNav holdt en åpen gruppe synlig (nettlesertestene starter nå Chrome med mus); TimeGrid åpnet ingen meny på hurtigmenytasten på Linux (åpnes nå på tastetrykket på alle systemer). Alle B29-ønskene i HANDOFF-B besvart: PageHeader-knapper brytes, diagrametiketter tynnes etter bredde, AppShell flytter fokus til innholdet etter sidebytte, TreeSelect.leavesOnly, Budget.rejected/addLabel, SegmentedControl.withDescription; utskrift: en utskriftsknapp er umulig i ren Elm (DECISIONS), men en side skrives nå ut uten meny og med hele tabeller. DataGrid: Fjern-kolonnen står fast til høyre. Tre ferske Opus-gjennomganger, alle alvorlige og middels funn rettet. Enhetstester 16 389/16 389. **main -> f04b368f** (ikke pushet; CI viser først ved neste push om den er grønn).
- Kjøring 41 (17. des 17:28–19:00): B27/B28-ønskene; main -> 883eb079.
- Kjøringer: 42
- Ferdige oppgaver: 55/57 (+ 4 droppet; tirsdagslista 1–8, 11 og 13 krysset av i kjøring 29; 9 delvis, 12 er fyll)
- Sist grønn full sjekk: 16. des 12:15, kjøring 36 (031c3257). Kjøring 41 (28c6feaa): alt grønt til og med build:apps; test:browser 5 feil: kalenderens «Angre etter flytting» (biblioteket, rettet i 883eb079, kalenderen 34/34), Console-roller og Tracker J14/C11 (grønne alene), Fleet F25 (feiler alene, app-side: Mona lander på Vedlikehold; spor B).
- Disken: ca. 6,2 GB ledig ved slutten av kjøring 41.
- Neste: Kjøring 43 (spor A): nye B-ønsker i HANDOFF-B først; T901-sjekklisten; REPORT-draft.md oppdateres; perf:large-resultatet fra kjøring 42 (T302-quiet-run42.md: bare de store ikke-virtuelle tilfellene bommer; Tree.virtual med 100 000 noder består alt) vurderes; fri for nye funksjoner fra tirsdag 22. des kl. 16.
- Spor B (appene, `elm-klar-auto-b`, gren `autobuild-b`): **siste kjøring B30 (17. des 21:11–22:10 UTC), avsluttet tidlig fordi eieren satte byggingen på pause (begge planlagte jobber er slått av).** 13 commits, 9 spor (to Opus: Northstar, Console). CI-B rettet lokalt, venter på eierens neste push: Northstars dra-tester (venter to bilderammer per steg, dagen fra den faste klokka, ledige tidsluker, opprydding i finally; tilfellene 27–34 var følgefeil av 22; J10/N10 lot seg ikke gjenskape her, så årsaken er sannsynlig, ikke bevist), Helpdesk O1 (pengetekst varierer med språk/OS), Console-roller og Fleet F25 bekreftet. TB1: scripts/calendar-browser grønn alene. Ferdige deler: Helpdesk S33, Pulse X12, Fleet F27 + F28, People S21, Ledger S25. Halvferdige (committet grønt, [~] på tavla): Ledger S26, Harbor H19 + H20, Console S23, Tracker S26. Ikke startet: Helpdesk S34, Northstar N15a, People S18b, Pulse X2. go test -short grønn for alle åtte endrede apper; full test:browser ikke kjørt. Ingenting til main. Disk 15 GB.
- Apper (spor B, siste del på tavla): Ledger S25 x, S26 ~; Helpdesk S33 x (neste S34); Fleet F27 x, F28 x (neste F29); People S21 x (neste S18b); Tracker S26 ~ (C10/C12 på skjemaene igjen); Pulse X12 x (neste X2); Campus S27 x (neste S28); Console S23 ~ (E5 setCurrency egen del); Northstar CI-B rettet (neste N15a); Harbor H19 ~, H20 ~. TB1: kalenderbibliotekfila grønn; mangler én full app-nettleserkjøring på rolig maskin.

Arbeidskopi: `<workspace>\elm-klar-auto`, gren `autobuild` (fra main 8145f5e).
Jobben `klar-autobuild` kjører til tirsdag 22. des kl. 22:00 (flyttet en uke av eieren 14. des; spor B senest søndag 27. des), med 4–6 parallelle spor per kjøring. Den committer bare på
`autobuild`, pusher aldri og publiserer aldri.

## Tilstand

- Kjøring 15: Hver ny offentlig API ble gjennomgått av en fersk Opus-agent før commit
  (6 gjennomganger, alle alvorlige funn rettet). Sporene brukte igjen skript på Elm-filer
  i stedet for Edit; resultatet kompilerte og er formatert.

- Kjøring 14: Arbeidsmåten endret seg midt i kjøringen (eierens nye BRIEF kl. 12): jeg
  styrte opptil seks Sonnet-spor samtidig og lot en fersk Opus-agent gå gjennom hver ny
  offentlig API før commit (sju gjennomganger; alle alvorlige funn rettet). Merk: et spor
  la funksjoner i en Msg (forbudt etter regel); jeg rettet det før commit. Første
  skjermvisning av en tabell med 100 000 rader ble ca. 27 % raskere, men er fortsatt over
  målet på 500 ms under last (må måles på nytt på rolig maskin).

- Kjøring 12 (gjennomgang): Full sjekk grønn før start. Tre Opus-gjennomganger fant blant
  annet at DataGrid mistet en verdi skrevet med én tast + Enter og ikke kunne tømmes med
  Delete + Enter (rettet), og en tastaturfelle i tabelloverskriften som jeg selv laget
  (rettet før slutt). Nytt: tilstander synlige i Windows høykontrast, all bevegelse stopper
  ved «redusert bevegelse», større trykkflater og ingen «klistrete» hover på berøring, langt
  trykk åpner kontekstmenyen (iPad), Escape skjuler verktøytips i AppShell (WCAG 1.4.13),
  nettlesertester for alt dette og et sveip av 153 komponentsider (én kjent feil: T420).

- Kjøring 11: Nytt redigerbart rutenett (`website/GRID.md`), bygget som `Klar.DataGrid`
  (navnet `Grid` er tatt av `Layout`; se DECISIONS.md) og ikke eksponert før det er ferdig:
  tekst- og tallkolonner, regler som i skjema, redigering med Enter/Tab/Escape, `changes`,
  `accept`. En Opus-gjennomgang fant 4 alvorlige feil, alle rettet. Tabellens overskrift er
  ett tabulatorstopp. Filtersøk i store trær gjør mindre arbeid. Ny `website/RECIPES.md`.
  En første A0-prøve (app bygget kun fra AI.md/ai/) kompilerte uten feil; dokumentasjonen
  er rettet etter funnene (`.autobuild/A0-2026-12-13.md`).

- Kjøring 10: Ny `Klar.Menubar` (Fil/Rediger/Vis, tastatur etter WAI-ARIA, testet i Chrome).
  Alle komponenter tar nå språket fra `settings`; `locale`-attributtet er borte. Søk i
  TreeSelect med 100 000 noder: 30 ms per tast (før 271). MultiSelect-brikker er ett
  tabulatorstopp. UploadQueue knytter feilteksten til knappene og har `onRetryAll`.
  Design for redigerbart rutenett: `website/GRID.md`.

- Full `npm run check` tar ca. 8 minutter (a11y-sveipet legger til ~50 s); grønn i kjøring 12.
- Nye oppgaver fra app-funnene: T109 (Markdown i skjema), T407 (dag/uke-tidsrutenett),
  T603 (ustabil Harbor-test); oppskrifter lagt til T503, doktekster til T108.
- T101 er delt i T101a–c: fem ulike tallparsere i dag (også en privat i Table.Filter).
- `apps/harbor/package-lock.json` er nå committet (som i de andre appene).
