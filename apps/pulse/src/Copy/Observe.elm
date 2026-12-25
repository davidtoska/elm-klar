module Copy.Observe exposing
    ( applyRange
    , chainEmpty
    , chainHeading
    , chainStep
    , compareLabel
    , compareName
    , customActive
    , customRange
    , endFault
    , faultEnded
    , faultKind
    , faultsEmpty
    , faultsHeading
    , followedByFault
    , fromLabel
    , goToOverview
    , goToSimulator
    , happened
    , incompleteRange
    , lastAnswer
    , liveMark
    , matrixAria
    , matrixTitle
    , navOverview
    , navSimulator
    , noChanges
    , notYet
    , overviewDeploysAria
    , overviewLead
    , overviewTab
    , pause
    , pausedNote
    , pickScenario
    , presetName
    , previousSuffix
    , rangeAria
    , rangeLabel
    , recentChanges
    , refreshLabel
    , refreshName
    , resume
    , runScenario
    , scenarioLabel
    , scenarioStarted
    , serviceLabel
    , servicePlaceholder
    , signalErrorRate
    , signalLatency
    , signalRequests
    , signalSaturation
    , simModeName
    , simulatorLead
    , simulatorTitle
    , spanProblem
    , stateHeading
    , stateLine
    , stepClock
    , steppedHint
    , tileAlerts
    , tileErrorRate
    , tileIncidents
    , tileLatency
    , toLabel
    , waiting
    , whenWaiting
    )

{-| The texts of the overview, the range bar, the service signals and the simulator, in both languages.
-}

import Klar.Locale as Locale exposing (Locale)
import TimeRange exposing (Compare(..), Preset(..), Refresh(..), SpanProblem(..))


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


navOverview : Locale -> String
navOverview l =
    pick l "Overview" "Oversikt"


navSimulator : Locale -> String
navSimulator l =
    pick l "Simulator" "Simulator"


goToOverview : Locale -> String
goToOverview l =
    pick l "Go to Overview" "Gå til oversikten"


goToSimulator : Locale -> String
goToSimulator l =
    pick l "Go to Simulator" "Gå til simulatoren"


overviewTab : Locale -> String
overviewTab l =
    pick l "Overview" "Oversikt"


overviewLead : Locale -> String
overviewLead l =
    pick l "How Brygga Commerce is doing right now." "Hvordan det går med Brygga Commerce akkurat nå."


liveMark : Locale -> Bool -> String
liveMark l running =
    if running then
        pick l "Live" "Direkte"

    else
        pick l "Paused" "På pause"



-- range bar


rangeAria : Locale -> String
rangeAria l =
    pick l "Time range" "Tidsrom"


rangeLabel : Locale -> String
rangeLabel l =
    pick l "Range" "Periode"


compareLabel : Locale -> String
compareLabel l =
    pick l "Compare" "Sammenlign"


refreshLabel : Locale -> String
refreshLabel l =
    pick l "Refresh" "Oppdater"


presetName : Locale -> Preset -> String
presetName l preset =
    case preset of
        M15 ->
            pick l "15 m" "15 min"

        H1 ->
            "1 h"

        H6 ->
            "6 h"

        H24 ->
            "24 h"

        D7 ->
            "7 d"

        D30 ->
            "30 d"

        D90 ->
            "90 d"


compareName : Locale -> Compare -> String
compareName l compare =
    case compare of
        NoCompare ->
            pick l "Off" "Av"

        PreviousDay ->
            pick l "Previous day" "Forrige dag"

        PreviousWeek ->
            pick l "Previous week" "Forrige uke"


refreshName : Locale -> Refresh -> String
refreshName l refresh =
    case refresh of
        RefreshOff ->
            pick l "Off" "Av"

        Every10 ->
            "10 s"

        Every30 ->
            "30 s"

        Every60 ->
            pick l "1 min" "1 min"


customRange : Locale -> String
customRange l =
    pick l "Custom range" "Egendefinert periode"


fromLabel : Locale -> String
fromLabel l =
    pick l "From" "Fra"


toLabel : Locale -> String
toLabel l =
    pick l "To" "Til"


applyRange : Locale -> String
applyRange l =
    pick l "Show range" "Vis perioden"


{-| The sentence above the charts while a custom span is shown.
-}
customActive : Locale -> String -> String -> String
customActive l from to =
    pick l ("Showing " ++ from ++ " to " ++ to ++ ".") ("Viser " ++ from ++ " til " ++ to ++ ".")


incompleteRange : Locale -> String
incompleteRange l =
    pick l "Enter both a start and an end." "Fyll inn både start og slutt."


spanProblem : Locale -> SpanProblem -> String
spanProblem l problem =
    case problem of
        Backwards ->
            pick l "The end must be at least a minute after the start." "Slutten må komme minst ett minutt etter starten."

        TooLong ->
            pick l "The range is at most 90 days." "Perioden er høyst 90 dager."


pause : Locale -> String
pause l =
    pick l "Pause" "Pause"


resume : Locale -> String
resume l =
    pick l "Resume" "Fortsett"


pausedNote : Locale -> String
pausedNote l =
    pick l "Refresh is paused. The charts show what they showed when you paused." "Oppdateringen er satt på pause. Diagrammene viser det de viste da du satte på pause."


lastAnswer : Locale -> String -> String
lastAnswer l at =
    pick l ("Last answer from the server at " ++ at) ("Siste svar fra serveren kl. " ++ at)


previousSuffix : Locale -> String
previousSuffix l =
    pick l "previous" "forrige"



-- overview


tileIncidents : Locale -> String
tileIncidents l =
    pick l "Open incidents" "Åpne hendelser"


tileAlerts : Locale -> String
tileAlerts l =
    pick l "Firing alerts" "Varsler som utløses"


tileErrorRate : Locale -> String
tileErrorRate l =
    pick l "Platform error rate, last hour" "Feilrate for plattformen, siste time"


tileLatency : Locale -> String
tileLatency l =
    pick l "p95 latency, tier 1, last hour" "p95-latens, nivå 1, siste time"


matrixTitle : Locale -> String
matrixTitle l =
    pick l "Error rate per service, last 24 hours" "Feilrate per tjeneste, siste 24 timer"


matrixAria : Locale -> String
matrixAria l =
    pick l "Health matrix: error rate in percent, one row per service, worst first, one column per hour" "Helsematrise: feilrate i prosent, en rad per tjeneste, verst først, en kolonne per time"


signalRequests : Locale -> String
signalRequests l =
    pick l "Requests per minute" "Forespørsler per minutt"


signalErrorRate : Locale -> String
signalErrorRate l =
    pick l "Error rate (%)" "Feilrate (%)"


signalLatency : Locale -> String
signalLatency l =
    pick l "Latency p95 (ms) and deploys" "Latens p95 (ms) og utrullinger"


signalSaturation : Locale -> String
signalSaturation l =
    pick l "Saturation (%)" "Metning (%)"


recentChanges : Locale -> String
recentChanges l =
    pick l "Recent changes" "Siste endringer"


overviewDeploysAria : Locale -> String
overviewDeploysAria l =
    pick l "The last deploys" "De siste utrullingene"


followedByFault : Locale -> String
followedByFault l =
    pick l "followed by a fault" "fulgt av en feil"


noChanges : Locale -> String
noChanges l =
    pick l "No deploys yet." "Ingen utrullinger ennå."



-- simulator


simulatorTitle : Locale -> String
simulatorTitle l =
    pick l "Simulator" "Simulator"


simulatorLead : Locale -> String
simulatorLead l =
    pick l "Break the platform on purpose and watch what follows. Nothing leaves this machine." "Ødelegg plattformen med vilje og se hva som skjer. Ingenting forlater denne maskinen."


stateHeading : Locale -> String
stateHeading l =
    pick l "The simulated clock" "Den simulerte klokken"


simModeName : Locale -> String -> String
simModeName l mode =
    case mode of
        "frozen" ->
            pick l "Frozen: the clock moves only when you advance it" "Fryst: klokken går bare når du stiller den frem"

        "virtual" ->
            pick l "Fast: one minute passes every tick" "Rask: ett minutt går for hvert tikk"

        "real" ->
            pick l "Real time" "Sanntid"

        _ ->
            pick l "Off: no simulated activity" "Av: ingen simulert aktivitet"


stateLine : Locale -> String -> String
stateLine l time =
    pick l ("Platform time: " ++ time) ("Plattformens tid: " ++ time)


scenarioLabel : Locale -> String
scenarioLabel l =
    pick l "Scenario" "Scenario"


pickScenario : Locale -> String
pickScenario l =
    pick l "Pick a scenario" "Velg et scenario"


serviceLabel : Locale -> String
serviceLabel l =
    pick l "Service" "Tjeneste"


servicePlaceholder : Locale -> String
servicePlaceholder l =
    pick l "Pick a service" "Velg en tjeneste"


runScenario : Locale -> String
runScenario l =
    pick l "Run scenario" "Kjør scenario"


scenarioStarted : Locale -> String -> String
scenarioStarted l name =
    pick l ("Started: " ++ name) ("Startet: " ++ name)


stepClock : Locale -> String
stepClock l =
    pick l "Advance one minute" "Still klokken ett minutt frem"


steppedHint : Locale -> String
steppedHint l =
    pick l "The server was started with a frozen clock. Advance it to see what happens next." "Tjeneren er startet med fryst klokke. Still den frem for å se hva som skjer videre."


{-| What a fault does, from the server's code.
-}
faultKind : Locale -> String -> String
faultKind l code =
    case code of
        "errors" ->
            pick l "Errors" "Feil"

        "latency" ->
            pick l "Slow answers" "Trege svar"

        "saturation" ->
            pick l "Out of capacity" "Full kapasitet"

        "outage" ->
            pick l "Outage" "Nede"

        _ ->
            code


faultsHeading : Locale -> String
faultsHeading l =
    pick l "Active faults" "Aktive feil"


faultsEmpty : Locale -> String
faultsEmpty l =
    pick l "No faults are active. Run a scenario to start one." "Ingen feil er aktive. Kjør et scenario for å starte en."


endFault : Locale -> String
endFault l =
    pick l "End" "Avslutt"


faultEnded : Locale -> String
faultEnded l =
    pick l "The fault has ended." "Feilen er avsluttet."


waiting : Locale -> String
waiting l =
    pick l "waiting" "venter"


whenWaiting : Locale -> String -> String
whenWaiting l time =
    pick l ("starts " ++ time) ("starter " ++ time)


chainHeading : Locale -> String
chainHeading l =
    pick l "What happens next" "Hva skjer videre"


chainEmpty : Locale -> String
chainEmpty l =
    pick l "Run a scenario and the steps from deploy to page appear here." "Kjør et scenario, så vises stegene fra utrulling til varsling her."


happened : Locale -> String
happened l =
    pick l "Happened" "Har skjedd"


notYet : Locale -> String
notYet l =
    pick l "Not yet" "Ikke ennå"


chainStep : Locale -> String -> String
chainStep l key =
    case key of
        "deploy" ->
            pick l "Deploy recorded" "Utrulling registrert"

        "fault" ->
            pick l "Fault active" "Feil aktiv"

        "rulePending" ->
            pick l "Rule pending" "Regel under vurdering"

        "ruleFiring" ->
            pick l "Rule firing" "Regel utløst"

        "incident" ->
            pick l "Incident opened" "Hendelse opprettet"

        "page" ->
            pick l "Page sent" "Varsel sendt"

        _ ->
            key
