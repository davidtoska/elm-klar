module Copy.Delivery exposing
    ( bin
    , boardLabel
    , column
    , date
    , dateHint
    , delivery
    , heldBadge
    , intro
    , lines
    , moved
    , nextOnly
    , nothingOnBoard
    , nothingToPick
    , pickList
    , pickListLabel
    , printNote
    , product
    , quantity
    , site
    , title
    , toPick
    )

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


title : Locale -> String
title locale =
    pick locale "Delivery board" "Leveringstavle"


intro : Locale -> String
intro locale =
    pick locale "One card per delivery: order, site and day. Use Move to on a card to start picking, pack, dispatch or deliver every line of it at once." "Ett kort per leveranse: ordre, sted og dag. Bruk Flytt til på et kort for å starte plukking, pakke, sende eller levere alle linjene samtidig."


boardLabel : Locale -> String
boardLabel locale =
    pick locale "Deliveries by state" "Leveranser etter status"


date : Locale -> String
date locale =
    pick locale "Day" "Dag"


dateHint : Locale -> String
dateHint locale =
    pick locale "YYYY-MM-DD, then Enter" "ÅÅÅÅ-MM-DD, deretter Enter"


column : Locale -> String -> String
column locale name =
    case name of
        "planned" ->
            pick locale "Planned" "Planlagt"

        "picking" ->
            pick locale "Picking" "Plukking"

        "packed" ->
            pick locale "Packed" "Pakket"

        "dispatched" ->
            pick locale "Dispatched" "Sendt"

        "delivered" ->
            pick locale "Delivered" "Levert"

        other ->
            other


delivery : Locale -> String
delivery locale =
    pick locale "Delivery" "Leveranse"


lines : Locale -> Int -> Int -> String
lines locale n units =
    String.fromInt n ++ pick locale " lines, " " linjer, " ++ String.fromInt units ++ pick locale " units" " enheter"


heldBadge : Locale -> String
heldBadge locale =
    pick locale "On hold" "Sperret"


nextOnly : Locale -> String
nextOnly locale =
    pick locale "A delivery moves one step at a time, to the next column." "En leveranse flyttes ett steg om gangen, til neste kolonne."


moved : Locale -> String -> String -> String
moved locale number target =
    pick locale ("Delivery " ++ number ++ " is now " ++ String.toLower (column locale target) ++ ".") ("Leveranse " ++ number ++ " er nå " ++ String.toLower (column locale target) ++ ".")


nothingOnBoard : Locale -> String
nothingOnBoard locale =
    pick locale "No deliveries on this day" "Ingen leveranser denne dagen"


pickList : Locale -> String
pickList locale =
    pick locale "Pick list" "Plukkliste"


pickListLabel : Locale -> String
pickListLabel locale =
    pick locale "Pick lines in bin order" "Plukklinjer i hyllerekkefølge"


nothingToPick : Locale -> String
nothingToPick locale =
    pick locale "Nothing to pick on this day" "Ingenting å plukke denne dagen"


bin : Locale -> String
bin locale =
    pick locale "Bin" "Hylle"


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


site : Locale -> String
site locale =
    pick locale "Site" "Sted"


quantity : Locale -> String
quantity locale =
    pick locale "Batch" "Parti"


toPick : Locale -> String
toPick locale =
    pick locale "To pick" "Å plukke"


printNote : Locale -> String
printNote locale =
    pick locale "Print delivery note" "Skriv ut følgeseddel"
