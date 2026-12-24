module Klar.Calendar.DayView exposing (..)

{-| The view of the days: header buttons, the day grid and the status line.
Unexposed.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar.Button as Button
import Klar.Calendar.Grid exposing (..)
import Klar.Calendar.Popup as Popup
import Klar.Calendar.Texts exposing (..)
import Klar.Calendar.Types exposing (..)
import Klar.Calendar.Util as Util
import Klar.Date as Date exposing (Date)
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)


{-| The line under the days that says how the marks are doing: loading, failed
(with a retry when trying again could help), or old after a failed refresh.
It is always there, so a screen reader hears each change; it is empty while the
marks are fine.
-}
viewMarksStatus : Ctx msg -> Html msg
viewMarksStatus ctx =
    let
        config =
            ctx.config

        content =
            case config.marks of
                Remote.Failed problem ->
                    [ Html.span [ Internal.cls [ "klar-calendar__status-text" ] ]
                        [ Icon.view Icon.warning
                        , Html.text (Remote.title config.locale problem)
                        ]
                    , case ( config.onRetry, Remote.isRetryable problem ) of
                        ( Just msg, True ) ->
                            Button.view
                                [ Button.small
                                , Button.ghost
                                , Button.icon Icon.refresh
                                , Button.id (ctx.s.id ++ "-retry")
                                , Button.loading (Remote.isRefreshing (Remote.Failed problem))
                                , Button.onClick msg
                                ]
                                ctx.text.retry

                        _ ->
                            Html.text ""
                    ]

                _ ->
                    if Freshness.waiting config.marks then
                        [ Html.span [ Internal.cls [ "klar-calendar__status-text" ] ]
                            [ Html.span [ Internal.cls [ "klar-spinner", "klar-spinner--sm" ], Attr.attribute "aria-hidden" "true" ] []
                            , Html.text ctx.text.loading
                            ]
                        ]

                    else
                        [ -- klar-rules: verified inside the status div that is there in every state
                          Freshness.notice
                            { locale = config.locale, settings = config.settings, onRetry = config.onRetry, inline = True }
                            config.freshness
                        ]
    in
    Html.div
        [ Internal.cls [ "klar-calendar__status" ]
        , Attr.id (ctx.s.id ++ "-marks")
        , Attr.attribute "aria-live" "polite"
        ]
        content


navButton : { id : String, icon : Icon, label : String, enabled : Bool, msg : msg } -> Html msg
navButton options =
    Html.button
        [ Internal.cls
            [ "klar-calendar__nav"
            , if options.enabled then
                ""

              else
                "klar-calendar__nav--disabled"
            ]
        , Attr.type_ "button"
        , Attr.id options.id
        , Attr.attribute "aria-label" options.label
        , Attr.title options.label
        , Internal.attrIf (not options.enabled) (Attr.attribute "aria-disabled" "true")
        , if options.enabled then
            Events.onClick options.msg

          else
            Internal.noAttr
        ]
        [ Icon.view options.icon ]


navSpace : Html msg
navSpace =
    Html.span [ Internal.cls [ "klar-calendar__nav-space" ] ] []


titleButton : { id : String, text : String, hint : String, msg : msg } -> Html msg
titleButton options =
    Html.button
        [ Internal.cls [ "klar-calendar__title" ]
        , Attr.type_ "button"
        , Attr.id options.id
        , Attr.title options.hint
        , Events.onClick options.msg
        ]
        [ Html.span [ Attr.attribute "aria-live" "polite" ] [ Html.text options.text ] ]


viewTodayButton : Ctx msg -> Html msg
viewTodayButton ctx =
    case ( ctx.config.todayButton, ctx.config.today ) of
        ( True, Just day ) ->
            let
                blocked =
                    outOfBounds ctx.config day || ctx.config.disabledWhen day
            in
            Html.div [ Internal.cls [ "klar-calendar__footer" ] ]
                [ Html.button
                    [ Internal.cls [ "klar-calendar__today" ]
                    , Attr.type_ "button"
                    , Attr.id (ctx.s.id ++ "-today")
                    , Internal.attrIf blocked (Attr.attribute "aria-disabled" "true")
                    , if blocked then
                        Internal.noAttr

                      else
                        Events.onClick (ctx.toMsg (Move ctx.bounds (GoTo day) True))
                    ]
                    [ Html.text ctx.text.today ]
                ]

        _ ->
            Html.text ""


viewDays : Ctx msg -> Html msg
viewDays ctx =
    Html.div [ Internal.cls [ "klar-calendar__months" ] ]
        (List.map (viewMonth ctx) (List.range 0 (ctx.s.months - 1)))


viewMonth : Ctx msg -> Int -> Html msg
viewMonth ctx index =
    let
        s =
            ctx.s

        config =
            ctx.config

        ( year, month ) =
            Util.addMonthsTo index ( s.year, s.month )

        isFirst =
            index == 0

        isLast =
            index == s.months - 1

        titleId =
            s.id ++ "-title-" ++ String.fromInt index

        previousEnabled =
            case config.min of
                Just bound ->
                    let
                        ( py, pm ) =
                            Util.addMonthsTo -1 ( s.year, s.month )
                    in
                    py >= 1 && Util.atOrAfter (Util.dateOf py pm (Date.daysInMonth py pm)) bound

                Nothing ->
                    True

        nextEnabled =
            case config.max of
                Just bound ->
                    let
                        ( ny, nm ) =
                            Util.addMonthsTo s.months ( s.year, s.month )
                    in
                    Util.atOrBefore (Util.dateOf ny nm 1) bound

                Nothing ->
                    True
    in
    Html.div [ Internal.cls [ "klar-calendar__month" ] ]
        [ Html.div [ Internal.cls [ "klar-calendar__header" ] ]
            [ if isFirst then
                navButton
                    { id = s.id ++ "-prev"
                    , icon = Icon.chevronLeft
                    , label = ctx.text.previousMonth
                    , enabled = previousEnabled
                    , msg = ctx.toMsg (Move ctx.bounds (Page -1) False)
                    }

              else
                navSpace
            , titleButton
                { id = titleId
                , text = heading config.locale year month
                , hint = ctx.text.chooseMonth
                , msg = ctx.toMsg (OpenMonths ctx.bounds year month)
                }
            , if isLast then
                navButton
                    { id = s.id ++ "-next"
                    , icon = Icon.chevronRight
                    , label = ctx.text.nextMonth
                    , enabled = nextEnabled
                    , msg = ctx.toMsg (Move ctx.bounds (Page 1) False)
                    }

              else
                navSpace
            ]
        , viewGrid ctx year month titleId
        ]


viewGrid : Ctx msg -> Int -> Int -> String -> Html msg
viewGrid ctx year month titleId =
    let
        config =
            ctx.config

        firstDay =
            Locale.firstDayOfWeek config.locale

        weeks =
            Date.monthGrid firstDay year month

        weekdayHead offset =
            let
                weekday =
                    modBy 7 (firstDay - 1 + offset) + 1
            in
            Html.th
                [ Internal.cls
                    [ "klar-calendar__weekday"
                    , if weekday >= 6 then
                        "klar-calendar__weekday--weekend"

                      else
                        ""
                    ]
                , Attr.attribute "scope" "col"
                , Attr.attribute "abbr" (Locale.weekdayLong config.locale weekday)
                , Attr.title (Locale.weekdayLong config.locale weekday)
                ]
                [ Html.text (Locale.weekdayShort config.locale weekday) ]

        choosing =
            case ctx.s.selection of
                RangeSelection (RangeChoosing _) ->
                    True

                _ ->
                    False

        isRange =
            case ctx.s.selection of
                RangeSelection _ ->
                    True

                SingleSelection _ ->
                    False
    in
    Html.table
        [ Internal.cls [ "klar-calendar__grid" ]
        , Attr.attribute "role" "grid"
        , Attr.attribute "aria-labelledby" titleId
        , Internal.attrIf isRange (Attr.attribute "aria-multiselectable" "true")
        , Popup.onKeys (dayKeys ctx)
        , if choosing then
            Events.onMouseLeave (ctx.toMsg (Hover Nothing))

          else
            Internal.noAttr
        ]
        [ Html.thead []
            [ Html.tr []
                ((if config.weekNumbers then
                    [ Html.th
                        [ Internal.cls [ "klar-calendar__weekday", "klar-calendar__week-head" ]
                        , Attr.attribute "scope" "col"
                        , Attr.attribute "abbr" ctx.text.weekNumber
                        , Attr.title ctx.text.weekNumber
                        ]
                        [ Html.text ctx.text.week ]
                    ]

                  else
                    []
                 )
                    ++ List.map weekdayHead (List.range 0 6)
                )
            ]
        , Html.tbody [] (List.map (viewWeek ctx year month) weeks)
        ]


viewWeek : Ctx msg -> Int -> Int -> List Date -> Html msg
viewWeek ctx year month days =
    Html.tr []
        -- The ISO week of a row is the week of its Thursday, whatever day the
        -- weeks of the locale start on.
        ((case ( ctx.config.weekNumbers, List.filter (\day -> Date.weekday day == 4) days ) of
            ( True, thursday :: _ ) ->
                [ Html.th
                    [ Internal.cls [ "klar-calendar__week" ]
                    , Attr.attribute "scope" "row"
                    ]
                    [ Html.text (String.fromInt (Util.isoWeek thursday)) ]
                ]

            _ ->
                []
         )
            ++ List.map (viewDay ctx year month) days
        )


dayKeys : Ctx msg -> List ( String, msg )
dayKeys ctx =
    let
        go step =
            ctx.toMsg (Move ctx.bounds step True)
    in
    [ ( "ArrowLeft", go (ByDays -1) )
    , ( "ArrowRight", go (ByDays 1) )
    , ( "ArrowUp", go (ByDays -7) )
    , ( "ArrowDown", go (ByDays 7) )
    , ( "Home", go WeekStart )
    , ( "End", go WeekEnd )
    , ( "PageUp", go (ByMonths -1) )
    , ( "PageDown", go (ByMonths 1) )
    , ( "Shift+PageUp", go (ByMonths -12) )
    , ( "Shift+PageDown", go (ByMonths 12) )
    ]


viewDay : Ctx msg -> Int -> Int -> Date -> Html msg
viewDay ctx year month day =
    let
        s =
            ctx.s

        config =
            ctx.config

        inMonth =
            Date.year day == year && Date.month day == month
    in
    if not inMonth && s.months > 1 then
        Html.td
            [ Internal.cls [ "klar-calendar__cell", "klar-calendar__cell--empty" ]
            , Attr.attribute "aria-hidden" "true"
            ]
            []

    else
        let
            disabled =
                isDisabled ctx day

            isToday =
                config.today == Just day

            marks =
                Dict.get (Date.toEpochDay day) ctx.marks |> Maybe.withDefault []

            labels =
                markTexts marks

            tooltip =
                String.join "\n" labels

            choosing =
                case s.selection of
                    RangeSelection (RangeChoosing _) ->
                        True

                    _ ->
                        False

            isEndpoint =
                case s.selection of
                    SingleSelection (Just chosen) ->
                        chosen == day

                    RangeSelection (RangeDone from to) ->
                        day == from || day == to

                    RangeSelection (RangeChoosing begin) ->
                        day == begin

                    _ ->
                        False

            previewEnd =
                case s.selection of
                    RangeSelection (RangeChoosing begin) ->
                        day /= begin && day == Maybe.withDefault s.focus s.hover

                    _ ->
                        False

            inside =
                case ctx.span of
                    Just span ->
                        Util.atOrAfter day span.from && Util.atOrBefore day span.to

                    Nothing ->
                        False

            isSpanStart =
                inside && (ctx.span |> Maybe.map (\span -> span.from == day) |> Maybe.withDefault False)

            isSpanEnd =
                inside && (ctx.span |> Maybe.map (\span -> span.to == day) |> Maybe.withDefault False)

            isPreview =
                inside && (ctx.span |> Maybe.map .preview |> Maybe.withDefault False)

            totalCount =
                marks
                    |> List.filterMap
                        (\(Marker _ kind _) ->
                            case kind of
                                Count n ->
                                    Just n

                                Dot _ ->
                                    Nothing
                        )
                    |> List.sum

            allTones =
                marks
                    |> List.filterMap
                        (\(Marker _ kind _) ->
                            case kind of
                                Dot tone ->
                                    Just tone

                                Count _ ->
                                    Nothing
                        )

            -- Room for three marks: up to three dots, or two dots and a "+" when
            -- there are more, so the row never gets wider than the day.
            hasMoreDots =
                List.length allTones > 3

            tones =
                if hasMoreDots then
                    List.take 2 allTones

                else
                    allTones

            spoken =
                String.join ", "
                    (dayLabel config.locale day :: labels)
        in
        Html.td
            [ Internal.cls
                [ "klar-calendar__cell"
                , if inside then
                    "klar-calendar__cell--band"

                  else
                    ""
                , if isSpanStart then
                    "klar-calendar__cell--band-start"

                  else
                    ""
                , if isSpanEnd then
                    "klar-calendar__cell--band-end"

                  else
                    ""
                , if isPreview then
                    "klar-calendar__cell--preview"

                  else
                    ""
                ]
            , Attr.attribute "role" "gridcell"
            , Attr.attribute "aria-selected" (boolString (isEndpoint || (inside && not isPreview)))
            ]
            [ Html.button
                [ Internal.cls
                    [ "klar-calendar__day"
                    , if not inMonth then
                        "klar-calendar__day--outside"

                      else
                        ""
                    , if isToday then
                        "klar-calendar__day--today"

                      else
                        ""
                    , if isEndpoint then
                        "klar-calendar__day--selected"

                      else
                        ""
                    , if previewEnd then
                        "klar-calendar__day--preview-end"

                      else
                        ""
                    , if disabled then
                        "klar-calendar__day--disabled"

                      else
                        ""
                    , if Date.weekday day >= 6 then
                        "klar-calendar__day--weekend"

                      else
                        ""
                    ]
                , Attr.type_ "button"
                , Attr.id (dayId s.id day)
                , Attr.tabindex
                    (if day == s.focus then
                        0

                     else
                        -1
                    )
                , Attr.attribute "aria-label" spoken
                , Internal.attrIf isToday (Attr.attribute "aria-current" "date")
                , Internal.attrIf disabled (Attr.attribute "aria-disabled" "true")
                , Internal.attrIf (tooltip /= "") (Attr.title tooltip)
                , if disabled then
                    Internal.noAttr

                  else
                    Events.onClick (ctx.toMsg (Pick ctx.bounds day))
                , if choosing && not disabled then
                    Events.onMouseEnter (ctx.toMsg (Hover (Just day)))

                  else
                    Internal.noAttr
                ]
                [ Html.span [ Internal.cls [ "klar-calendar__num" ] ] [ Html.text (String.fromInt (Date.day day)) ]
                , if List.isEmpty tones && totalCount <= 0 then
                    Html.text ""

                  else
                    -- the row under the number: the dots, then the count
                    Html.span [ Internal.cls [ "klar-calendar__marks" ], Attr.attribute "aria-hidden" "true" ]
                        [ if List.isEmpty tones then
                            Html.text ""

                          else
                            Html.span [ Internal.cls [ "klar-calendar__dots" ] ]
                                (List.map
                                    (\tone ->
                                        Html.span
                                            [ Internal.cls [ "klar-calendar__dot", "klar-calendar__dot--" ++ Internal.toneSuffix tone ] ]
                                            []
                                    )
                                    tones
                                    ++ (if hasMoreDots then
                                            [ Html.span [ Internal.cls [ "klar-calendar__dot--more" ] ] [ Html.text "+" ] ]

                                        else
                                            []
                                       )
                                )
                        , if totalCount > 0 then
                            Html.span [ Internal.cls [ "klar-calendar__count" ] ]
                                [ Html.text
                                    (if totalCount > 9 then
                                        "9+"

                                     else
                                        String.fromInt totalCount
                                    )
                                ]

                          else
                            Html.text ""
                        ]
                ]
            ]
