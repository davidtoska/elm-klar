module Copy.Requests exposing
    ( close
    , colDuration
    , colIp
    , colKey
    , colPath
    , colStatus
    , colTime
    , detailTitle
    , emptyText
    , emptyTitle
    , explain
    , filterLabel
    , filterStatus
    , intro
    , jsonLabel
    , keyLink
    , lastSevenDays
    , perDayLabel
    , requestsOf
    , searchPlaceholder
    , statusClass
    , tableLabel
    , title
    )

{-| The texts of the request log, the key drawer's chart and the overview's count.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


title : Locale -> String
title locale =
    pick locale "API-kall" "API requests"


intro : Locale -> String
intro locale =
    pick locale "Hva nøklene dine har gjort de siste sju dagene." "What your keys did in the last seven days."


tableLabel : Locale -> String
tableLabel locale =
    pick locale "API-kall" "API requests"


filterLabel : Locale -> String
filterLabel locale =
    pick locale "Filtrer API-kall" "Filter API requests"


filterStatus : Locale -> String
filterStatus locale =
    pick locale "Svar" "Response"


statusClass : Locale -> String -> String
statusClass locale value =
    case value of
        "2xx" ->
            pick locale "Vellykket (2xx)" "Succeeded (2xx)"

        "4xx" ->
            pick locale "Avvist (4xx)" "Refused (4xx)"

        _ ->
            pick locale "Feil hos oss (5xx)" "Server error (5xx)"


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    pick locale "Søk i sti, nøkkel, adresse eller kode" "Search path, key, address or code"


colTime : Locale -> String
colTime locale =
    pick locale "Tid" "Time"


colKey : Locale -> String
colKey locale =
    pick locale "Nøkkel" "Key"


colPath : Locale -> String
colPath locale =
    pick locale "Kall" "Request"


colStatus : Locale -> String
colStatus locale =
    pick locale "Svar" "Status"


colDuration : Locale -> String
colDuration locale =
    pick locale "Varighet (ms)" "Duration (ms)"


colIp : Locale -> String
colIp locale =
    pick locale "Adresse" "Address"


emptyTitle : Locale -> String
emptyTitle locale =
    pick locale "Ingen API-kall" "No API requests"


emptyText : Locale -> String
emptyText locale =
    pick locale "Ingen kall passer, eller ingen nøkkel har vært brukt de siste sju dagene." "Nothing matches, or no key was used in the last seven days."


detailTitle : Locale -> String
detailTitle locale =
    pick locale "API-kall" "API request"


jsonLabel : Locale -> String
jsonLabel locale =
    pick locale "Kall og svar" "Request and response"


close : Locale -> String
close locale =
    pick locale "Lukk" "Close"


{-| What a refusal means, in one sentence the customer can act on. Empty for a call that was served.
-}
explain : Locale -> String -> String
explain locale code =
    case code of
        "" ->
            pick locale "Kallet ble besvart." "The call was served."

        "keyRevoked" ->
            pick locale "Nøkkelen er trukket tilbake, eller overlappingen etter rotering er over. Bruk en aktiv nøkkel." "The key was revoked, or its overlap after a rotation has ended. Use an active key."

        "keyExpired" ->
            pick locale "Nøkkelen har utløpt. Lag en ny nøkkel." "The key has expired. Create a new key."

        "ipNotAllowed" ->
            pick locale "Adressen står ikke på nøkkelens tillatelsesliste. Legg den til, eller kall fra en tillatt adresse." "The address is not on the key's allow-list. Add it, or call from an allowed address."

        "tenantSuspended" ->
            pick locale "Organisasjonen er suspendert, så ingen nøkler virker." "The organisation is suspended, so no key works."

        "quotaExceeded" ->
            pick locale "Planens faste grense er nådd." "The plan's hard limit is reached."

        "insufficientScope" ->
            pick locale "Nøkkelen har ikke omfanget kallet krever. Lag en nøkkel med riktig omfang." "The key does not have the scope the call needs. Create a key with the right scope."

        "notFound" ->
            pick locale "Ruten finnes ikke." "No such route."

        _ ->
            code


keyLink : Locale -> String
keyLink locale =
    pick locale "Se kallene til denne nøkkelen" "See this key's requests"


perDayLabel : Locale -> String
perDayLabel locale =
    pick locale "Kall per dag, siste sju dager" "Requests per day, last seven days"


requestsOf : Locale -> Int -> String
requestsOf locale n =
    String.fromInt n ++ pick locale " kall" " requests"


lastSevenDays : Locale -> String
lastSevenDays locale =
    pick locale "API-kall, siste 7 dager" "API requests, last 7 days"
