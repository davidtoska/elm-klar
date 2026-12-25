module Copy.Logs exposing
    ( cappedAlert
    , columnHost
    , columnLevel
    , columnMessage
    , columnService
    , columnTime
    , contextEmpty
    , contextTab
    , detailAria
    , eventTab
    , excludeHost
    , exportCsv
    , filterDuration
    , filterHost
    , filterLevel
    , filterService
    , filterService_
    , filterStatus
    , filterTrace
    , histogramAria
    , histogramErrors
    , histogramLines
    , histogramScanned
    , keyExclude
    , keyFilter
    , keyGroup
    , keyPause
    , keyQuery
    , keyRange
    , logsAria
    , logsLead
    , logsTitle
    , navLogs
    , notSearched
    , notSearchedHint
    , queryHelpBody
    , queryHelpTitle
    , queryProblem
    , searchPlaceholder
    , showContext
    )

{-| The texts of the log explorer (screen 7), in both languages. One function per text (COMMON 1.13).
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


navLogs : Locale -> String
navLogs l =
    pick l "Logs" "Logger"


logsTitle : Locale -> String
logsTitle l =
    pick l "Log explorer" "Loggutforsker"


logsLead : Locale -> String
logsLead l =
    pick l "Search the lines of every service in the range above." "Søk i linjene til alle tjenester i perioden over."


logsAria : Locale -> String
logsAria l =
    pick l "Log lines" "Loggliner"


searchPlaceholder : Locale -> String
searchPlaceholder l =
    pick l "Search, for example: timeout level:error" "Søk, for eksempel: timeout level:error"


columnTime : Locale -> String
columnTime l =
    pick l "Time" "Tid"


columnLevel : Locale -> String
columnLevel l =
    pick l "Level" "Nivå"


columnService : Locale -> String
columnService l =
    pick l "Service" "Tjeneste"


columnHost : Locale -> String
columnHost l =
    pick l "Host" "Vert"


columnMessage : Locale -> String
columnMessage l =
    pick l "Message" "Melding"


filterService : Locale -> String
filterService l =
    pick l "Service" "Tjeneste"


filterService_ : Locale -> String -> String
filterService_ l name =
    pick l ("Filter for service " ++ name) ("Filtrer på tjenesten " ++ name)


filterLevel : Locale -> String
filterLevel l =
    pick l "Level" "Nivå"


filterHost : Locale -> String
filterHost l =
    pick l "Host" "Vert"


filterStatus : Locale -> String
filterStatus l =
    pick l "HTTP status" "HTTP-status"


filterDuration : Locale -> String
filterDuration l =
    pick l "Duration (ms)" "Varighet (ms)"


filterTrace : Locale -> String
filterTrace l =
    pick l "Trace" "Sporing"


excludeHost : Locale -> String -> String
excludeHost l name =
    pick l ("Exclude host " ++ name) ("Utelat verten " ++ name)


keyGroup : Locale -> String
keyGroup l =
    pick l "Log explorer" "Loggutforsker"


keyQuery : Locale -> String
keyQuery l =
    pick l "Focus the query" "Gå til søket"


keyRange : Locale -> String
keyRange l =
    pick l "Choose the time range" "Velg tidsrom"


keyPause : Locale -> String
keyPause l =
    pick l "Pause or resume refresh" "Sett oppdatering på pause eller fortsett"


keyFilter : Locale -> String
keyFilter l =
    pick l "Filter for the open line's service" "Filtrer på tjenesten til den åpne linjen"


keyExclude : Locale -> String
keyExclude l =
    pick l "Exclude the open line's host" "Utelat verten til den åpne linjen"


showContext : Locale -> String
showContext l =
    pick l "Show context" "Vis kontekst"


exportCsv : Locale -> String
exportCsv l =
    pick l "Export CSV" "Eksporter CSV"


eventTab : Locale -> String
eventTab l =
    pick l "Event" "Hendelse"


contextTab : Locale -> String
contextTab l =
    pick l "Context" "Kontekst"


detailAria : Locale -> String
detailAria l =
    pick l "Line details" "Detaljer for linjen"


contextEmpty : Locale -> String
contextEmpty l =
    pick l "No other lines on this host." "Ingen andre linjer på denne verten."


histogramAria : Locale -> String
histogramAria l =
    pick l "Lines over time" "Linjer over tid"


histogramLines : Locale -> String
histogramLines l =
    pick l "Other lines" "Andre linjer"


histogramErrors : Locale -> String
histogramErrors l =
    pick l "Errors" "Feil"


histogramScanned : Locale -> String
histogramScanned l =
    pick l "The chart counts only the lines that were searched." "Diagrammet teller bare linjene som ble søkt i."


cappedAlert : Locale -> Int -> String
cappedAlert l n =
    let
        count =
            String.fromInt n |> String.reverse |> chunks |> String.join " " |> String.reverse
    in
    pick l
        ("Searched the newest " ++ count ++ " lines of the range. Narrow the range for an exact count.")
        ("Søkte i de nyeste " ++ count ++ " linjene i perioden. Snevre inn perioden for et nøyaktig tall.")


chunks : String -> List String
chunks s =
    if String.length s <= 3 then
        [ s ]

    else
        String.left 3 s :: chunks (String.dropLeft 3 s)


notSearched : Locale -> String
notSearched l =
    pick l "Nothing was searched" "Det ble ikke søkt"


notSearchedHint : Locale -> String
notSearchedHint l =
    pick l "Change the search, and the lines come here." "Endre søket, så kommer linjene her."


queryProblem : Locale -> String
queryProblem l =
    pick l "The search was not understood" "Søket ble ikke forstått"


queryHelpTitle : Locale -> String
queryHelpTitle l =
    pick l "Search syntax" "Søkesyntaks"


queryHelpBody : Locale -> List String
queryHelpBody l =
    [ pick l "key:value narrows by service, level, host, status or trace, for example level:error." "key:value snevrer inn på service, level, host, status eller trace, for eksempel level:error."
    , pick l "A leading minus negates: -host:payments-1." "Et minustegn foran snur det: -host:payments-1."
    , pick l "Quotes keep a phrase together: \"connection reset\"." "Anførselstegn holder en frase samlet: \"connection reset\"."
    , pick l "Any other word must appear in the message." "Alle andre ord må stå i meldingen."
    ]
