module Copy.Bulk exposing
    ( actionLabel
    , chipCustomer
    , chipFailedOn
    , chipFailedOnRemove
    , chipRemove
    , confirmLabel
    , consequences
    , dismiss
    , message
    , priorityLabel
    , reason
    , resultSummary
    , skippedLine
    , title
    , viewsFailed
    , viewsLabel
    )

{-| The texts of the saved views, the bulk actions of the orders list and the chip that says the
list is narrowed to one customer.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)
import Page.Orders.Action exposing (Action(..))


actionLabel : Locale -> Action -> String
actionLabel locale action =
    case action of
        SetDueOn ->
            pick locale "Sett leveringsdato" "Set due date"

        SetPriority ->
            pick locale "Sett prioritet" "Set priority"

        Hold ->
            pick locale "Sett på vent" "Put on hold"

        Cancel ->
            pick locale "Kanseller" "Cancel orders"


title : Locale -> Action -> String
title locale action =
    actionLabel locale action


message : Locale -> Action -> Int -> String
message locale action count =
    let
        orders =
            Copy.count locale count "ordre" "ordrer" "order" "orders"
    in
    case action of
        SetDueOn ->
            pick locale ("Sett ny leveringsdato på " ++ orders ++ "?") ("Set a new due date on " ++ orders ++ "?")

        SetPriority ->
            pick locale ("Sett ny prioritet på " ++ orders ++ "?") ("Set a new priority on " ++ orders ++ "?")

        Hold ->
            pick locale ("Sette " ++ orders ++ " på vent?") ("Put " ++ orders ++ " on hold?")

        Cancel ->
            pick locale ("Kansellere " ++ orders ++ "?") ("Cancel " ++ orders ++ "?")


consequences : Locale -> Action -> Int -> List String
consequences locale action _ =
    List.concat
        [ case action of
            SetDueOn ->
                [ pick locale "Planlagte ordrer på en rute beholder datoen sin og vises som hoppet over." "Planned orders on a route keep their date and are listed as skipped." ]

            SetPriority ->
                [ pick locale "Ordrer som er levert, feilet eller kansellert hoppes over." "Orders that are delivered, failed or cancelled are skipped." ]

            Hold ->
                [ pick locale "Planlagte ordrer tas av ruten sin." "Planned orders leave their route." ]

            Cancel ->
                [ pick locale "Planlagte ordrer tas av ruten sin." "Planned orders leave their route."
                , pick locale "Dette kan ikke angres." "This cannot be undone."
                ]
        ]


confirmLabel : Locale -> Action -> String
confirmLabel locale action =
    actionLabel locale action


priorityLabel : Locale -> String
priorityLabel locale =
    pick locale "Ny prioritet" "New priority"


resultSummary : Locale -> Action -> Int -> Int -> String
resultSummary locale action changed skipped =
    actionLabel locale action
        ++ ": "
        ++ pick locale (String.fromInt changed ++ " endret, " ++ String.fromInt skipped ++ " hoppet over") (String.fromInt changed ++ " changed, " ++ String.fromInt skipped ++ " skipped")


skippedLine : Locale -> String -> String -> String
skippedLine locale number why =
    number ++ ": " ++ reason locale why


reason : Locale -> String -> String
reason locale code =
    case code of
        "plannedOnRoute" ->
            pick locale "planlagt på en rute" "planned on a route"

        "wrongState" ->
            pick locale "feil status for denne handlingen" "wrong status for this action"

        "otherDepot" ->
            pick locale "tilhører et annet depot" "belongs to another depot"

        "notFound" ->
            pick locale "finnes ikke" "not found"

        _ ->
            pick locale "kunne ikke endres" "could not be changed"


dismiss : Locale -> String
dismiss locale =
    pick locale "Lukk" "Dismiss"


chipCustomer : Locale -> String -> String
chipCustomer locale name =
    pick locale ("Kunde: " ++ name) ("Customer: " ++ name)


{-| The orders behind a cell of the failure report: the area (empty until the list has answered), the
weekday from Monday and the period.
-}
chipFailedOn : Locale -> { area : String, weekday : Int, from : String, to : String } -> String
chipFailedOn locale cell =
    let
        day =
            List.drop cell.weekday
                [ pick locale "mandager" "Mondays"
                , pick locale "tirsdager" "Tuesdays"
                , pick locale "onsdager" "Wednesdays"
                , pick locale "torsdager" "Thursdays"
                , pick locale "fredager" "Fridays"
                , pick locale "lørdager" "Saturdays"
                , pick locale "søndager" "Sundays"
                ]
                |> List.head
                |> Maybe.withDefault ""

        place =
            if String.isEmpty cell.area then
                ""

            else
                pick locale " i " " in " ++ cell.area
    in
    pick locale "Mislykket forsøk" "Failed attempt" ++ place ++ pick locale " på " " on " ++ day ++ ", " ++ cell.from ++ " - " ++ cell.to


chipFailedOnRemove : Locale -> String
chipFailedOnRemove locale =
    pick locale "Fjern filteret på mislykkede forsøk" "Remove the filter on failed attempts"


chipRemove : Locale -> String
chipRemove locale =
    pick locale "Fjern kundefilter" "Remove customer filter"


viewsLabel : Locale -> String
viewsLabel locale =
    pick locale "Visninger" "Views"


viewsFailed : Locale -> String
viewsFailed locale =
    pick locale "Visningene kunne ikke lagres eller hentes." "The views could not be saved or loaded."
