module Page.Print.RunSheet exposing (sheet, view)

{-| The run sheet of one route, drawn alone (COMMON 1.19): no shell, light mode, the route's
numbers and its stops in loading order, the last stop first, each with the recipient and the phone.
`print.css` hides the print button and keeps rows together.
-}

import Api.Routes exposing (Detail, Stop)
import Context exposing (Context)
import Copy.Routes as Words
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Ui
import Ui.Detail as Detail


view : Context -> { detail : Remote Detail, onPrint : msg, onRetry : msg } -> Html msg
view ctx config =
    Html.div [ Attr.class "print-page", Attr.id "run-sheet" ]
        (Detail.headingUntil config.detail (Words.word ctx.locale "runSheet")
            ++ RemoteView.view [ RemoteView.id "run-sheet-load", RemoteView.onRetry config.onRetry, RemoteView.settings ctx.settings ]
                config.detail
                (\detail -> sheet ctx (Just config.onPrint) detail)
        )


sheet : Context -> Maybe msg -> Detail -> List (Html msg)
sheet ctx onPrint detail =
    let
        word key =
            Words.word ctx.locale key

        route =
            detail.route

        settings =
            ctx.settings
    in
    [ Layout.stack [ Layout.gap 4 ]
        [ Layout.row [ Layout.gap 3, Layout.justifyBetween, Layout.alignCenter ]
            [ Text.title (word "runSheet" ++ " " ++ route.code)
            , case onPrint of
                Just print ->
                    Html.div [ Attr.class "print-hide" ]
                        [ Button.view [ Button.primary, Button.id "print-now", Button.icon Icon.print, Button.onClick print, Button.settings settings ] (word "printNow") ]

                Nothing ->
                    Html.text ""
            ]
        , Html.div [ Attr.class "print-row" ]
            [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
                [ DescriptionList.text (word "depot") route.depotName
                , DescriptionList.text (word "day") (Ui.dateText settings route.plannedOn)
                , DescriptionList.text (word "driver") (Maybe.withDefault (Words.unassigned ctx.locale) route.driverName)
                , DescriptionList.text (word "vehicle") (Maybe.withDefault (Words.unassigned ctx.locale) route.plate)
                , DescriptionList.text (word "departs") (Settings.dateTime settings detail.plan.departsAt)
                , DescriptionList.text (word "stops") (String.fromInt route.stopsTotal)
                ]
            ]
        , Text.muted (word "loadingOrder")
        , Layout.stack [ Layout.gap 2 ]
            (List.map (stopRow ctx) (List.sortBy .seq detail.stops |> List.reverse))
        ]
    ]


stopRow : Context -> Stop -> Html msg
stopRow ctx stop =
    let
        word key =
            Words.word ctx.locale key
    in
    Html.div [ Attr.class "print-row" ]
        [ Layout.stack [ Layout.gap 1 ]
            [ Text.strong (String.fromInt stop.seq ++ " · " ++ stop.orderNumber ++ " · " ++ stop.customer)
            , Text.text (word "address" ++ ": " ++ stop.street ++ ", " ++ stop.city ++ " · " ++ word "recipient" ++ ": " ++ stop.recipientName ++ " · " ++ word "phone" ++ ": " ++ stop.recipientPhone)
            , Text.caption
                (word "colWindow"
                    ++ " "
                    ++ Ui.windowMinutes stop.windowFromMin stop.windowToMin
                    ++ " · "
                    ++ word "colParcels"
                    ++ " "
                    ++ String.fromInt stop.parcels
                    ++ " · "
                    ++ Format.decimal ctx.locale 1 (toFloat stop.weightG / 1000)
                    ++ " kg"
                )
            ]
        ]
