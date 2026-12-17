module Copy.Reports exposing (failureReason, lateReason, targetCaption, weekdays, word)

{-| The texts of the two reports (screens 25 and 26), in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "onTimeTitle" ->
            pick locale "Punktlighet" "On-time delivery"

        "onTimeSubtitle" ->
            pick locale "Stopp med leveringsvindu som kom fram i vinduet, i en periode." "Stops with a delivery window that arrived inside it, over a period."

        "failuresTitle" ->
            pick locale "Mislykkede leveringer" "Failed deliveries"

        "failuresSubtitle" ->
            pick locale "Hvor ofte første forsøk går galt, og hvorfor." "How often the first attempt goes wrong, and why."

        "period" ->
            pick locale "Periode" "Period"

        "depot" ->
            pick locale "Depot" "Depot"

        "allDepots" ->
            pick locale "Alle depoter" "All depots"

        "groupBy" ->
            pick locale "Grupper etter" "Group by"

        "day" ->
            pick locale "Dag" "Day"

        "week" ->
            pick locale "Uke" "Week"

        "month" ->
            pick locale "Måned" "Month"

        "customer" ->
            pick locale "Kunde" "Customer"

        "driver" ->
            pick locale "Sjåfør" "Driver"

        "area" ->
            pick locale "Område" "Area"

        "last30" ->
            pick locale "Siste 30 dager" "Last 30 days"

        "quarter" ->
            pick locale "Dette kvartalet" "This quarter"

        "year" ->
            pick locale "Dette året" "This year"

        "rate" ->
            pick locale "Punktlighet" "On-time rate"

        "windowed" ->
            pick locale "Stopp med vindu" "Stops with a window"

        "onTime" ->
            pick locale "I tide" "On time"

        "late" ->
            pick locale "Forsinket" "Late"

        "lateMin" ->
            pick locale "Minutter forsinket" "Late minutes"

        "target" ->
            pick locale "Mål" "Target"

        "trend" ->
            pick locale "Punktlighet per gruppe" "On-time rate by group"

        "tableOnTime" ->
            pick locale "Punktlighet etter gruppe" "On-time by group"

        "lateReasons" ->
            pick locale "Forsinkelser etter årsak (minutter)" "Late minutes by reason"

        "reason" ->
            pick locale "Årsak" "Reason"

        "minutes" ->
            pick locale "Minutter" "Minutes"

        "count" ->
            pick locale "Antall" "Count"

        "group" ->
            pick locale "Gruppe" "Group"

        "firstAttempt" ->
            pick locale "Levert første forsøk" "First-attempt rate"

        "failureRate" ->
            pick locale "Feilrate" "Failure rate"

        "delivered" ->
            pick locale "Levert" "Delivered"

        "failed" ->
            pick locale "Feilet" "Failed"

        "firstOk" ->
            pick locale "Første forsøk" "On first attempt"

        "attemptsPerDelivered" ->
            pick locale "Forsøk per levert" "Attempts per delivered"

        "byReason" ->
            pick locale "Feil etter årsak" "Failures by reason"

        "heat" ->
            pick locale "Feilrate etter område og ukedag (trykk for ordrene)" "Failure rate by area and weekday (select for the orders)"

        "tableFailures" ->
            pick locale "Leveringer etter gruppe" "Deliveries by group"

        "export" ->
            pick locale "Last ned CSV" "Download CSV"

        "noData" ->
            pick locale "Ingen stopp i perioden." "No stops in the period."

        "total" ->
            pick locale "Sum" "Total"

        "periodProblem" ->
            pick locale "Perioden er høyst 750 dager." "The period is at most 750 days."

        "refresh" ->
            pick locale "Last på nytt" "Reload"

        _ ->
            key


targetCaption : Locale -> Int -> String
targetCaption locale percent =
    pick locale ("Mål " ++ String.fromInt percent ++ " %") ("Target " ++ String.fromInt percent ++ "%")


lateReason : Locale -> String -> String
lateReason locale reason =
    case reason of
        "traffic" ->
            pick locale "Trafikk" "Traffic"

        "previousStop" ->
            pick locale "Forrige stopp" "Previous stop"

        "loading" ->
            pick locale "Lasting" "Loading"

        "weather" ->
            pick locale "Vær" "Weather"

        _ ->
            pick locale "Annet" "Other"


failureReason : Locale -> String -> String
failureReason locale reason =
    case reason of
        "nobodyHome" ->
            pick locale "Ingen hjemme" "Nobody home"

        "refused" ->
            pick locale "Nektet mottak" "Refused"

        "wrongAddress" ->
            pick locale "Feil adresse" "Wrong address"

        "damaged" ->
            pick locale "Skadet" "Damaged"

        "noAccess" ->
            pick locale "Ingen adgang" "No access"

        _ ->
            pick locale "Annet" "Other"


weekdays : Locale -> List String
weekdays locale =
    [ pick locale "Man" "Mon"
    , pick locale "Tir" "Tue"
    , pick locale "Ons" "Wed"
    , pick locale "Tor" "Thu"
    , pick locale "Fre" "Fri"
    , pick locale "Lør" "Sat"
    ]
