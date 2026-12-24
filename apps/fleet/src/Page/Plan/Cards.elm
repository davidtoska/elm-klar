module Page.Plan.Cards exposing (Left, Made, Outcome(..), Skipped, card, minutesChart, outcomeBuilt, outcomePublished, outcomeView)

{-| The route card and the result panel of the day plan (screen 10).
-}

import Api.Routes as Routes
import Context exposing (Context)
import Copy.Plan as Words
import Copy.Routes as RouteWords
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Layout as Layout
import Klar.Progress as Progress
import Klar.Text as Text
import Klar.Theme as Theme
import Time
import Ui


type alias Made =
    { code : String, plate : String, driver : String, stops : Int, hard : Int, late : Int }


type alias Left =
    { number : String, customer : String, reason : String }


type alias Skipped =
    { code : String, reason : String }


type Outcome
    = Built (List Made) (List Left)
    | Published (List String) (List Skipped)


outcomeBuilt : D.Decoder Outcome
outcomeBuilt =
    D.map2 Built
        (D.field "routes" (D.list madeDecoder))
        (D.field "unplanned" (D.list (D.map3 Left (D.field "number" D.string) (D.field "customer" D.string) (D.field "reason" D.string))))


madeDecoder : D.Decoder Made
madeDecoder =
    D.map6 Made
        (D.field "code" D.string)
        (D.field "plate" D.string)
        (D.field "driver" D.string)
        (D.field "stops" D.int)
        (D.field "hardViolations" D.int)
        (D.field "lateStops" D.int)


outcomePublished : D.Decoder Outcome
outcomePublished =
    D.map2 Published
        (D.field "published" (D.list D.string))
        (D.field "skipped" (D.list (D.map2 Skipped (D.field "code" D.string) (D.field "reason" D.string))))


card : Context -> Bool -> (Int -> msg) -> Routes.Row -> Html msg
card ctx mine onMove route =
    let
        word =
            Words.word ctx.locale

        bar label peak cap unit =
            case cap of
                Just c ->
                    if c > 0 then
                        Progress.view
                            [ Progress.label label
                            , Progress.value (min 100 (100 * toFloat peak / toFloat c))
                            , Progress.tone (loadTone peak c)
                            , Progress.valueText (String.fromInt (peak // unit) ++ " / " ++ String.fromInt (c // unit))
                            , Progress.settings ctx.settings
                            ]

                    else
                        Html.text ""

                Nothing ->
                    Html.text ""
    in
    Card.view
        [ Card.title route.code
        , Card.headingLevel 3
        , Card.subtitle (Maybe.withDefault (word "noDriver") route.driverName ++ " · " ++ Maybe.withDefault "" route.plate)
        , Card.id ("plan-card-" ++ route.code)
        ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Layout.row [ Layout.gap 2, Layout.wrap ]
                (Badge.status (Ui.routeTone route.status) (RouteWords.statusName ctx.locale route.status)
                    :: Badge.status Theme.Neutral (String.fromInt route.stopsTotal ++ " " ++ word "stops")
                    :: (if route.hardViolations > 0 then
                            [ Badge.status Theme.Danger (String.fromInt route.hardViolations ++ " " ++ word "violations") ]

                        else
                            []
                       )
                    ++ (if route.lateStops > 0 then
                            [ Badge.status Theme.Warning (String.fromInt route.lateStops ++ " " ++ word "late") ]

                        else
                            []
                       )
                )
            , bar (word "weight") route.peakG route.capacityG 1000
            , bar (word "volume") route.peakL route.capacityL 1
            , Text.caption (word "km" ++ ": " ++ String.fromFloat (toFloat route.plannedKmX10 / 10))
            , Layout.row [ Layout.gap 2 ]
                [ Ui.link ctx.settings ("/routes/" ++ String.fromInt route.id) (word "open")
                , if mine && route.status == "draft" then
                    Button.view
                        [ Button.secondary
                        , Button.small
                        , Button.id ("plan-move-" ++ String.fromInt route.id)
                        , Button.onClick (onMove route.id)
                        , Button.settings ctx.settings
                        ]
                        (word "moveStops")

                  else
                    Html.text ""
                ]
            ]
        ]


loadTone : Int -> Int -> Theme.Tone
loadTone peak cap =
    if peak > cap then
        Theme.Danger

    else if 100 * peak > 85 * cap then
        Theme.Warning

    else
        Theme.Primary


outcomeView : Context -> msg -> Maybe Outcome -> Html msg
outcomeView ctx onDismiss outcome =
    let
        word =
            Words.word ctx.locale

        items list =
            Html.ul [] (List.map (\t -> Html.li [] [ Html.text t ]) list)

        panel title content =
            Html.div [ Attr.id "plan-result" ]
                [ Card.view
                    [ Card.title title
                    , Card.headingLevel 2
                    , Card.actions [ Button.view [ Button.ghost, Button.small, Button.id "plan-result-close", Button.onClick onDismiss, Button.settings ctx.settings ] (word "close") ]
                    ]
                    content
                ]
    in
    case outcome of
        Nothing ->
            Html.text ""

        Just (Built made left) ->
            panel (word "result")
                [ Text.strong (word "madeRoutes" ++ ": " ++ String.fromInt (List.length made))
                , items
                    (List.map
                        (\m ->
                            m.code
                                ++ " · "
                                ++ m.plate
                                ++ " · "
                                ++ (if m.driver == "" then
                                        word "noDriver"

                                    else
                                        m.driver
                                   )
                                ++ " · "
                                ++ String.fromInt m.stops
                                ++ " "
                                ++ word "stops"
                        )
                        made
                    )
                , Text.strong (word "leftOrders" ++ ": " ++ String.fromInt (List.length left))
                , items (List.map (\l -> l.number ++ " " ++ l.customer ++ ": " ++ Words.reason ctx.locale l.reason) left)
                ]

        Just (Published codes skipped) ->
            panel (word "result")
                [ Text.strong (Words.publishedMessage ctx.locale (List.length codes))
                , items codes
                , Text.strong (word "skippedList" ++ ": " ++ String.fromInt (List.length skipped))
                , items (List.map (\s -> s.code ++ ": " ++ Words.reason ctx.locale s.reason) skipped)
                ]


{-| Planned minutes per route as one stacked horizontal bar each: driving, the legal break, and the
rest of the working time (stops and waiting).
-}
minutesChart : Context -> List Routes.Row -> Html msg
minutesChart ctx routes =
    let
        word =
            Words.word ctx.locale

        total route =
            (Time.posixToMillis route.plannedEndAt - Time.posixToMillis route.departsAt) // 60000

        service route =
            max 0 (total route - route.plannedDriveMin - route.plannedBreakMin)
    in
    Html.div [ Attr.id "plan-minutes" ]
        [ Chart.bar
            [ Chart.categories (List.map .code routes)
            , Chart.horizontal
            , Chart.stacked
            , Chart.unit "min"
            , Chart.ariaLabel (word "minutesLabel")
            , Chart.settings ctx.settings
            ]
            [ Chart.series (word "minDrive") (List.map (.plannedDriveMin >> toFloat) routes)
            , Chart.series (word "minBreak") (List.map (.plannedBreakMin >> toFloat) routes)
            , Chart.series (word "minService") (List.map (service >> toFloat) routes)
            ]
        ]
