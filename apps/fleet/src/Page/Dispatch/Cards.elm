module Page.Dispatch.Cards exposing (orderContent, routeContent, summary)

{-| What a card of the dispatch board shows: a route (board A), an order (board B) and the
route's summary in the drawer.
-}

import Api
import Api.Board as Board
import Context exposing (Context)
import Copy
import Copy.Dispatch as Words
import Copy.Routes as RouteWords
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.ContextMenu as ContextMenu
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Progress as Progress
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


{-| The card of a route: driver and plate, stops done, pace, load and the late-risk badge. A
right click (or the context menu key) opens the board's menu for the route.
-}
routeContent : Context -> (ContextMenu.Msg Int -> msg) -> ContextMenu.State Int -> Board.Route -> Html msg
routeContent ctx toMsg menu route =
    let
        word =
            Words.word ctx.locale

        risky =
            route.lateStops > 0 || route.lateMin > 0 || route.hardViolations > 0
    in
    ContextMenu.area toMsg
        menu
        { id = "dispatch-card-" ++ String.fromInt route.id, target = route.id }
        [ Layout.stack [ Layout.gap 1 ]
            [ Text.caption (Maybe.withDefault (word "noDriver") route.driverName ++ " · " ++ Maybe.withDefault (word "noVehicle") route.plate)
            , Text.caption (Words.stopsText ctx.locale route.stopsDone route.stopsTotal ++ paceSuffix ctx route)
            , Progress.view
                [ Progress.label (word "load")
                , Progress.value (toFloat (min 100 route.loadPct))
                , Progress.tone (loadTone route.loadPct)
                , Progress.valueText (String.fromInt route.loadPct ++ " %")
                , Progress.settings ctx.settings
                ]
            , if risky then
                Layout.row [ Layout.gap 1, Layout.wrap ]
                    (Badge.status Theme.Warning (word "lateRisk")
                        :: (if route.hardViolations > 0 then
                                [ Badge.status Theme.Danger (word "violations" ++ " " ++ String.fromInt route.hardViolations) ]

                            else
                                []
                           )
                    )

              else
                Html.text ""
            ]
        ]


paceSuffix : Context -> Board.Route -> String
paceSuffix ctx route =
    case Words.paceText ctx.locale route.lateMin route.slackMin of
        "" ->
            ""

        text ->
            " · " ++ text


loadTone : Int -> Theme.Tone
loadTone pct =
    if pct > 100 then
        Theme.Danger

    else if pct > 90 then
        Theme.Warning

    else
        Theme.Primary


{-| The card of an order on board B.
-}
orderContent : Context -> Api.Order -> Html msg
orderContent ctx order =
    Layout.stack [ Layout.gap 1 ]
        [ Text.caption (order.customer ++ " · " ++ order.city)
        , Text.caption (Ui.windowMinutes order.windowFromMin order.windowToMin ++ " · " ++ Ui.weight ctx.settings order.weightG)
        , if order.priority == "normal" then
            Html.text ""

          else
            Badge.status (priorityTone order.priority) (Copy.priority ctx.locale order.priority)
        ]


priorityTone : String -> Theme.Tone
priorityTone priority =
    case priority of
        "critical" ->
            Theme.Danger

        "express" ->
            Theme.Warning

        _ ->
            Theme.Neutral


{-| The facts of a route in the drawer.
-}
summary : Context -> Board.Route -> Html msg
summary ctx route =
    let
        word =
            Words.word ctx.locale
    in
    DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
        [ DescriptionList.text (word "status") (RouteWords.statusName ctx.locale route.status)
        , DescriptionList.text (word "driver") (Maybe.withDefault (word "noDriver") route.driverName)
        , DescriptionList.text (word "vehicle") (Maybe.withDefault (word "noVehicle") route.plate)
        , DescriptionList.text (word "stops") (Words.stopsText ctx.locale route.stopsDone route.stopsTotal)
        , DescriptionList.text (word "load") (String.fromInt route.loadPct ++ " %")
        , DescriptionList.text (word "late") (String.fromInt route.lateMin ++ " min · " ++ String.fromInt route.lateStops)
        , DescriptionList.text (word "slack") (Maybe.map (\m -> String.fromInt m ++ " min") route.slackMin |> Maybe.withDefault "-")
        , DescriptionList.text (word "shift") (shiftText ctx route.shiftStatus)
        ]


shiftText : Context -> Maybe String -> String
shiftText ctx shift =
    case shift of
        Just "confirmed" ->
            Words.word ctx.locale "confirmed"

        Just _ ->
            Words.word ctx.locale "planned"

        Nothing ->
            Words.word ctx.locale "noShift"
