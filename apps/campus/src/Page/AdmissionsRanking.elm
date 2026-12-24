module Page.AdmissionsRanking exposing (rows, view)

{-| The other view of admissions (screen 35): everyone still in the running for one year level, best score
first, with a selection that can be offered a place together.
-}

import Api.Admissions as Data exposing (Application, Board)
import Context exposing (Context)
import Copy.Admissions as Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme


{-| Closed applications and enrolled ones are no longer compared; neither is a first inquiry.
-}
rows : Board -> List Application
rows board =
    board.stages
        |> List.filter (\s -> List.member s.stage [ "applied", "reviewing", "interview", "waitlisted", "offered", "accepted" ])
        |> List.concatMap .cards


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view :
    { toMsg : Table.Msg -> msg, onOpen : Int -> msg, onRetry : msg, onOffer : msg }
    -> Context
    -> Remote Board
    -> Table.State Int
    -> Html msg
view on context board state =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        col id label get attributes =
            Table.text (Table.columnId id) label get attributes

        decide =
            Context.can context "admissions.decide"
    in
    Table.view on.toMsg
        ([ Table.ariaLabel (text locale "Rangering" "Ranking")
         , Table.settings settings
         , Table.rowId Ids.int .id
         , Table.remote (Remote.map rows board)
         , Table.onRetry on.onRetry
         , Table.onRowClick (.id >> on.onOpen)
         , Table.searchable
         , Table.emptyState [ EmptyState.title (text locale "Ingen å rangere" "Nobody to rank"), EmptyState.description (text locale "Trinnet har ingen åpne søknader." "This year level has no open applications.") ]
         , Table.columns
            [ col "name" (text locale "Navn" "Name") Data.name [ Table.minWidth 180 ]
            , col "score"
                (text locale "Poeng" "Score")
                (.score >> Maybe.map String.fromInt >> Maybe.withDefault "–")
                [ Table.width 100, Table.alignRight, Table.sortMaybeNumber (.score >> Maybe.map toFloat) ]
            , col "stage"
                (text locale "Steg" "Stage")
                (.stage >> Copy.stageName locale)
                [ Table.width 140
                , Table.cell
                    (\a ->
                        Badge.view
                            [ Badge.tone
                                (if a.lapsed then
                                    Theme.Danger

                                 else if Data.placed a.stage then
                                    Theme.Success

                                 else
                                    Theme.Neutral
                                )
                            , Badge.settings settings
                            ]
                            (if a.lapsed then
                                text locale "Utløpt tilbud" "Offer has run out"

                             else
                                Copy.stageName locale a.stage
                            )
                    )
                ]
            , col "documents" (text locale "Dokumenter" "Documents") (\a -> String.fromInt a.documents ++ "/5") [ Table.width 130, Table.sortNumber (.documents >> toFloat) ]
            , col "sibling" (text locale "Søsken" "Sibling") .sibling [ Table.minWidth 140 ]
            , col "source" (text locale "Kom fra" "Came from") (.source >> Copy.sourceName locale) [ Table.width 130 ]
            , col "school" (text locale "Nåværende skole" "Current school") .currentSchool [ Table.minWidth 180 ]
            ]
         ]
            ++ (if decide then
                    [ Table.selectable
                    , Table.bulkActions
                        [ Button.view [ Button.small, Button.id "ranking-offer", Button.onClick on.onOffer, Button.settings settings ] (text locale "Tilby plass" "Offer a place") ]
                    ]

                else
                    []
               )
        )
        state
