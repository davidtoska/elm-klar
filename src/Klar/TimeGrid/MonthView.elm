module Klar.TimeGrid.MonthView exposing (view)

{-| The markup of `Klar.TimeGrid` for a month span (`TimeGrid.month`). Not exposed.

The root is `Freshness.region` with the grid's id, as for the hours, and holds the
help line and `Freshness.wrap` around the status line and the body in every state of
the data. The body has two layers in one grid area, in DOM order:

1.  the events layer (`klar-time-grid__month-events`): one `role=group` per week with
    its pieces (`Klar.TimeGrid.Month`) placed in a seven-column CSS grid, and per
    day with hidden events a "+n more" button (`aria-haspopup=dialog`). One roving Tab
    stop for all events and "+n" buttons, in reading order. Only the head of an event
    is a button with a name (its whole range); its other pieces are drawn for the eye
    and open it on a click.
2.  the days (`role=grid`): a row of weekday headers and a `row` per week with a
    `gridcell` per day, named with its date and how many events it has, today with
    `aria-current=date`. One roving Tab stop with the keys of the date grid of
    `Klar.Calendar`.

The list of a day (from "+n more" or Enter on a day) is a popup (`klar-anchor` in the
events layer, under the day): a dialog focused on open; Escape or a click away closes
it and the focus goes back where it came from; Tab closes it and goes on; a pick opens
the event (`onOpen`).

Both layers use the same row heights from tokens, so a lane of a week lines up with
the day cells under it. Nothing is created or moved with the pointer in a month; an
all-day event is moved and resized with the keyboard (`moveKeys`), with the grab of
the hours (`Core.Grab`, whole days of wall minutes, `allDay`), so its drop is the
same `Change`. The held event is drawn over its target dates and laid out first
(`Month.layoutHolding`); a move to another week makes it a new element, which
`Core.GrabTo` focuses again.

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Json.Decode as Decode
import Klar.Button as Button
import Klar.ContextMenu as ContextMenu
import Klar.Date as Date exposing (Date)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay.Focus as Focus
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid.Core as Core exposing (Config, Event(..), Model, MonthMsg(..), Msg(..), Placement(..), State(..))
import Klar.TimeGrid.Ink as Ink
import Klar.TimeGrid.Month as Month
import Klar.TimeGrid.Span as Span
import Klar.TimeGrid.View as View exposing (Prepared, Texts)
import Klar.TimeGrid.View.Data as Data
import Klar.TimeGrid.Wall as Wall
import Time


{-| The lanes a week shows before "+n more".
-}
lanes : Int
lanes =
    3


{-| Everything the parts of the view share.
-}
type alias Frame id msg =
    { toMsg : Msg -> msg
    , config : Config id msg
    , model : Model
    , settings : Settings
    , locale : Locale
    , zone : Time.Zone
    , t : Texts
    , range : { from : Date, to : Date }
    , layout : Month.Layout
    , events : Dict String (Prepared id)
    , byDay : Dict Int (List String)
    , order : List String
    , eventStop : Maybe String
    , dayStop : Date
    , today : Maybe Date
    }


{-| The whole month.
-}
view : (Msg -> msg) -> Config id msg -> State -> Html msg
view toMsg config (State model) =
    let
        settings =
            config.settings

        locale =
            Settings.locale settings

        zone =
            Settings.zone settings

        range =
            Span.range model.span model.shown

        -- background ranges are drawn only over hours: a month has neither them nor
        -- their count ("No events this month" when they are all there is)
        ( settled, freshness ) =
            View.remoteFor config range
                |> Remote.map (List.filter (\(Event e) -> not e.extra.background))
                |> Freshness.settle

        loaded =
            case settled of
                Remote.Loaded list ->
                    View.prepare config list

                _ ->
                    []

        -- a held all-day event is drawn over the days it would land on; one carried
        -- into another month is drawn from the grab, as in the hours
        prepared =
            (case View.carriedCopy zone model of
                Just copy ->
                    List.filter (\p -> p.key /= copy.key) loaded ++ [ copy ]

                Nothing ->
                    loaded
            )
                |> List.map
                    (\p ->
                        case model.grab of
                            Just g ->
                                if g.key == p.key then
                                    { p | when = Core.grabTarget zone g }

                                else
                                    p

                            Nothing ->
                                p
                    )

        ( events, unique ) =
            View.uniqueEvents prepared

        items =
            List.map (itemOf zone) unique

        -- the held event is laid out first, so it is never behind "+n more" and keeps
        -- the focus
        layout =
            Month.layoutHolding (Maybe.map .key model.grab) lanes range items

        order =
            (List.filter .head layout.pieces
                |> List.map (\p -> ( ( p.week, p.first, p.lane ), p.key ))
            )
                ++ List.map (\m -> ( ( m.week, m.day, lanes ), Core.moreKey (moreCell m.date) )) layout.more
                |> List.sortBy Tuple.first
                |> List.map Tuple.second

        today =
            Settings.today settings

        frame =
            { toMsg = toMsg
            , config = config
            , model = model
            , settings = settings
            , locale = locale
            , zone = zone
            , t = View.texts locale
            , range = range
            , layout = layout
            , events = events
            , byDay = Month.byDay range items
            , order = order
            , eventStop =
                case model.event of
                    Just key ->
                        if List.member key order then
                            Just key

                        else
                            List.head order

                    Nothing ->
                        List.head order
            , dayStop = Core.dayTabStop model
            , today = today
            }
    in
    Freshness.region (Core.rootId model.id)
        [ Internal.cls [ "klar-time-grid", "klar-time-grid--month" ]
        , Internal.styleVars
            ([ ( "--klar-time-grid-weeks", String.fromInt (List.length layout.weeks) )
             , ( "--klar-time-grid-month-lanes", String.fromInt lanes )
             ]
                ++ (case config.maxHeight of
                        Just h ->
                            [ ( "--klar-time-grid-max-h", Internal.px h ) ]

                        Nothing ->
                            []
                   )
            )
        ]
        (Core.liveText locale settings model (remoteText frame settled))
        (Html.p [ Attr.attribute "id" (Core.helpId model.id), Internal.cls [ "klar-time-grid__help" ] ]
            [ Html.text
                (frame.t.monthHelp (config.onOpen /= Nothing)
                    -- said only when an event of the month can be moved
                    ++ (if List.any (movable config) unique then
                            " " ++ frame.t.monthHelpMove

                        else
                            ""
                       )
                    ++ (case config.onOpenDay of
                            Just _ ->
                                " " ++ frame.t.monthOpenDayHelp

                            Nothing ->
                                ""
                       )
                    ++ View.menuHelp config frame.t
                )
            ]
            :: (if List.length prepared /= Dict.size events then
                    [ Html.p [ Internal.cls [ "klar-time-grid__warning" ] ] [ Html.text frame.t.duplicates ] ]

                else
                    []
               )
            ++ [ Freshness.wrap
                    { locale = locale, settings = settings, onRetry = config.onRetry, inline = False }
                    [ Internal.cls [ "klar-time-grid__frame" ] ]
                    freshness
                    [ viewStatus frame settled
                    , Html.div [ Attr.attribute "id" (Core.bodyId model.id), Internal.cls [ "klar-time-grid__body" ] ]
                        [ Html.div [ Internal.cls [ "klar-time-grid__month" ] ]
                            [ viewEvents frame settled
                            , viewDays frame
                            ]
                        ]
                    ]
               , View.viewMenu toMsg config model frame.t events
               , View.watchGrab toMsg model
               ]
        )


{-| An event as the month lays it out: the dates it covers in the zone (a timed event
that ends at midnight does not cover the day it opens), a bar when it is all day or
covers more than one day, else a timed chip ordered by its start.
-}
itemOf : Time.Zone -> Prepared id -> Month.Item
itemOf zone p =
    case p.when of
        AllDayOn d ->
            { key = p.key, from = d.from, to = d.to, bar = True, minute = 0 }

        TimedAt w ->
            let
                dates =
                    Wall.allDaySpan zone w.start w.end

                bar =
                    dates.from /= dates.to
            in
            { key = p.key
            , from = dates.from
            , to = dates.to
            , bar = bar
            , minute =
                if bar then
                    0

                else
                    Time.toHour zone w.start * 60 + Time.toMinute zone w.start
            }


moreCell : Date -> Core.Cell
moreCell date =
    { date = date, resource = Nothing, minute = 0 }



-- STATE OF THE EVENTS


remoteText : Frame id msg -> Remote (List (Event id)) -> String
remoteText frame settled =
    case settled of
        Remote.Failed problem ->
            Data.failedText frame problem

        Remote.Loaded [] ->
            case frame.config.events of
                Just _ ->
                    frame.t.monthEmpty

                Nothing ->
                    ""

        Remote.Loaded _ ->
            ""

        _ ->
            frame.t.loading


{-| The line above the body, always drawn: loading, the failure with Try again, or
no events this month.
-}
viewStatus : Frame id msg -> Remote (List (Event id)) -> Html msg
viewStatus frame settled =
    Html.div [ Internal.cls [ "klar-time-grid__status" ] ]
        (case settled of
            Remote.Failed problem ->
                [ Html.span [ Internal.cls [ "klar-time-grid__failed" ] ]
                    [ Html.text (Data.failedText frame problem) ]
                , case frame.config.onRetry of
                    Just retry ->
                        if Remote.isRetryable problem then
                            Button.view
                                [ Button.small
                                , Button.loading (Remote.isRefreshing (View.remoteFor frame.config frame.range))
                                , Button.onClick retry
                                ]
                                frame.t.tryAgain

                        else
                            Html.text ""

                    Nothing ->
                        Html.text ""
                ]

            Remote.Loaded [] ->
                case frame.config.events of
                    Just _ ->
                        [ Html.span [ Internal.cls [ "klar-time-grid__empty" ] ] [ Html.text frame.t.monthEmpty ] ]

                    Nothing ->
                        []

            Remote.Loaded _ ->
                []

            _ ->
                [ Html.span [ Internal.cls [ "klar-time-grid__loading" ] ] [ Html.text frame.t.loading ] ]
        )



-- EVENTS LAYER


viewEvents : Frame id msg -> Remote (List (Event id)) -> Html msg
viewEvents frame settled =
    Html.div
        [ Internal.cls [ "klar-time-grid__month-events" ]
        , Internal.attrIf (Freshness.waiting settled) (Attr.attribute "aria-busy" "true")
        ]
        (List.indexedMap (viewWeekEvents frame) frame.layout.weeks)


{-| A week's pieces and "+n" buttons, keyed by event (and the day of a "+n"), so the
focused one stays the same element when the data changes around it. The anchor of
an open list that has no "+n" (opened from the day) is drawn here too.
-}
viewWeekEvents : Frame id msg -> Int -> Date -> Html msg
viewWeekEvents frame w start =
    let
        end =
            Date.addDays 6 start

        pieces =
            List.filter (\p -> p.week == w) frame.layout.pieces

        more =
            List.filter (\m -> m.week == w) frame.layout.more

        openHere =
            frame.model.overflow
                |> Maybe.map .date
                |> Maybe.andThen
                    (\date ->
                        let
                            d =
                                Date.diffDays start date
                        in
                        if d >= 0 && d <= 6 && not (List.any (\m -> m.day == d) more) then
                            Just { day = d, date = date, count = Nothing }

                        else
                            Nothing
                    )

        -- the anchors of the days, "+n" or only an open list, in one list by day and
        -- keyed by the day: a refresh that adds or takes away the "+n" of the day whose
        -- list is open patches the same anchor, so the focused list stays
        anchors =
            (List.map (\m -> { day = m.day, date = m.date, count = Just (List.length m.keys) }) more
                ++ (Maybe.map List.singleton openHere |> Maybe.withDefault [])
            )
                |> List.sortBy .day
    in
    Keyed.node "div"
        [ Internal.cls [ "klar-time-grid__week-events" ]
        , Attr.attribute "role" "group"
        , Attr.attribute "aria-label" (Core.dayLabel frame.locale start ++ " " ++ frame.t.to ++ " " ++ Core.dayLabel frame.locale end)
        ]
        (List.filterMap (\p -> viewPiece frame p |> Maybe.map (\html -> ( p.key, html ))) pieces
            ++ List.map (\a -> ( Core.moreKey (moreCell a.date), viewMore frame a.day a.date a.count )) anchors
        )


viewPiece : Frame id msg -> Month.Piece -> Maybe (Html msg)
viewPiece frame piece =
    Dict.get piece.key frame.events
        |> Maybe.map
            (\p ->
                let
                    model =
                        frame.model

                    bar =
                        isBar frame p

                    classes =
                        eventClasses frame p bar piece

                    position =
                        Internal.styleVars
                            ([ ( "grid-column", String.fromInt (piece.first + 1) ++ " / span " ++ String.fromInt (piece.last - piece.first + 1) )
                             , ( "grid-row", String.fromInt (piece.lane + 1) )
                             ]
                                ++ Ink.eventVars p.extra.color
                            )

                    open =
                        Internal.attrMaybe Events.onClick (View.openMsg frame.config p)
                in
                if piece.head then
                    let
                        menu =
                            View.menuOpeners frame.toMsg frame.config model p
                    in
                    Html.button
                        ([ Attr.type_ "button"
                         , Attr.attribute "id" (Core.eventDomId model.id p.key)
                         , Internal.cls classes
                         , position
                         , Attr.tabindex
                            (if frame.eventStop == Just p.key then
                                0

                             else
                                -1
                            )
                         , Attr.attribute "aria-label" (eventLabel frame p)
                         , Attr.attribute "aria-describedby" (Core.helpId model.id)
                         , Events.onFocus (frame.toMsg (GrabMsg (Core.EventFocus p.key)))
                         , -- Tab, or a click elsewhere, puts a held event back
                           Internal.attrIf (Maybe.map .key model.grab == Just p.key) (Event.onBlur (Decode.succeed (frame.toMsg (GrabMsg Core.GrabLeave))))
                         , open
                         , View.onVisualKeys (moveKeys frame p ++ menu.keys)
                         ]
                            ++ menu.attrs
                        )
                        (chipContent frame p bar)

                else
                    -- a piece after the head, in a later week: for the eye and the
                    -- pointer only (the head says the whole range once)
                    Html.div
                        [ Internal.cls classes
                        , position
                        , Attr.attribute "aria-hidden" "true"
                        , open
                        ]
                        (chipContent frame p bar)
            )


isBar : Frame id msg -> Prepared id -> Bool
isBar frame p =
    (itemOf frame.zone p).bar


{-| Can the keyboard move this event in a month: all day, not `locked`, the grid not
`readOnly`, an id of the application (not a grab's carried copy)?
-}
movable : Config id msg -> Prepared id -> Bool
movable config p =
    case p.when of
        AllDayOn _ ->
            not p.extra.locked && not config.readOnly && p.id /= Nothing

        TimedAt _ ->
            False


{-| The keys of a focused event. An all-day event that may be moved (not `locked`,
the grid not `readOnly`, an id of the application) is picked up with Space; while
it is held, Left and Right move it by a day, Up and Down by a week, Shift+Left and
Shift+Right move its last day (never before its first), Enter or Space drops it (a
`Change` with its new dates and its own resource, as a move in the hours gives),
Escape puts it back. A move out of the shown weeks shows the month it lands in
(`GrabCarry`), as a keyboard move past the edge of the hours does. Any other event
has the keys of `eventKeys`, and Space presses the button (opens it).
-}
moveKeys : Frame id msg -> Prepared id -> List ( String, msg )
moveKeys frame p =
    let
        model =
            frame.model
    in
    case ( model.grab, p.when ) of
        ( Just g, _ ) ->
            if g.key == p.key then
                let
                    to target =
                        let
                            day =
                                Wall.dayOf target.start
                        in
                        if Date.compare day frame.range.from == LT || Date.compare day frame.range.to == GT then
                            frame.toMsg (GrabMsg (Core.GrabCarry { shown = day, place = target, extra = p.extra }))

                        else
                            frame.toMsg (GrabMsg (Core.GrabTo target))

                    move days =
                        to (Month.moveBy days g.to)

                    resize days =
                        case Month.resizeBy days g.to of
                            Just target ->
                                frame.toMsg (GrabMsg (Core.GrabTo target))

                            Nothing ->
                                frame.toMsg NoOp

                    drop =
                        frame.toMsg (GrabMsg (Core.GrabDrop (Core.grabTarget frame.zone g)))
                in
                [ ( "ArrowLeft", move -1 )
                , ( "ArrowRight", move 1 )
                , ( "ArrowUp", move -7 )
                , ( "ArrowDown", move 7 )
                , ( "Shift+ArrowLeft", resize -1 )
                , ( "Shift+ArrowRight", resize 1 )
                , ( "Enter", drop )
                , ( " ", drop )
                , ( "Escape", frame.toMsg (GrabMsg Core.GrabCancel) )
                , ( "Home", frame.toMsg NoOp )
                , ( "End", frame.toMsg NoOp )
                ]

            else
                []

        ( Nothing, AllDayOn d ) ->
            if movable frame.config p then
                eventKeys frame p.key
                    ++ [ ( " "
                         , frame.toMsg
                            (GrabMsg
                                (Core.GrabStart
                                    { key = p.key
                                    , title = p.title
                                    , place = { resource = p.extra.resource, start = Wall.dayStart d.from, end = Wall.dayStart (Date.addDays 1 (Month.lastDay d)) }
                                    , length = 0
                                    , allDay = True
                                    }
                                )
                            )
                         )
                       ]

            else
                eventKeys frame p.key

        ( Nothing, _ ) ->
            eventKeys frame p.key


{-| The keys of a focused event or "+n": the arrows go to the one before and after
in reading order (week by week, day by day, lane by lane), Home and End to the first
and last. Enter and Space press the button (open the event, or the list).
-}
eventKeys : Frame id msg -> String -> List ( String, msg )
eventKeys frame key =
    let
        indexed =
            List.indexedMap Tuple.pair frame.order

        at =
            List.filter (\( _, k ) -> k == key) indexed |> List.head |> Maybe.map Tuple.first

        go i =
            case List.drop i frame.order |> List.head of
                Just k ->
                    if i >= 0 then
                        frame.toMsg (GrabMsg (Core.EventGo k))

                    else
                        frame.toMsg NoOp

                Nothing ->
                    frame.toMsg NoOp

        step delta =
            case at of
                Just i ->
                    go (i + delta)

                Nothing ->
                    frame.toMsg NoOp
    in
    [ ( "ArrowLeft", step -1 )
    , ( "ArrowUp", step -1 )
    , ( "ArrowRight", step 1 )
    , ( "ArrowDown", step 1 )
    , ( "Home", go 0 )
    , ( "End", go (List.length frame.order - 1) )
    ]


chipContent : Frame id msg -> Prepared id -> Bool -> List (Html msg)
chipContent frame p bar =
    [ case ( p.when, bar ) of
        ( TimedAt w, False ) ->
            Html.span [ Internal.cls [ "klar-time-grid__event-time" ] ] [ Html.text (Core.timeText frame.settings w.start) ]

        _ ->
            Html.text ""
    , Html.span [ Internal.cls [ "klar-time-grid__event-title" ] ] [ Html.text p.title ]
    ]


eventClasses : Frame id msg -> Prepared id -> Bool -> Month.Piece -> List String
eventClasses frame p bar piece =
    [ "klar-time-grid__event"
    , if bar then
        "klar-time-grid__event--bar"

      else
        "klar-time-grid__event--chip"
    , case p.extra.tone of
        Just tone ->
            "klar-time-grid__event--" ++ Internal.toneSuffix tone

        Nothing ->
            ""
    , case p.extra.category of
        Just n ->
            "klar-time-grid__event--category-" ++ String.fromInt (clamp 1 8 n)

        Nothing ->
            ""
    , View.flag (p.extra.color /= Nothing) "klar-time-grid__event--color"
    , View.flag p.extra.tentative "klar-time-grid__event--tentative"
    , View.flag p.extra.declined "klar-time-grid__event--declined"
    , View.flag p.extra.cancelled "klar-time-grid__event--cancelled"
    , View.flag p.extra.pending "klar-time-grid__event--pending"
    , View.flag piece.continuesBefore "klar-time-grid__event--continues-before"
    , View.flag piece.continuesAfter "klar-time-grid__event--continues-after"
    , View.flag (ContextMenu.target frame.model.menu == Just p.key) "klar-time-grid__event--menu-open"
    , View.flag (Maybe.map .key frame.model.grab == Just p.key) "klar-time-grid__event--grabbed"
    ]


{-| The spoken name of an event: title, its whole time (both days of an event over
several, "all day" for whole days), detail, and the words for its state.
-}
eventLabel : Frame id msg -> Prepared id -> String
eventLabel frame p =
    let
        t =
            frame.t

        when =
            case p.when of
                AllDayOn _ ->
                    Core.whenText frame.locale frame.settings p.when ++ ", " ++ t.allDayWords

                TimedAt _ ->
                    Core.whenText frame.locale frame.settings p.when
    in
    [ p.title
    , when
    , Maybe.withDefault "" p.extra.detail
    , View.flag p.extra.tentative t.tentative
    , View.flag p.extra.declined t.declined
    , View.flag p.extra.cancelled t.cancelled
    , View.flag p.extra.pending t.saving
    ]
        |> List.map String.trim
        |> List.filter (not << String.isEmpty)
        |> String.join ", "


{-| The "+n more" of a day (`count`), or with `Nothing` only the anchor of a list
opened from the day itself; and the list when it is open.
-}
viewMore : Frame id msg -> Int -> Date -> Maybe Int -> Html msg
viewMore frame d date count =
    let
        model =
            frame.model

        cell =
            moreCell date

        key =
            Core.moreKey cell

        open =
            model.overflow == Just cell

        keysOfDay =
            Dict.get (Date.toEpochDay date) frame.byDay |> Maybe.withDefault []

        listLabel =
            Core.dayLabel frame.locale date ++ ", " ++ frame.t.dayEvents (List.length keysOfDay)
    in
    Html.div
        [ Internal.cls [ "klar-anchor", "klar-time-grid__month-more" ]
        , Internal.styleVars [ ( "grid-column", String.fromInt (d + 1) ), ( "grid-row", String.fromInt (lanes + 1) ) ]
        ]
        [ case count of
            Just n ->
                Html.button
                    [ Attr.type_ "button"
                    , Attr.attribute "id" (Core.eventDomId model.id key)
                    , Internal.cls [ "klar-time-grid__month-more-button" ]
                    , Attr.tabindex
                        (if frame.eventStop == Just key then
                            0

                         else
                            -1
                        )
                    , Attr.attribute "aria-label" (frame.t.moreEvents n ++ ", " ++ Core.dayLabel frame.locale date)
                    , Attr.attribute "aria-haspopup" "dialog"
                    , Attr.attribute "aria-expanded"
                        (if open then
                            "true"

                         else
                            "false"
                        )
                    , Events.onFocus (frame.toMsg (GrabMsg (Core.EventFocus key)))
                    , Events.onClick (frame.toMsg (LayoutMsg (Core.OpenOverflow cell)))
                    , View.onVisualKeys (eventKeys frame key)
                    ]
                    [ Html.text (frame.t.moreAllDay n) ]

            Nothing ->
                Html.text ""
        , if open then
            viewList frame listLabel keysOfDay

          else
            Html.text ""
        ]


{-| The list of every event of a day: a dialog focused on open.
-}
viewList : Frame id msg -> String -> List String -> Html msg
viewList frame listLabel keys =
    let
        model =
            frame.model
    in
    Html.div
        [ Internal.cls [ "klar-layer" ]
        , Events.onClick (frame.toMsg (LayoutMsg Core.CloseOverflow))
        , Event.preventDefaultOn "keydown" (Focus.escape (Core.moreListId model.id) (frame.toMsg (LayoutMsg Core.CloseOverflow)))
        ]
        [ Html.div
            [ Internal.cls [ "klar-popup", "klar-time-grid__more-list" ]
            , Attr.attribute "id" (Core.moreListId model.id)
            , Attr.tabindex -1
            , Attr.attribute "role" "dialog"
            , Attr.attribute "aria-label" listLabel
            , View.focusLeft (Core.moreListId model.id) (frame.toMsg (LayoutMsg Core.LeaveOverflow))
            ]
            [ -- a refresh can empty an open list: it stays (and keeps the focus) and says so
              Html.ul [ Internal.cls [ "klar-time-grid__more-items" ] ]
                (case List.filterMap (\k -> Dict.get k frame.events |> Maybe.map (viewListItem frame)) keys of
                    [] ->
                        [ Html.li [ Internal.cls [ "klar-time-grid__more-empty" ] ] [ Html.text listLabel ] ]

                    items ->
                        items
                )
            ]
        ]


{-| An event of a day's list. A pick opens it and closes the list without taking the
focus back (the click stops before the layer), so what the application opened keeps
the focus; with no `onOpen` the list closes and the focus goes back.
-}
viewListItem : Frame id msg -> Prepared id -> Html msg
viewListItem frame p =
    Html.li
        [ Event.stopPropagationOn "click"
            (Decode.succeed
                ( frame.toMsg
                    (LayoutMsg
                        (case frame.config.onOpen of
                            Just _ ->
                                Core.LeaveOverflow

                            Nothing ->
                                Core.CloseOverflow
                        )
                    )
                , True
                )
            )
        ]
        [ Html.button
            [ Attr.type_ "button"
            , Internal.cls [ "klar-time-grid__more-item", View.flag (p.extra.cancelled || p.extra.declined) "klar-time-grid__more-item--cancelled" ]
            , Attr.attribute "aria-label" (eventLabel frame p)
            , Internal.attrMaybe Events.onClick (View.openMsg frame.config p)
            ]
            [ Html.span [ Internal.cls [ "klar-time-grid__event-title" ] ] [ Html.text p.title ]
            , Html.span [ Internal.cls [ "klar-time-grid__event-time" ] ]
                [ Html.text
                    (case p.when of
                        TimedAt w ->
                            Core.timeText frame.settings w.start ++ "–" ++ Core.timeText frame.settings w.end

                        AllDayOn _ ->
                            frame.t.allDay
                    )
                ]
            ]
        ]



-- DAYS


viewDays : Frame id msg -> Html msg
viewDays frame =
    let
        model =
            frame.model

        name =
            if String.isEmpty (String.trim frame.config.ariaLabel) then
                frame.t.schedule

            else
                frame.config.ariaLabel

        firstWeek =
            List.head frame.layout.weeks |> Maybe.withDefault frame.range.from
    in
    Html.div
        [ Attr.attribute "id" (Core.gridId model.id)
        , Attr.attribute "role" "grid"
        , Attr.attribute "aria-label" (name ++ ", " ++ Core.monthLabel frame.locale model.shown)
        , Attr.attribute "aria-describedby" (Core.helpId model.id)
        , Attr.attribute "aria-readonly" "true"
        , Internal.cls [ "klar-time-grid__month-grid" ]
        ]
        (Html.div [ Attr.attribute "role" "row", Internal.cls [ "klar-time-grid__month-head" ] ]
            (List.map
                (\i ->
                    let
                        weekday =
                            Date.weekday (Date.addDays i firstWeek)
                    in
                    Html.div [ Attr.attribute "role" "columnheader", Internal.cls [ "klar-time-grid__month-weekday" ] ]
                        [ Html.span [ Attr.attribute "aria-hidden" "true" ] [ Html.text (Locale.weekdayShort frame.locale weekday) ]
                        , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (Locale.weekdayLong frame.locale weekday) ]
                        ]
                )
                (List.range 0 6)
            )
            :: List.map (viewWeek frame) frame.layout.weeks
        )


viewWeek : Frame id msg -> Date -> Html msg
viewWeek frame start =
    Html.div [ Attr.attribute "role" "row", Internal.cls [ "klar-time-grid__month-week" ] ]
        (List.map (\i -> viewDay frame (Date.addDays i start)) (List.range 0 6))


viewDay : Frame id msg -> Date -> Html msg
viewDay frame date =
    let
        model =
            frame.model

        isToday =
            frame.today == Just date

        outside =
            Date.month date /= Date.month model.shown || Date.year date /= Date.year model.shown

        count =
            Dict.get (Date.toEpochDay date) frame.byDay |> Maybe.map List.length |> Maybe.withDefault 0

        stop =
            frame.dayStop == date

        number =
            if Date.day date == 1 then
                Locale.pick frame.locale
                    { en = "1 " ++ Locale.monthShort frame.locale (Date.month date)
                    , nb = "1. " ++ Locale.monthShort frame.locale (Date.month date)
                    }

            else
                String.fromInt (Date.day date)
    in
    Html.div
        [ Attr.attribute "role" "gridcell"
        , Attr.attribute "id" (Core.dayId model.id date)
        , Internal.cls
            [ "klar-time-grid__month-day"
            , View.flag outside "klar-time-grid__month-day--outside"
            , View.flag isToday "klar-time-grid__month-day--today"
            ]
        , Attr.tabindex
            (if stop then
                0

             else
                -1
            )
        , Attr.attribute "aria-label" (Core.dayLabel frame.locale date ++ ", " ++ frame.t.dayEvents count)
        , Internal.attrIf isToday (Attr.attribute "aria-current" "date")
        , Events.onFocus (frame.toMsg (MonthMsg (DayFocus date)))
        , Internal.attrIf stop (View.onVisualKeys (dayKeys frame date count))
        , Internal.attrIf (stop && frame.config.onOpenDay /= Nothing) (Attr.attribute "aria-keyshortcuts" "Shift+Enter")
        ]
        [ View.openDayButton frame.config
            frame.t
            { date = date
            , visible = number
            , classes = [ "klar-time-grid__month-number", "klar-time-grid__month-number--open" ]
            , attributes =
                -- a click focuses the button: its day takes the Tab stop of the days (so
                -- the arrows go on from it), and its Enter and Space stay its own (they
                -- press it) instead of reaching the day's keys, which list the events
                [ Events.onFocus (frame.toMsg (MonthMsg (DayFocus date)))
                , Event.stopPropagationOn "keydown"
                    (Internal.keyEvent
                        |> Decode.andThen
                            (\key ->
                                case Internal.binding key [ ( "Enter", () ), ( " ", () ) ] of
                                    Just () ->
                                        Decode.succeed ( frame.toMsg NoOp, True )

                                    Nothing ->
                                        Decode.fail "the day's keys"
                            )
                    )
                ]
            , content = [ Html.text number ]
            }
            |> Maybe.withDefault (Html.span [ Internal.cls [ "klar-time-grid__month-number" ], Attr.attribute "aria-hidden" "true" ] [ Html.text number ])
        ]


{-| The keys of the day that holds the Tab stop, as the date grid of `Klar.Calendar`:
arrows by a day and a week, Home and End to the start and end of the week, Page Up
and Page Down by a month and with Shift by a year, `t` to today; Enter or Space lists
the day's events, and Shift+Enter opens the day (`onOpenDay`). A month step goes from the shown month (also from a muted day of
the month before or after) and keeps the day number, held to the month's end.
-}
dayKeys : Frame id msg -> Date -> Int -> List ( String, msg )
dayKeys frame date count =
    let
        go d =
            frame.toMsg (MonthMsg (DayGo d))

        inMonth n =
            let
                target =
                    Date.addMonths n (Date.startOfMonth frame.model.shown)
            in
            Date.fromParts (Date.year target) (Date.month target) (min (Date.day date) (Date.daysInMonth (Date.year target) (Date.month target)))
                |> Maybe.withDefault target

        firstDay =
            Date.weekday frame.range.from

        period d =
            frame.toMsg (MonthMsg (DayPeriod d))

        openList =
            if count > 0 then
                [ ( "Enter", frame.toMsg (MonthMsg (DayOpen date)) ), ( " ", frame.toMsg (MonthMsg (DayOpen date)) ) ]

            else
                []

        today =
            case frame.today of
                Just d ->
                    [ ( "t", period d ) ]

                Nothing ->
                    []
    in
    [ ( "ArrowLeft", go (Date.addDays -1 date) )
    , ( "ArrowRight", go (Date.addDays 1 date) )
    , ( "ArrowUp", go (Date.addDays -7 date) )
    , ( "ArrowDown", go (Date.addDays 7 date) )
    , ( "Home", go (Date.startOfWeek firstDay date) )
    , ( "End", go (Date.endOfWeek firstDay date) )
    , ( "PageUp", period (inMonth -1) )
    , ( "PageDown", period (inMonth 1) )
    , ( "Shift+PageUp", period (inMonth -12) )
    , ( "Shift+PageDown", period (inMonth 12) )
    ]
        ++ today
        ++ openList
        ++ View.openDayKeys frame.config date
