module Copy.LogDetail exposing (deltaText, exclude, facetCapped, facetName, fieldName, fieldsTab, firstError, moreValues, noTrace, noValues, only, pickLine, traceCount, traceEmpty, traceTab, valuesLead, valuesTab, viewsLabel)

{-| The words of the pane beside the log lines (slice X6): the commonest values, the lines of one trace, and the
fields of a line.
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


valuesTab : Locale -> String
valuesTab l =
    pick l "Values" "Verdier"


traceTab : Locale -> String
traceTab l =
    pick l "Correlated" "Samme sporing"


fieldsTab : Locale -> String
fieldsTab l =
    pick l "Fields" "Felter"


valuesLead : Locale -> String
valuesLead l =
    pick l "The most common values among the lines you see. Press one to keep only those lines, or the minus to leave them out." "De vanligste verdiene blant linjene du ser. Trykk på en for å beholde bare de linjene, eller på minus for å utelate dem."


facetCapped : Locale -> String
facetCapped l =
    pick l "Counted over the newest lines only." "Talt bare over de nyeste linjene."


noValues : Locale -> String
noValues l =
    pick l "No values in these lines." "Ingen verdier i disse linjene."


moreValues : Locale -> Int -> String
moreValues l n =
    if n == 1 then
        pick l "and 1 more value" "og 1 verdi til"

    else
        pick l ("and " ++ String.fromInt n ++ " more values") ("og " ++ String.fromInt n ++ " verdier til")


facetName : Locale -> String -> String
facetName =
    fieldName


fieldName : Locale -> String -> String
fieldName l field =
    case field of
        "time" ->
            pick l "Time" "Tid"

        "level" ->
            pick l "Level" "Nivå"

        "service" ->
            pick l "Service" "Tjeneste"

        "host" ->
            pick l "Host" "Vert"

        "region" ->
            pick l "Region" "Region"

        "zone" ->
            pick l "Zone" "Sone"

        "status" ->
            pick l "HTTP status" "HTTP-status"

        "duration" ->
            pick l "Duration" "Varighet"

        "trace" ->
            pick l "Trace" "Sporing"

        "message" ->
            pick l "Message" "Melding"

        "deploy" ->
            pick l "Version in force" "Versjon i drift"

        other ->
            other


only : Locale -> String -> String -> String
only l name value =
    pick l ("Only " ++ name ++ " " ++ value) ("Bare " ++ name ++ " " ++ value)


exclude : Locale -> String -> String -> String
exclude l name value =
    pick l ("Leave out " ++ name ++ " " ++ value) ("Utelat " ++ name ++ " " ++ value)


noTrace : Locale -> String
noTrace l =
    pick l "This line belongs to no trace: only lines of a request do." "Denne linjen hører ikke til noen sporing: det gjør bare linjer fra en forespørsel."


traceEmpty : Locale -> String
traceEmpty l =
    pick l "The lines of this trace are no longer kept." "Linjene i denne sporingen er ikke lenger lagret."


traceCount : Locale -> Int -> Int -> String
traceCount l lines services =
    pick l
        (String.fromInt lines ++ " lines from " ++ String.fromInt services ++ " services, oldest first. The time is counted from the first line.")
        (String.fromInt lines ++ " linjer fra " ++ String.fromInt services ++ " tjenester, eldste først. Tiden er regnet fra den første linjen.")


deltaText : Locale -> Int -> String
deltaText l ms =
    "+" ++ Format.int l ms ++ " ms"


firstError : Locale -> String
firstError l =
    pick l "First error" "Første feil"


pickLine : Locale -> String
pickLine l =
    pick l "Pick a line to see more about it." "Velg en linje for å se mer om den."


viewsLabel : Locale -> String
viewsLabel l =
    pick l "Saved views" "Lagrede visninger"
