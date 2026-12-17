# Klar som fullstack-rammeverk for SaaS-plattformer — designforslag

Utkast 16. desember 2026. Til eier for beslutning. Ingenting her er bygget ennå.

Grunnlaget er en gjennomlesing av de tolv appene og `klar-go` på grenen `autobuild-b`
16. desember: serverkoden, databaseskjemaene og Elm-klientene. Tallene er omtrentlige
(grep-tellinger, ±10 %).

---

## 1. Kort fortalt

Appene beviser at Klar fungerer, men de bygger det samme om og om igjen. Hver entitet
beskrives fem til åtte ganger: SQL, Go-struktur for inn, Go-struktur eller map for ut,
radskanning, Elm-type, Elm-dekoder, Elm-enkoder, tabellkolonner og skjemafelt. I tillegg
lager hver app sine egne utgaver av lagrede visninger, varsler, innstillinger, tellere,
tidsstyrte jobber, søk og eksport.

Forslaget er å bygge Klar videre i tre lag, i denne rekkefølgen:

1. **Felles kontrakt mellom Go og Elm.** Feilformat, sidevisning, idempotensnøkler og
   økt får én felles utgave på begge sider. Det er lite arbeid og fjerner kopier i ti apper.
2. **Fellestjenester i `klar-go`** med tilhørende Elm-moduler: innstillinger, lagrede
   visninger, varsler, kommentarer, vedlegg, tellere, jobber, søk og import/eksport.
3. **Entiteter bygget av grunnsteiner**, uten generator: én Go-struct og én Elm-beskrivelse
   per entitet, i stedet for fem til åtte. Til slutt kommer
   **plattformlaget**: felles identitet og leietakere for mange apper, med Console som
   kontrollpanel.

Hvert lag skal ha samme prinsipp som resten av Klar: dype moduler, lite API, kompleksiteten
gjemt inni, ingen eksterne systemer.

---

## 2. Hva appene viser

### Størrelse

| | Linjer |
|---|---|
| Serverkode i appene (Go, uten tester) | ca. 117 000 |
| `klar-go` (uten tester) | ca. 2 600 |
| Elm-kode i appene | ca. 200 000 |
| Andel av Elm-koden som er API- og datarør (typer, dekodere, kall) | 11–13 % målt, reelt mer |
| Generatorer for demodata (`seed*.go`) | ca. 22 500, 19 % av all serverkode |

Alle appene med server bruker nå `klar-go`, men Northstar (kalenderen) bare delvis.
Appene har over 30 kommentarer merket `KLAR-GO GAP`.

### Det som gjentar seg på serversiden

| Mønster | Apper | Kode i dag |
|---|---|---|
| Versjonskolonne og konfliktsjekk (409 med gjeldende verdi) | 9 | skrevet på nytt i hver app |
| Lagrede visninger | 9 | ca. 900 linjer i 5 apper, to ulike modeller |
| Innstillinger per bruker | 10 | JSON-felt eller faste kolonner |
| Varsler (`notifications`) | 7 | ca. 1 100 linjer, nesten like tabeller |
| Revisjonslogg utenom forespørsler | 10 | ca. 1 000 linjer, mest for å skrive utenfor en forespørsel |
| Historikk per entitet (`*_events`) | 8 | hver sin tabell |
| Tellere og nummerserier | 6 | fire ulike tabellnavn |
| Tidsstyrte jobber og simulering | 7 | ca. 2 100 linjer |
| Tilstandsmaskiner (status med lovlige overganger) | 5 | 120–270 linjer hver |
| Søk | 5 | ca. 700 linjer, LIKE; bare Helpdesk har FTS5 |
| CSV-eksport / -import | 10 / 3 | ca. 840 / 900 linjer |
| Filteromslag rundt `klar.List` | 8 | ca. 1 600 linjer |
| Kommentarer, merkelapper, vedlegg | 4–5 hver | ulik form i hver app |
| Roller og rettigheter som Go-kart | 10 | ca. 4 500 linjer med autentisering og tilgang totalt |

### Det som gjentar seg i Elm

| Mønster | Apper | Merknad |
|---|---|---|
| `Failure`, `resolve`, `toProblem` (feilsvar til `Klar.Remote`) | 10 | nesten ren kopi |
| 422 til feltfeil i skjema | 11 | samme logikk |
| Idempotensnøkler | 11 | tre apper har tegn-for-tegn like moduler |
| URL fra `ServerList.Request` | 10 | |
| Dekoder for side med rader `{items, total}` | alle | hver skriver sin egen |
| Økt og bruker | 9 | nesten samme form |
| Hjelpere som `andMap`, `required`, tidsdekoder | 8 | redefinert i 16 filer |
| Feltetiketter på to språk | alle | samme etikett ofte skrevet to ganger, i skjemaspesifikasjonen og i visningen |

Elm-biblioteket har i dag **ingen HTTP-del**. Hver app bygger kontrakten mot `klar-go`
for hånd, og `apps/console/PATTERNS.md` heter bokstavelig talt «which file to copy».

### Ett felt, mange steder

`postalCode` i Ledger finnes i 6 Elm-filer og 3 Go-filer. En kurs i Campus er definert
i SQL, som Go-inndata, som to ulike map-er ut, som Elm-type og -dekoder og som
skjemaspesifikasjon. En sak i Tracker har fem Go-former og fire Elm-former. Dette er det
viktigste funnet: **det meste av det er mekanisk** gitt feltets navn, type, etikett,
grenser og om det kan sorteres og søkes i.

---

## 3. Prinsipper

1. **Dype moduler, lite API.** Samme regel som for Klar og `klar-go` i dag. Én måte å
   gjøre hver ting på.
2. **Ingen arv og ingen ORM.** Verken Go eller Elm har arv. Felles egenskaper (id,
   leietaker, versjon, opprettet/endret, arkivert) blir en del av definisjonen og kommer
   automatisk, ikke via en baseklasse.
3. **Ingen generator.** All kode skrives for hånd av byggeklosser fra bibliotekene. Koden
   du leser, er koden som kjører.
4. **Bibliotekene tar det mekaniske.** Det som er likt for alle entiteter, gjør `klar-go` og
   Klar. Appen skriver bare det som er spesielt for forretningen.
5. **Autonomt.** SQLite, én Go-binær, ingen eksterne tjenester. E-post og webhooks lagres i
   en utboks, men sendes ikke før du bestemmer det.
6. **Bevist før det trekkes ut.** Hver ny del i rammeverket må erstatte kode i minst tre
   apper. Slik ble `klar-go` til, og det fungerte.
7. **Skrevet for AI-brukeren.** Hver offentlig del dokumenteres slik at en agent kan bruke
   den riktig uten å lese kildekoden.

---

## 4. Lag 1: felles kontrakt mellom Go og Elm

**Hva:** En ny Elm-modul i Klar, for eksempel `Klar.Api`, som er motstykket til `klar-go`:

- sender forespørsler og leser feilsvaret (`Problem`) inn i `Klar.Remote`;
- 422 til feltfeil i `Klar.Form`;
- 409 med gjeldende verdi rett inn i `Klar.ConflictResolver`;
- idempotensnøkler, med samme oppførsel som de tre like kopiene i dag;
- URL fra `ServerList.Request` og dekoder for `Page`;
- økt, bruker og rettigheter (`/api/session`).

**Kostnad:** Klar-pakken får en avhengighet til `elm/http`. Det er en endring i det
offentlige API-et, men pakken er ikke publisert ennå.

**Gevinst:** Fjerner ca. 300–600 linjer i hver app, og nye apper starter riktig.
Kontrakten kan testes én gang mot `klar-go`.

**Størrelse:** Liten. Kan gjøres av autobuild etter 22. desember.

---

## 5. Lag 2: fellestjenester i `klar-go`

Hver tjeneste er en del av `klar-go` med egne `klar_*`-tabeller, og en tilhørende
Elm-modul der den trengs. En app slår på en tjeneste med én linje.

| Tjeneste | Hva den gir | Erstatter |
|---|---|---|
| Innstillinger | språk, tema, tetthet, egne felt per app | 10 apper |
| Lagrede visninger | navngitte, delbare visninger per liste, koblet til `Klar.SavedViews` | 9 apper |
| Varsler | varsler med lest/avvist, levert via endringsstrømmen | 7 apper |
| Endringsstrøm | `/api/changes` for live oppdatering, samme for alle | flere apper |
| Historikk | felt-for-felt-historikk per post, bygget på revisjonsloggen | 8 tabeller |
| Kommentarer | tråd per post, koblet til `Klar.CommentThread` | 5 apper |
| Vedlegg og filer | lagring på disk, innholdsadressert, versjoner | 4 apper |
| Merkelapper | merkelapper per post | 4 apper |
| Tellere | nummerserier per leietaker («INV-2026-0042») | 6 apper |
| Jobber | varige jobber og planlegger i SQLite, med nye forsøk | 7 apper |
| Utboks | e-post og webhooks lagret, ikke sendt | Console, Harbor |
| Søk | SQLite FTS5 bak `List.Search` | 5 apper |
| Import og eksport | CSV ut fra enhver liste; import med kontroll før lagring | 10 / 3 apper |
| Tilstandsmaskin | lovlige overganger, rettighet per overgang, logget | 5 apper |
| Klokke | virtuell klokke for demo og test | 4 apper |
| Demodata | deterministisk generering av realistiske data | 22 500 linjer i 10 apper |

Rekkefølgen bør følge gevinsten: konfliktsjekk, innstillinger, lagrede visninger,
varsler og endringsstrøm først, deretter jobber, tellere, søk og eksport.

---

## 6. Lag 3: entiteter bygget av grunnsteiner, uten generator

Eier, 17. desember: ingen generator. Alt skrives for hånd, men av byggeklosser fra
bibliotekene, slik at hver entitet beskrives **én gang i Go og én gang i Elm** i stedet
for fem til åtte ganger. Ingen kode lages av et verktøy.

### Go: én struct per entitet, lest av `klar-go` ved oppstart

Entiteten er en vanlig Go-struct. Tagger sier hva hvert felt er, slik `json`-tagger
gjør i dag. `klar-go` leser taggene én gang når appen starter, uten kodegenerering:

```go
type Customer struct {
    Name        string         `klar:"name,required,max=120,sort,search"`
    PostalCode  string         `klar:"postalCode,max=12"`
    Country     string         `klar:"country,sort,filter"`
    Outstanding klar.Money     `klar:"outstanding,readonly,sort"`
    Owner       klar.ID[User]  `klar:"owner,filter"`
}

var customers = klar.Resource[Customer]("customers",
    klar.Tenant, klar.Versioned, klar.Timestamps, klar.Archivable)

app.Resource(customers, "customer.read", "customer.write")
```

Ut fra dette gir `klar-go`:
- liste, hent, opprett, endre og arkiver, med idempotens, revisjon og 409 ved konflikt;
- revisjonsrader med felt-for-felt-endringer;
- de tre DTO-formene (se under);
- en sjekk ved oppstart av at tabellen i databasen har kolonnene structen krever, så en
  glemt migrering stopper appen med en tydelig melding i stedet for å feile senere.

Appen legger til egne regler med noen få kroker (validering, før lagring, etter lagring)
og skriver egne handlere når en ressurs ikke passer. **SQL-migreringene skrives for hånd**,
som i dag.

### Elm: én beskrivelse per felt, bygget av `Klar.Field`

Hvert felt beskrives én gang. Fra den ene verdien får siden dekoder, enkoder,
tabellkolonne, skjemafelt og filter:

```elm
name : Field CustomerFields String
name =
    Field.text "name" .name (\v c -> { c | name = v })
        |> Field.label { en = "Name", nb = "Navn" }
        |> Field.max 120
        |> Field.sortable

fields : Decoder CustomerFields
fields =
    Decode.succeed CustomerFields
        |> Field.decode name
        |> Field.decode postalCode

columns = [ Field.column name, Field.column country, Field.column outstanding ]
```

Etiketter på to språk hører hjemme her, i Elm, ikke i Go.

### Hvordan Go og Elm holdes like uten generator

Når en entitet beskrives to steder, kan de komme ut av takt. Det fanges av en test,
ikke av generert kode: i testmodus viser `klar-go` kontrakten for hver ressurs (feltnavn,
typer, hva som kan skrives), og en felles testhjelper sjekker at Elm-beskrivelsene for
den samme ressursen stemmer med den. Et felt som finnes i Go, men mangler i Elm, gir en
rød test.

### Hva det koster sammenlignet med en generator

| | Med generator | Uten (dette forslaget) |
|---|---|---|
| Beskrivelser per entitet | 1 | 2 (Go-struct og Elm-felt) |
| Omtaler av et felt i Elm | 1 | ca. 3 (posttype, feltbeskrivelse, dekoderlinje) |
| Verktøy å vedlikeholde | generatoren | ingen |
| Koden er det du leser | nei, kilde og resultat er to ting | ja |

Sider, egne celler, betingede felt og forretningsregler skrives for hånd uansett.

### Komposisjon: grunnsteiner i stedet for baseklasser

Entiteter bygges av to slags grunnsteiner som finnes i både Go og Elm.

**Felttyper** (verdiene). Hver vet sin SQL-type, Go-type, JSON-form, Elm-type med
dekoder og enkoder, tabellkolonne og skjemafelt:
`Id`, `Text` (med grenser), `Email`, `Int`, `Decimal`, `Money` (beløp i øre + valuta),
`Date`, `Timestamp`, `Bool`, `Choice` (enum), `Ref` (til en annen entitet).

**Egenskaper** (byggeklosser som settes på en entitet). Hver gir kolonner, Go-oppførsel,
Elm-felt og standard tabellkolonner og filtre:

| Egenskap | Felt | Gir |
|---|---|---|
| Identity | `id` | typet id per entitet |
| Versioned | `version` | konfliktsjekk, 409 med gjeldende verdi |
| Timestamps | `createdAt`, `createdBy`, `updatedAt`, `updatedBy` | fylles automatisk |
| Tenant | `tenantId` | filtreres automatisk |
| Archivable | `archivedAt`, `archivedBy` | arkiver og gjenopprett i stedet for slett |
| Ordered | `position` | flytt opp/ned |
| Owned | `ownerId` | «mine» og tilgang per eier |
| Status | `status` | lovlige overganger (tilstandsmaskin) |
| Taggable, Commentable, Attachable, Historied | egne tabeller | merkelapper, kommentarer, vedlegg, historikk |

**Formen på begge sider: konvolutt med metadata.** Felles felt ligger i en egen
`meta`-del, entitetens egne felt i `fields`:

```go
// Go: generisk konvolutt, entitetens egne felt som vanlig struct
type Entity[T any] struct {
    Meta   Meta `json:"meta"`   // id, version, createdAt/By, updatedAt/By, archivedAt, tenantId
    Fields T    `json:"fields"`
}
type CustomerFields struct { Name string `json:"name"`; PostalCode string `json:"postalCode"` }
```

```elm
-- Elm: samme form; Meta og dekoderen kommer fra Klar
type alias Entity a = { meta : Meta, fields : a }
type alias Customer = Entity CustomerFields
customer : Decoder Customer
customer = Entity.decoder customerFields
```

Hvorfor konvolutt og ikke flate felt: Elm har verken arv eller innebygging, og
utvidbare poster kan ikke dekodes generisk. Med `meta` som egen del kan felles kode
virke på *enhver* entitet uten å kjenne den: konfliktsjekk, arkivering, historikk,
revisjon, «sist endret av»-kolonner og lister. Typet id (`Id Customer` i Elm,
`ID[Customer]` i Go) hindrer at en kunde-id brukes som en ordre-id.

### DTO-laget: tre former per entitet

Databasen eksponeres aldri direkte. Kontrakten mellom Go og Elm er et eget DTO-lag,
laget av `klar-go` ut fra struct-taggene, med tre former per entitet:

| Form | Brukes til | Inneholder |
|---|---|---|
| `Row` | lister og tabeller | meta + feltene som vises i listen |
| `Detail` | én post | meta + alle lesbare felt, oppslag løst opp (`owner` som `{id, name}`) |
| `Input` | opprett og endre | bare feltene klienten får skrive, pluss `version` ved endring |

Hvert felt merkes med hvor det hører hjemme: `.ReadOnly()` (aldri i `Input`),
`.Detail()` (ikke i `Row`), `.Hidden()` (aldri ut, for eksempel passordhash).
Tracker har i dag fem Go-former for en sak laget for hånd; dette gjør det til tre,
med samme navn i alle apper. DTO-laget er også stedet for versjonering av API-et når
eksterne klienter kommer.

### Pilot

Ledger-kunden (23 felt) og Campus-kurset. Mål hvor mange linjer som forsvinner og om
appene blir lettere å lese, før `klar.Resource` og `Klar.Field` tas i bruk bredt.

---

## 7. Plattformlaget: fellestjenester for mange apper

I dag er hver app en øy: egne brukere, egne økter, egen leietaker-id. Console styrer bare
sitt eget fiktive produkt. For en SaaS-plattform trengs det delte kjernetjenester:

- **Identitet:** én brukerkonto og én innlogging for alle appene.
- **Leietakere:** ett register, med livsløp (prøve, aktiv, suspendert, stengt, slettet).
- **Abonnement og rettigheter:** planer, grenser, funksjonsflagg per leietaker.
- **API-nøkler** og **revisjon på tvers** av apper.
- **Console** som kontrollpanel for alt dette.

### Form: modulær monolitt (avgjort 17. des)

Én Go-binær der plattformen er kjernen og appene monteres som moduler:

```go
p := platform.Open(platform.Config{Data: "data/"})
p.Mount(ledger.App)
p.Mount(helpdesk.App)
p.Serve(listener)
```

- `platform.sqlite` holder identitet, leietakere, abonnement, flagg og nøkler.
- Hver app har sin egen databasefil, slik som i dag.
- Én innlogging på samme domene gjelder alle appene.
- Hver app kan fortsatt kjøres alene, slik den gjør nå.
- Kan deles opp i egne tjenester senere hvis det blir nødvendig, uten å endre appene.

### Adminpaneler for plattformeieren (eier, 17. des: «Viktig med admin paneler for platform eier også»)

Plattformeieren og staben trenger sitt eget grensesnitt, adskilt fra det leietakerne ser.
Plattformen gir et admin-API med egne roller for staben (lese, støtte, drift, økonomi, eier),
og Console er grensesnittet. Panelene:

| Panel | Innhold |
|---|---|
| Oversikt | antall leietakere per tilstand, nye og avsluttede, aktive brukere, inntekt (MRR), varsler som krever handling |
| Leietakere | søkbar liste med tilstand, plan, apper, brukere, bruk, databasestørrelse, siste aktivitet; detaljside med livsløp (prøve, aktiv, suspendert, stengt, slettet) |
| Brukere | alle kontoer på tvers av leietakere, medlemskap, låste kontoer, avslutt økter |
| Apper | hvilke apper som er montert, hvilke leietakere som bruker hver app, versjon og migreringsstatus |
| Databaser | én rad per (app, leietaker): størrelse, migreringsversjon, siste sikkerhetskopi, eksport, gjenoppretting |
| Abonnement og bruk | planer, grenser, bruk mot grenser, fakturagrunnlag (uten ekstern betaling) |
| Funksjonsflagg | per leietaker og per app, med utrulling i prosent |
| Støtte | se det leietakeren ser, med samtykke, tidsbegrenset og logget |
| Jobber og drift | køer, feilede jobber, utboks, helse per app, feillogg |
| Revisjon | alt staben har gjort, på tvers av leietakere, kan ikke slettes |
| Ansatte | plattformens egne ansatte, roller og rettigheter (se under) |

Alt bygges av Klar-komponenter som de andre appene, og alle handlinger fra staben
revisjonslogges med hvem, hva og på vegne av hvilken leietaker.

#### Plattformansatte og rettighetene deres (eier, 17. des: «platform ansatte må også være med, med rettigheter»)

Ansatte er egne kontoer i plattformen, adskilt fra leietakernes brukere. En ansatt er aldri
automatisk medlem av en leietaker.

- **Ansattliste:** inviter, deaktiver og avslutt en ansatt. Ved avslutning stoppes alle
  økter og all støttetilgang med en gang. Hvem som er lagt til og fjernet, og av hvem,
  logges.
- **Rettigheter, ikke bare roller:** en fast liste med rettigheter (for eksempel
  `tenant.read`, `tenant.suspend`, `tenant.delete`, `user.lock`, `support.view`,
  `support.act`, `billing.read`, `billing.adjust`, `flags.write`, `database.export`,
  `database.restore`, `staff.manage`). Rollene er navngitte sett av rettigheter. Faste
  roller følger med (lese, støtte, drift, økonomi, eier), og eieren kan lage egne.
- **Avgrensning:** en ansatt kan begrenses til visse leietakere eller apper, for eksempel
  en støtteperson som bare ser kundene sine.
- **Farlige handlinger:** sletting av en leietaker, gjenoppretting av en database og
  endring av ansattes rettigheter krever en grunn i fritekst. Sletting og gjenoppretting
  krever i tillegg godkjenning fra en annen ansatt med samme rettighet.
- **Midlertidig tilgang:** en ansatt kan få en rettighet for en avgrenset tid (for eksempel
  to timer støttetilgang). Den går ut av seg selv og logges.
- **Innlogging:** tofaktor med TOTP (en kodeapp, ingen ekstern tjeneste) er påkrevd for
  ansatte. Ansattøkter er kortere enn kundeøkter.
- **Eieren** kan ikke låses ute: det finnes alltid minst én aktiv ansatt med `staff.manage`.
- **Panelene viser bare det den ansatte har rett til.** Knapper for handlinger uten
  rettighet vises ikke, og serveren avviser dem uansett.

### Adminpaneler for leietakerne (eier, 17. des: «Leietakerne må også ha egne adminpaneler for sine brukere»)

Hver leietaker har sine egne administratorer, som styrer sin egen organisasjon uten å
gå via plattformens stab. Dette er en egen app, **Account**, som plattformen monterer for
hver leietaker. Den er adskilt fra Console: Console er for plattformeieren, Account er for
kunden. En leietakeradministrator ser aldri andre leietakere.

| Panel | Innhold |
|---|---|
| Brukere | inviter, deaktiver, fjern, send ny invitasjon, nullstill tofaktor, avslutt økter |
| Roller og rettigheter | roller per app, med rettighetene hver app definerer; faste roller og egne roller |
| Grupper og team | samle brukere og gi roller til en hel gruppe |
| Tilgang til apper | hvilke av leietakerens apper hver bruker eller gruppe kan bruke |
| Sikkerhet | krav om tofaktor, passordregler, øktlengde |
| Organisasjon | navn, logo, språk, tidssone, valuta |
| Abonnement og bruk | nåværende plan, bruk mot grenser, fakturaer (lese) |
| API-nøkler | leietakerens egne nøkler, med rettigheter og utløp |
| Revisjon | alt som har skjedd i leietakeren, filtrerbart, med eksport |
| Støttetilgang | se og godkjenne eller avslå plattformstabens forespørsler om tilgang |
| Data | eksport av alle leietakerens data; be om sletting |

Rettighetene er lagdelte: plattformen eier listen over rettigheter i hver app (definert av
appen), leietakeren setter dem sammen til egne roller, og en leietakeradministrator kan
aldri gi mer enn planen tillater eller mer enn hen selv har. Det finnes alltid minst én
aktiv administrator i hver leietaker. Pålogging via kundens egen identitetsleverandør
(SSO) venter, fordi den krever et eksternt system.

### Brukertilganger i alle leietakere (eier, 17. des: «alle tenantsene vil også trenge brukertilganger»)

Hver bruker i hver leietaker skal ha riktig tilgang i hver app, og det skal være likt i alle
appene. Det er tre nivåer, og alle håndheves av serveren:

1. **Tilgang til appen:** om brukeren får åpne appen i det hele tatt (fra Account).
2. **Rettighet per handling:** det `klar-go` gjør i dag med en rettighet per rute, men
   rettighetene kommer nå fra brukerens roller i leietakeren, ikke fra appens egen kode.
3. **Tilgang per post:** hvilke poster brukeren ser og kan endre. Rollen gir et omfang per
   rettighet: *egne* (poster brukeren eier), *teamets*, *avdelingens*, eller *alle*. Dette
   bygger på egenskapene `Owned` og `Tenant` fra avsnitt 6, og `klar-go` legger
   filteret på lister og oppslag selv, slik det i dag gjør med leietaker. En app kan ikke
   glemme det.

Klienten får brukerens rettigheter med økten, og Klar skjuler knapper og menyvalg brukeren
ikke har rett til. Serveren avviser dem uansett.

**For brukeren selv** får Account en side «Min konto»: profil, passord, tofaktor, aktive
økter og enheter, språk og tidssone, varslingsvalg, personlige API-nøkler og en oversikt
over hvilke apper og roller brukeren har. Der kan brukeren også **be om tilgang**, og
forespørselen går til leietakerens administrator.

**For administratoren** gir Account en **tilgangsoversikt**: hvem som kan gjøre hva, i
hvilken app og med hvilket omfang, søkbar og mulig å eksportere. En **tilgangsgjennomgang**
med jevne mellomrom lar administratoren bekrefte eller fjerne tilganger, og alt logges.

### Database per leietaker?

`klar-go` har i dag én database med en `tenant_id`-kolonne. Alternativet er én
SQLite-fil per leietaker:

| | `tenant_id`-kolonne (i dag) | Fil per leietaker |
|---|---|---|
| Isolasjon | avhenger av at hver spørring filtrerer riktig | fysisk adskilt |
| Sletting og eksport av en leietaker | må gjøres rad for rad | slett eller kopier én fil |
| Sikkerhetskopi | én fil | mange filer |
| Skalering | én skriver for alle | én skriver per leietaker |
| Rapporter på tvers av leietakere | enkelt | vanskeligere |

**Avgjort 17. des:** fil per leietaker for appdata i plattformmodus, og `tenant_id` som i
dag for apper som kjører alene.

---

## 8. Plan i trinn

| Trinn | Innhold | Når |
|---|---|---|
| 0 | Alle apper over på `klar-go` (K1). Pågår. | til 27. des |
| 1 | `Klar.Api` i Elm. Appene tar den i bruk. | etter 22. des |
| 2 | Fellestjenester i `klar-go`, én om gangen, hver flyttet inn i appene som har den. | januar |
| 3 | `klar.Resource` i Go og `Klar.Field` i Elm. Pilot på Ledger og Campus, så resten. | januar–februar |
| 4 | Plattformlaget: identitet, leietakere, Console som kontrollpanel. | etter trinn 3 |

Trinn 1 og 2 kan kjøres av autobuild med samme oppsett som nå. Trinn 3 og 4 bør
ha deg med på designet før koden skrives.

---

## 9. Beslutninger som står på deg

1. ~~Hvor entitetsdefinisjonen bor~~ Avgjort 17. des: ingen generator; én Go-struct og én
   Elm-beskrivelse per entitet.
2. ~~`Klar.Api` i samme Elm-pakke~~ Valgt som standard 17. des, ut fra regelen om én pakke.
3. ~~Plattformform~~ Avgjort 17. des: **modulær monolitt**.
4. ~~Database per leietaker~~ Avgjort 17. des: **database per leietaker** i plattformmodus;
   apper som kjører alene, beholder `tenant_id`.
5. ~~Tidspunkt~~ Avgjort 17. des: etter 22. desember (PLAN «Fullstack order»).

---

## 10. Risiko

- **`klar.Resource` kan bli et rammeverk i rammeverket.** Motmiddel: pilot på to entiteter,
  og målt gevinst før den brukes bredt.
- **For mye i `klar-go`.** Motmiddel: regelen om tre apper, og hver tjeneste kan slås av.
- **Appene må skrives om underveis.** Det er meningen. De er bevisene for at
  rammeverket fungerer. Men det tar tid, og trinnene må tas ett om gangen.
- **Plattformlaget endrer sikkerhetsmodellen** (én innlogging for alt). Det trenger en
  egen gjennomgang før det tas i bruk.
