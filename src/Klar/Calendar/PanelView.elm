module Klar.Calendar.PanelView exposing (..)

{-| The month and year choosers of the calendar. Unexposed.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar.Calendar.DayView exposing (..)
import Klar.Calendar.Grid exposing (..)
import Klar.Calendar.Popup as Popup
import Klar.Calendar.Texts exposing (..)
import Klar.Calendar.Types exposing (..)
import Klar.Calendar.Util as Util
import Klar.Date as Date exposing (Date)
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)


viewMonths : Ctx msg -> Int -> Html msg
viewMonths ctx year =
    let
        s =
            ctx.s

        config =
            ctx.config

        previousEnabled =
            case config.min of
                Just bound ->
                    year > 1 && Util.atOrAfter (Util.dateOf (year - 1) 12 31) bound

                Nothing ->
                    True

        nextEnabled =
            case config.max of
                Just bound ->
                    Util.atOrBefore (Util.dateOf (year + 1) 1 1) bound

                Nothing ->
                    True

        pick m =
            let
                unavailable =
                    monthOutOfBounds config year m
            in
            Html.button
                [ Internal.cls
                    [ "klar-calendar__pick"
                    , if year == s.year && m == s.month then
                        "klar-calendar__pick--current"

                      else
                        ""
                    , if Maybe.map (\day -> Date.year day == year && Date.month day == m) config.today == Just True then
                        "klar-calendar__pick--today"

                      else
                        ""
                    , if unavailable then
                        "klar-calendar__pick--disabled"

                      else
                        ""
                    ]
                , Attr.type_ "button"
                , Attr.id (monthPickId s.id m)
                , Internal.attrIf (Maybe.map (\day -> Date.year day == year && Date.month day == m) config.today == Just True) (Attr.attribute "aria-current" "date")
                , Attr.tabindex
                    (if m == s.cursor then
                        0

                     else
                        -1
                    )
                , Internal.attrIf unavailable (Attr.attribute "aria-disabled" "true")
                , if unavailable then
                    Internal.noAttr

                  else
                    Events.onClick (ctx.toMsg (ChooseMonth ctx.bounds year m))
                ]
                [ Html.text (capitalize (Locale.monthLong config.locale m)) ]
    in
    Html.div [ Internal.cls [ "klar-calendar__panel" ], Popup.onKeys [ ( "Escape", ctx.toMsg Back ) ] ]
        [ Html.div [ Internal.cls [ "klar-calendar__header" ] ]
            [ navButton
                { id = s.id ++ "-prev"
                , icon = Icon.chevronLeft
                , label = ctx.text.previousYear
                , enabled = previousEnabled
                , msg = ctx.toMsg (PanelPage -1)
                }
            , titleButton
                { id = s.id ++ "-title-0"
                , text = String.fromInt year
                , hint = ctx.text.chooseYear
                , msg = ctx.toMsg (OpenYears ctx.bounds year)
                }
            , navButton
                { id = s.id ++ "-next"
                , icon = Icon.chevronRight
                , label = ctx.text.nextYear
                , enabled = nextEnabled
                , msg = ctx.toMsg (PanelPage 1)
                }
            ]
        , Html.div
            [ Internal.cls [ "klar-calendar__picks", "klar-calendar__picks--months" ]
            , Attr.attribute "role" "group"
            , Attr.attribute "aria-label" ctx.text.chooseMonth
            , Popup.onKeys
                [ ( "ArrowLeft", ctx.toMsg (PanelStep -1) )
                , ( "ArrowRight", ctx.toMsg (PanelStep 1) )
                , ( "ArrowUp", ctx.toMsg (PanelStep -3) )
                , ( "ArrowDown", ctx.toMsg (PanelStep 3) )
                , ( "Home", ctx.toMsg (PanelEdge False) )
                , ( "End", ctx.toMsg (PanelEdge True) )
                ]
            ]
            (List.map pick (List.range 1 12))
        ]


viewYears : Ctx msg -> Int -> Html msg
viewYears ctx start =
    let
        s =
            ctx.s

        config =
            ctx.config

        pageSize =
            yearsPerPage

        previousEnabled =
            case config.min of
                Just bound ->
                    start > 1 && Util.atOrAfter (Util.dateOf (start - 1) 12 31) bound

                Nothing ->
                    True

        nextEnabled =
            case config.max of
                Just bound ->
                    Util.atOrBefore (Util.dateOf (start + pageSize) 1 1) bound

                Nothing ->
                    True

        yearOutOfBounds y =
            (case config.min of
                Just bound ->
                    Util.before (Util.dateOf y 12 31) bound

                Nothing ->
                    False
            )
                || (case config.max of
                        Just bound ->
                            Util.after (Util.dateOf y 1 1) bound

                        Nothing ->
                            False
                   )

        pick y =
            let
                unavailable =
                    yearOutOfBounds y
            in
            Html.button
                [ Internal.cls
                    [ "klar-calendar__pick"
                    , if y == s.year then
                        "klar-calendar__pick--current"

                      else
                        ""
                    , if Maybe.map Date.year config.today == Just y then
                        "klar-calendar__pick--today"

                      else
                        ""
                    , if unavailable then
                        "klar-calendar__pick--disabled"

                      else
                        ""
                    ]
                , Attr.type_ "button"
                , Attr.id (yearPickId s.id y)
                , Internal.attrIf (Maybe.map Date.year config.today == Just y) (Attr.attribute "aria-current" "date")
                , Attr.tabindex
                    (if y == s.cursor then
                        0

                     else
                        -1
                    )
                , Internal.attrIf unavailable (Attr.attribute "aria-disabled" "true")
                , if unavailable then
                    Internal.noAttr

                  else
                    Events.onClick (ctx.toMsg (PickYear y))
                ]
                [ Html.text (String.fromInt y) ]
    in
    Html.div [ Internal.cls [ "klar-calendar__panel" ], Popup.onKeys [ ( "Escape", ctx.toMsg Back ) ] ]
        [ Html.div [ Internal.cls [ "klar-calendar__header" ] ]
            [ navButton
                { id = s.id ++ "-prev"
                , icon = Icon.chevronLeft
                , label = ctx.text.previousYears
                , enabled = previousEnabled
                , msg = ctx.toMsg (PanelPage -1)
                }
            , Html.span
                [ Internal.cls [ "klar-calendar__title", "klar-calendar__title--static" ]
                , Attr.id (s.id ++ "-title-0")
                , Attr.attribute "aria-live" "polite"
                ]
                [ Html.text (String.fromInt start ++ "\u{00A0}–\u{00A0}" ++ String.fromInt (Basics.min (Date.year highest) (start + pageSize - 1))) ]
            , navButton
                { id = s.id ++ "-next"
                , icon = Icon.chevronRight
                , label = ctx.text.nextYears
                , enabled = nextEnabled
                , msg = ctx.toMsg (PanelPage 1)
                }
            ]
        , Html.div
            [ Internal.cls [ "klar-calendar__picks", "klar-calendar__picks--years" ]
            , Attr.attribute "role" "group"
            , Attr.attribute "aria-label" ctx.text.chooseYear
            , Popup.onKeys
                [ ( "ArrowLeft", ctx.toMsg (PanelStep -1) )
                , ( "ArrowRight", ctx.toMsg (PanelStep 1) )
                , ( "ArrowUp", ctx.toMsg (PanelStep -5) )
                , ( "ArrowDown", ctx.toMsg (PanelStep 5) )
                , ( "Home", ctx.toMsg (PanelEdge False) )
                , ( "End", ctx.toMsg (PanelEdge True) )
                , ( "PageUp", ctx.toMsg (PanelStep -pageSize) )
                , ( "PageDown", ctx.toMsg (PanelStep pageSize) )
                ]
            ]
            (List.map pick (List.range start (Basics.min (Date.year highest) (start + pageSize - 1))))
        ]
