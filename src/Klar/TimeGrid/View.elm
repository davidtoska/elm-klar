module Klar.TimeGrid.View exposing (view)

{-| The markup of `Klar.TimeGrid`. Not exposed.

The root is `Freshness.region` with the grid's id, the same element in every state of
the data, so `Klar.focus id` after Try again lands on it. Inside it: the help line
(every surface is described by it), developer warnings, and `Freshness.wrap` around
the status line and the body, in every state (the same elements loading, failed and
with data, so a focused slot or event keeps the focus when the data comes or goes).

The body is one scrolling box with two layers in the same grid area, in DOM order:

1.  the events layer (`klar-time-grid__events`): the all-day bars, then one
    `role=group` per column with the timed events placed by `Layout`, and the now
    line. One roving Tab stop for all events.
2.  the slot grid (`role=grid`): a header row of `columnheader`s, the all-day row, and
    one `row` per slot with a `rowheader` (the time) and a `gridcell` per column. One
    roving Tab stop; focus is followed with one delegated `focusin` handler that reads
    the cell's `data-column` and `data-minute`, not a handler per cell.

The events layer is positioned over the slot grid; both use the same column template
(the gutter, then equal columns) and the same row heights from tokens, so an event's
place is `top` and `size` in slots and `x` and `w` as fractions of its column.

Pointer hooks (S5) and the remote states (S6) each have their own function here.

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode exposing (Decoder)
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid.Core as Core exposing (Config, Context, Event(..), Extra, Model, Msg(..), Placement(..), Spot, State(..))
import Klar.TimeGrid.Layout as Layout
import Klar.TimeGrid.Slots as Slots
import Klar.TimeGrid.Span as Span
import Klar.TimeGrid.Wall as Wall
import Set
import Time



-- PREPARED DATA


{-| An event of the application with its key.
-}
type alias Prepared id =
    { key : String, id : id, title : String, when : Placement, extra : Extra }


{-| A column as drawn: its date, and its resource key and label.
-}
type alias Shown =
    { date : Date, resource : Maybe String, label : Maybe String }


{-| An all-day bar in the drawn columns: from column `first` to `last` in `lane`;
`head` is the part the keyboard focuses (the others are drawn for the eye only).
-}
type alias Segment =
    { key : String
    , first : Int
    , last : Int
    , lane : Int
    , head : Bool
    , continuesBefore : Bool
    , continuesAfter : Bool
    }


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
    , slot : Int
    , hours : Layout.Hours
    , columns : List Shown
    , rows : List Int
    , events : Dict String (Prepared id)
    , placed : List Layout.Placed
    , segments : List Segment
    , lanes : Int
    , context : Context
    , slotStop : Maybe Core.Cell
    , eventStop : Maybe String
    , today : Maybe Date
    }



-- VIEW


{-| The whole grid.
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

        slot =
            Wall.slotSize config.slotMinutes |> Maybe.withDefault 30

        hours =
            Layout.hours config.hours |> Maybe.withDefault Layout.fullDay

        range =
            Span.range model.span model.shown

        columns =
            columnsOf config.resources (Span.dates model.span model.shown)

        rows =
            List.range 0 ((hours.to - hours.from) // slot - 1)
                |> List.map (\r -> hours.from + r * slot)

        ( settled, freshness ) =
            Freshness.settle (remoteFor config range)

        prepared =
            case settled of
                Remote.Loaded list ->
                    prepare config list

                _ ->
                    []

        -- The first event of a key wins; a second one is reported, not drawn.
        ( events, unique ) =
            List.foldl
                (\p ( seen, kept ) ->
                    if Dict.member p.key seen then
                        ( seen, kept )

                    else
                        ( Dict.insert p.key p seen, p :: kept )
                )
                ( Dict.empty, [] )
                prepared
                |> Tuple.mapSecond List.reverse

        placed =
            placeTimed zone hours slot columns (config.resources /= []) unique

        segments =
            placeBars zone range columns config.resources unique

        lanes =
            List.foldl (\s m -> max m (s.lane + 1)) 0 segments

        skippedByColumn =
            List.indexedMap (\c col -> ( c, Wall.skipped zone col.date )) columns
                |> Dict.fromList

        skippedAt c minute =
            Dict.get c skippedByColumn
                |> Maybe.withDefault []
                |> List.any (\r -> r.from <= minute && minute < r.to)

        spots =
            spotsOf zone config events placed segments

        context =
            { columns = List.map (\col -> { date = col.date, resource = col.resource }) columns
            , slot = slot
            , hours = hours
            , zone = zone
            , today = Settings.today settings
            , readOnly = config.readOnly
            , spots = spots
            , skipped = skippedAt
            }

        frame =
            { toMsg = toMsg
            , config = config
            , model = model
            , settings = settings
            , locale = locale
            , zone = zone
            , t = texts locale
            , slot = slot
            , hours = hours
            , columns = columns
            , rows = rows
            , events = events
            , placed = placed
            , segments = segments
            , lanes = lanes
            , context = context
            , slotStop = Core.slotTabStop context model
            , eventStop = Core.eventTabStop context model
            , today = Settings.today settings
            }
    in
    Freshness.region (Core.rootId model.id)
        [ Internal.cls [ "klar-time-grid" ]
        , Internal.styleVars
            ([ ( "--klar-time-grid-columns", String.fromInt (max 1 (List.length columns)) )
             , ( "--klar-time-grid-rows", String.fromInt (List.length rows) )
             , ( "--klar-time-grid-lanes", String.fromInt (max 1 lanes) )
             ]
                ++ (case config.maxHeight of
                        Just h ->
                            [ ( "--klar-time-grid-max-h", Internal.px h ) ]

                        Nothing ->
                            []
                   )
            )
        ]
        (spokenText frame settled)
        (Html.p [ Attr.id (Core.helpId model.id), Internal.cls [ "klar-time-grid__help" ] ]
            [ Html.text
                (if config.readOnly then
                    frame.t.helpReadOnly

                 else
                    frame.t.help
                )
            ]
            :: List.map (\w -> Html.p [ Internal.cls [ "klar-time-grid__warning" ] ] [ Html.text w ])
                (warnings frame (List.length prepared /= Dict.size events))
            ++ [ Freshness.wrap
                    { locale = locale, settings = settings, onRetry = config.onRetry, inline = False }
                    [ Internal.cls [ "klar-time-grid__frame" ] ]
                    freshness
                    [ viewStatus frame settled
                    , Html.div [ Attr.id (Core.bodyId model.id), Internal.cls [ "klar-time-grid__body" ] ]
                        [ Html.div [ Internal.cls [ "klar-time-grid__canvas" ] ]
                            [ viewEvents frame settled freshness
                            , viewGrid frame
                            ]
                        ]
                    ]
               ]
        )



-- DATA


remoteFor : Config id msg -> { from : Date, to : Date } -> Remote (List (Event id))
remoteFor config range =
    case config.events of
        Just given ->
            -- Data for another range than the one shown is never drawn on it.
            if given.range == range then
                given.remote

            else
                Remote.Loading

        Nothing ->
            Remote.Loaded []


prepare : Config id msg -> List (Event id) -> List (Prepared id)
prepare config list =
    case config.eventIds of
        Just ids ->
            List.map
                (\(Event e) -> { key = Ids.toKey ids e.id, id = e.id, title = e.title, when = e.when, extra = e.extra })
                list

        Nothing ->
            []


columnsOf : List { key : String, label : String } -> List Date -> List Shown
columnsOf resources dates =
    case resources of
        [] ->
            List.map (\d -> { date = d, resource = Nothing, label = Nothing }) dates

        _ ->
            List.concatMap (\d -> List.map (\r -> { date = d, resource = Just r.key, label = Just r.label }) resources) dates


{-| Whether an event belongs in a column: always without resources, else when its
resource is the column's.
-}
inColumn : Bool -> Shown -> Prepared id -> Bool
inColumn withResources col p =
    not withResources || p.extra.resource == col.resource


isBar : Prepared id -> Bool
isBar p =
    case p.when of
        TimedAt w ->
            Wall.isLong w.start w.end

        AllDayOn _ ->
            True


placeTimed : Time.Zone -> Layout.Hours -> Int -> List Shown -> Bool -> List (Prepared id) -> List Layout.Placed
placeTimed zone hours slot columns withResources list =
    let
        timed =
            List.filterMap
                (\p ->
                    case p.when of
                        TimedAt w ->
                            if Wall.isLong w.start w.end then
                                Nothing

                            else
                                Just ( p, { key = p.key, start = Wall.minute zone w.start, end = Wall.minute zone w.end } )

                        AllDayOn _ ->
                            Nothing
                )
                list
    in
    List.indexedMap
        (\c col ->
            timed
                |> List.filter (\( p, _ ) -> inColumn withResources col p)
                |> List.map Tuple.second
                |> Layout.pieces { hours = hours, slot = slot, days = [ col.date ] }
                |> List.map (\piece -> { piece | day = c })
                |> Layout.layoutDay
        )
        columns
        |> List.concat
        |> firstPieces


{-| Each column is laid out on its own, so every piece starts as its column's first:
only the earliest piece of an event (columns are in date order) is its first.
-}
firstPieces : List Layout.Placed -> List Layout.Placed
firstPieces all =
    List.foldl
        (\pl ( seen, kept ) ->
            let
                piece =
                    pl.piece
            in
            ( Set.insert piece.key seen
            , { pl | piece = { piece | first = not (Set.member piece.key seen) } } :: kept
            )
        )
        ( Set.empty, [] )
        all
        |> Tuple.second
        |> List.reverse


placeBars : Time.Zone -> { from : Date, to : Date } -> List Shown -> List { key : String, label : String } -> List (Prepared id) -> List Segment
placeBars zone range columns resources list =
    let
        barOf p =
            case p.when of
                AllDayOn d ->
                    Just { key = p.key, from = d.from, to = d.to }

                TimedAt w ->
                    if isBar p then
                        let
                            span =
                                Wall.allDaySpan zone w.start w.end
                        in
                        Just { key = p.key, from = span.from, to = span.to }

                    else
                        Nothing

        whole laned =
            { key = laned.key
            , first = laned.first
            , last = laned.last
            , lane = laned.lane
            , head = True
            , continuesBefore = laned.continuesBefore
            , continuesAfter = laned.continuesAfter
            }

        count =
            List.length resources

        perDay index laned =
            List.range laned.first laned.last
                |> List.map
                    (\d ->
                        { key = laned.key
                        , first = d * count + index
                        , last = d * count + index
                        , lane = laned.lane
                        , head = d == laned.first
                        , continuesBefore = d > laned.first || laned.continuesBefore
                        , continuesAfter = d < laned.last || laned.continuesAfter
                        }
                    )
    in
    if List.isEmpty columns then
        []

    else
        case resources of
            [] ->
                List.filterMap barOf list
                    |> Layout.lanes range
                    |> List.map whole

            _ ->
                resources
                    |> List.indexedMap
                        (\index r ->
                            list
                                |> List.filter (\p -> p.extra.resource == Just r.key)
                                |> List.filterMap barOf
                                |> Layout.lanes range
                                |> List.concatMap (perDay index)
                        )
                    |> List.concat


{-| The focusable events in keyboard order: the all-day bars by lane and column, then
the timed events by column and top.
-}
spotsOf : Time.Zone -> Config id msg -> Dict String (Prepared id) -> List Layout.Placed -> List Segment -> List Spot
spotsOf zone config events placed segments =
    let
        movable p =
            not config.readOnly && not p.extra.locked

        placeOf p =
            case p.when of
                TimedAt w ->
                    { resource = p.extra.resource, start = Wall.minute zone w.start, end = Wall.minute zone w.end }

                AllDayOn d ->
                    { resource = p.extra.resource, start = Wall.dayStart d.from, end = Wall.dayStart (Date.addDays 1 d.to) }

        bars =
            segments
                |> List.filter .head
                |> List.sortBy (\s -> ( s.lane, s.first ))
                |> List.filterMap
                    (\s ->
                        Dict.get s.key events
                            |> Maybe.map
                                (\p ->
                                    { key = s.key
                                    , title = p.title
                                    , column = -1
                                    , lane = s.lane
                                    , top = 0
                                    , bottom = 0
                                    , place = placeOf p
                                    , when = p.when
                                    , allDay = True
                                    , movable = movable p
                                    }
                                )
                    )

        timed =
            placed
                |> List.filter (\pl -> pl.piece.first)
                |> List.sortBy (\pl -> ( pl.piece.day, pl.piece.top, pl.piece.key ))
                |> List.filterMap
                    (\pl ->
                        Dict.get pl.piece.key events
                            |> Maybe.map
                                (\p ->
                                    { key = pl.piece.key
                                    , title = p.title
                                    , column = pl.piece.day
                                    , lane = 0
                                    , top = pl.piece.top
                                    , bottom = pl.piece.bottom
                                    , place = placeOf p
                                    , when = p.when
                                    , allDay = False
                                    , movable = movable p
                                    }
                                )
                    )
    in
    bars ++ timed



-- WARNINGS AND LIVE TEXT


{-| Configuration that is wrong is shown, never guessed silently.
-}
warnings : Frame id msg -> Bool -> List String
warnings frame duplicates =
    let
        config =
            frame.config

        t =
            frame.t

        cells =
            List.length frame.rows * List.length frame.columns
    in
    List.filterMap identity
        [ if Wall.slotSize config.slotMinutes == Nothing then
            Just (t.badSlot (String.fromInt config.slotMinutes))

          else
            Nothing
        , if Layout.hours config.hours == Nothing then
            Just t.badHours

          else
            Nothing
        , case ( config.events, config.eventIds ) of
            ( Just _, Nothing ) ->
                Just t.noIds

            _ ->
                Nothing
        , if duplicates then
            Just t.duplicates

          else
            Nothing
        , if cells > 3000 then
            Just (t.tooManyCells (Format.int frame.locale cells))

          else
            Nothing
        ]


{-| What the root's live region says: the last step of a gesture, else the state of
the events (S6).
-}
spokenText : Frame id msg -> Remote (List (Event id)) -> String
spokenText frame settled =
    let
        note =
            Core.noteText frame.locale frame.settings frame.model
    in
    if note /= "" then
        note

    else
        remoteText frame settled


{-| The state of the events in words (S6).
-}
remoteText : Frame id msg -> Remote (List (Event id)) -> String
remoteText frame settled =
    case settled of
        Remote.Failed problem ->
            frame.t.failed ++ " " ++ Remote.title frame.locale problem

        Remote.Loaded [] ->
            case frame.config.events of
                Just _ ->
                    frame.t.empty

                Nothing ->
                    ""

        Remote.Loaded _ ->
            ""

        _ ->
            frame.t.loading


{-| The line above the body, always drawn: loading, the failure with Try again, or no
events in this period (S6).
-}
viewStatus : Frame id msg -> Remote (List (Event id)) -> Html msg
viewStatus frame settled =
    let
        t =
            frame.t
    in
    Html.div [ Internal.cls [ "klar-time-grid__status" ] ]
        (case settled of
            Remote.Failed problem ->
                [ Html.span [ Internal.cls [ "klar-time-grid__failed" ] ]
                    [ Html.text (t.failed ++ " " ++ Remote.title frame.locale problem) ]
                , case frame.config.onRetry of
                    Just retry ->
                        if Remote.isRetryable problem then
                            Button.view
                                [ Button.small
                                , Button.loading (Remote.isRefreshing (remoteFor frame.config (Span.range frame.model.span frame.model.shown)))
                                , Button.onClick retry
                                ]
                                t.tryAgain

                        else
                            Html.text ""

                    Nothing ->
                        Html.text ""
                ]

            Remote.Loaded [] ->
                case frame.config.events of
                    Just _ ->
                        [ Html.span [ Internal.cls [ "klar-time-grid__empty" ] ] [ Html.text t.empty ] ]

                    Nothing ->
                        []

            Remote.Loaded _ ->
                []

            _ ->
                [ Html.span [ Internal.cls [ "klar-time-grid__loading" ] ] [ Html.text t.loading ] ]
        )



-- EVENTS LAYER


{-| The events: the all-day bars, then a group per column (S6 changes what this layer
shows per state; the element is the same in every state).
-}
viewEvents : Frame id msg -> Remote (List (Event id)) -> Freshness -> Html msg
viewEvents frame settled _ =
    Html.div
        [ Internal.cls [ "klar-time-grid__events" ]
        , Internal.attrIf (Freshness.waiting settled) (Attr.attribute "aria-busy" "true")
        ]
        [ Html.div
            [ Internal.cls [ "klar-time-grid__all-day" ]
            , Attr.attribute "role" "group"
            , Attr.attribute "aria-label" frame.t.allDayEvents
            ]
            (List.filterMap (viewSegment frame) frame.segments)
        , Html.div [ Internal.cls [ "klar-time-grid__columns" ] ]
            (List.indexedMap (viewColumn frame) frame.columns)
        ]


viewColumn : Frame id msg -> Int -> Shown -> Html msg
viewColumn frame c col =
    Html.div
        [ Internal.cls [ "klar-time-grid__column" ]
        , Attr.attribute "role" "group"
        , Attr.attribute "aria-label" (columnLabel frame col)
        , Attr.attribute "data-column" (String.fromInt c)
        ]
        (List.filterMap
            (\pl ->
                if pl.piece.day == c then
                    viewPiece frame pl

                else
                    Nothing
            )
            frame.placed
            ++ [ viewNow frame c col ]
        )


viewPiece : Frame id msg -> Layout.Placed -> Maybe (Html msg)
viewPiece frame pl =
    Dict.get pl.piece.key frame.events
        |> Maybe.map
            (\p ->
                let
                    piece =
                        pl.piece

                    position =
                        case grabbedAt frame p.key piece.first of
                            Just ( to, column ) ->
                                -- held by the keyboard: drawn where it would land, the
                                -- same element in its own column, so it keeps the focus
                                Internal.styleVars
                                    [ ( "--klar-time-grid-top", slots frame (clamp frame.hours.from frame.hours.to (Wall.minuteOfDay to.start) - frame.hours.from) )
                                    , ( "--klar-time-grid-size", slots frame (max frame.slot (to.end - to.start)) )
                                    , ( "--klar-time-grid-x", String.fromInt (column - piece.day) )
                                    , ( "--klar-time-grid-w", "1" )
                                    ]

                            Nothing ->
                                Internal.styleVars
                                    [ ( "--klar-time-grid-top", slots frame (piece.top - frame.hours.from) )
                                    , ( "--klar-time-grid-size", slots frame (piece.bottom - piece.top) )
                                    , ( "--klar-time-grid-x", fraction pl.column pl.columns )
                                    , ( "--klar-time-grid-w", fraction pl.span pl.columns )
                                    ]

                    classes =
                        eventClasses frame p
                            ++ [ if piece.continuesBefore then
                                    "klar-time-grid__event--continues-before"

                                 else
                                    ""
                               , if piece.continuesAfter then
                                    "klar-time-grid__event--continues-after"

                                 else
                                    ""
                               , if piece.cutTop then
                                    "klar-time-grid__event--cut-top"

                                 else
                                    ""
                               , if piece.cutBottom then
                                    "klar-time-grid__event--cut-bottom"

                                 else
                                    ""
                               , case piece.edge of
                                    Layout.Inside ->
                                        ""

                                    Layout.Above ->
                                        "klar-time-grid__event--mark klar-time-grid__event--above"

                                    Layout.Below ->
                                        "klar-time-grid__event--mark klar-time-grid__event--below"
                               ]

                    shownTime =
                        case ( grabbedAt frame p.key piece.first, frame.model.grab ) of
                            ( Just _, Just g ) ->
                                case Core.grabTarget frame.zone g of
                                    TimedAt w ->
                                        Core.timeText frame.settings w.start ++ "–" ++ Core.timeText frame.settings w.end

                                    AllDayOn _ ->
                                        pieceTime frame p piece

                            _ ->
                                pieceTime frame p piece
                in
                if piece.first then
                    eventButton frame p (classes ++ [ "klar-time-grid__event--timed" ]) position (piece.continuesAfter || piece.continuesBefore) shownTime

                else
                    Html.div
                        [ Internal.cls (classes ++ [ "klar-time-grid__event--timed", "klar-time-grid__event--piece" ])
                        , position
                        , Attr.attribute "aria-hidden" "true"
                        , Attr.attribute "data-key" p.key
                        ]
                        (eventContent frame p shownTime)
            )


viewSegment : Frame id msg -> Segment -> Maybe (Html msg)
viewSegment frame segment =
    Dict.get segment.key frame.events
        |> Maybe.map
            (\p ->
                let
                    -- held by the keyboard: drawn over the days it would land on
                    shift =
                        case ( frame.model.grab, segment.head ) of
                            ( Just g, True ) ->
                                if g.key == p.key then
                                    (Date.toEpochDay (Wall.dayOf g.to.start) - Date.toEpochDay (Wall.dayOf g.from.start))
                                        * max 1 (List.length frame.config.resources)

                                else
                                    0

                            _ ->
                                0

                    lastColumn =
                        max 0 (List.length frame.columns - 1)

                    position =
                        Internal.styleVars
                            [ ( "grid-column"
                              , String.fromInt (clamp 0 lastColumn (segment.first + shift) + 1)
                                    ++ " / "
                                    ++ String.fromInt (clamp 0 lastColumn (segment.last + shift) + 2)
                              )
                            , ( "grid-row", String.fromInt (segment.lane + 1) )
                            ]

                    classes =
                        eventClasses frame p
                            ++ [ "klar-time-grid__event--bar"
                               , if segment.continuesBefore then
                                    "klar-time-grid__event--continues-before"

                                 else
                                    ""
                               , if segment.continuesAfter then
                                    "klar-time-grid__event--continues-after"

                                 else
                                    ""
                               ]
                in
                if segment.head then
                    eventButton frame p classes position (segment.continuesAfter || segment.continuesBefore) ""

                else
                    Html.div
                        [ Internal.cls (classes ++ [ "klar-time-grid__event--piece" ])
                        , position
                        , Attr.attribute "aria-hidden" "true"
                        , Attr.attribute "data-key" p.key
                        ]
                        (eventContent frame p "")
            )


eventButton : Frame id msg -> Prepared id -> List String -> Html.Attribute msg -> Bool -> String -> Html msg
eventButton frame p classes position continues shownTime =
    let
        model =
            frame.model

        spot =
            List.filter (\s -> s.key == p.key) frame.context.spots |> List.head

        internalKeys =
            case spot of
                Just s ->
                    List.map (Tuple.mapSecond frame.toMsg) (Core.eventKeys frame.context model s)

                Nothing ->
                    []

        openKeys =
            case ( frame.config.onOpen, model.grab ) of
                ( Just open, Nothing ) ->
                    [ ( "Enter", open p.id ) ]

                _ ->
                    []
    in
    Html.button
        [ Attr.type_ "button"
        , Attr.id (Core.eventDomId model.id p.key)
        , Internal.cls classes
        , position
        , Attr.tabindex
            (if frame.eventStop == Just p.key then
                0

             else
                -1
            )
        , Attr.attribute "aria-label" (eventLabel frame p continues)
        , Attr.attribute "aria-describedby" (Core.helpId model.id)
        , Attr.attribute "data-key" p.key
        , Events.onFocus (frame.toMsg (GrabMsg (Core.EventFocus p.key)))
        , -- Tab, or a click elsewhere, puts a held event back
          Internal.attrIf (Maybe.map .key model.grab == Just p.key) (Events.onBlur (frame.toMsg (GrabMsg Core.GrabLeave)))
        , Internal.attrMaybe (\open -> Events.onClick (open p.id)) frame.config.onOpen
        , Internal.onKeys (internalKeys ++ openKeys)
        ]
        (eventContent frame p shownTime)


{-| Where the keyboard holds an event (its first piece only): its place and the index
of the column it would land in.
-}
grabbedAt : Frame id msg -> String -> Bool -> Maybe ( Core.Place, Int )
grabbedAt frame key firstPiece =
    case frame.model.grab of
        Just g ->
            if g.key == key && firstPiece then
                let
                    day =
                        Wall.dayOf g.to.start

                    withResources =
                        frame.config.resources /= []
                in
                frame.columns
                    |> List.indexedMap Tuple.pair
                    |> List.filter (\( _, col ) -> col.date == day && (not withResources || col.resource == g.to.resource))
                    |> List.head
                    |> Maybe.map (\( c, _ ) -> ( g.to, c ))

            else
                Nothing

        Nothing ->
            Nothing


eventContent : Frame id msg -> Prepared id -> String -> List (Html msg)
eventContent _ p shownTime =
    [ Html.span [ Internal.cls [ "klar-time-grid__event-title" ] ] [ Html.text p.title ]
    , if shownTime == "" then
        Html.text ""

      else
        Html.span [ Internal.cls [ "klar-time-grid__event-time" ] ] [ Html.text shownTime ]
    , case p.extra.detail of
        Just detail ->
            Html.span [ Internal.cls [ "klar-time-grid__event-detail" ] ] [ Html.text detail ]

        Nothing ->
            Html.text ""
    ]


eventClasses : Frame id msg -> Prepared id -> List String
eventClasses frame p =
    [ "klar-time-grid__event"
    , case p.extra.tone of
        Just tone ->
            "klar-time-grid__event--" ++ Internal.toneSuffix tone

        Nothing ->
            ""
    , case p.extra.category of
        Just n ->
            "klar-time-grid__event--category-" ++ String.fromInt (clamp 0 7 n)

        Nothing ->
            ""
    , flag p.extra.tentative "klar-time-grid__event--tentative"
    , flag p.extra.muted "klar-time-grid__event--muted"
    , flag p.extra.pending "klar-time-grid__event--pending"
    , flag (p.extra.locked || frame.config.readOnly) "klar-time-grid__event--locked"
    , flag (Maybe.map .key frame.model.grab == Just p.key) "klar-time-grid__event--grabbed"
    ]


flag : Bool -> String -> String
flag on name =
    if on then
        name

    else
        ""


{-| The time written in a piece: the range, or where it was cut at the shown hours.
-}
pieceTime : Frame id msg -> Prepared id -> Layout.Piece -> String
pieceTime frame p piece =
    case p.when of
        TimedAt w ->
            let
                start =
                    Core.timeText frame.settings w.start

                end =
                    Core.timeText frame.settings w.end
            in
            if piece.cutTop && not piece.continuesBefore then
                frame.t.starts start

            else if piece.cutBottom && not piece.continuesAfter then
                frame.t.ends end

            else
                start ++ "–" ++ end

        AllDayOn _ ->
            ""


{-| The spoken name of an event: title, day and time (with the offset in a repeated
hour), resource, detail, and the words for its state.
-}
eventLabel : Frame id msg -> Prepared id -> Bool -> String
eventLabel frame p continues =
    let
        t =
            frame.t

        when =
            case p.when of
                TimedAt w ->
                    let
                        startDay =
                            Date.fromPosix frame.zone w.start

                        endDay =
                            Date.fromPosix frame.zone w.end
                    in
                    if startDay == endDay then
                        Core.dayLabel frame.locale startDay ++ ", " ++ Core.timeText frame.settings w.start ++ " " ++ t.to ++ " " ++ Core.timeText frame.settings w.end

                    else
                        Core.dayLabel frame.locale startDay
                            ++ ", "
                            ++ Core.timeText frame.settings w.start
                            ++ " "
                            ++ t.to
                            ++ " "
                            ++ Core.dayLabel frame.locale endDay
                            ++ ", "
                            ++ Core.timeText frame.settings w.end

                AllDayOn d ->
                    if d.from == d.to then
                        Core.dayLabel frame.locale d.from ++ ", " ++ t.allDayWords

                    else
                        Core.dayLabel frame.locale d.from ++ " " ++ t.to ++ " " ++ Core.dayLabel frame.locale d.to ++ ", " ++ t.allDayWords

        resource =
            p.extra.resource
                |> Maybe.andThen (\key -> List.filter (\r -> r.key == key) frame.config.resources |> List.head)
                |> Maybe.map .label
                |> Maybe.withDefault ""
    in
    [ p.title
    , when
    , resource
    , Maybe.withDefault "" p.extra.detail
    , flag p.extra.tentative t.tentative
    , flag p.extra.muted t.cancelled
    , flag p.extra.locked t.readOnly
    , flag p.extra.pending t.saving
    , flag continues t.continues
    ]
        |> List.map String.trim
        |> List.filter (not << String.isEmpty)
        |> String.join ", "


{-| The now line in today's columns when now is inside the shown hours; its time is
written once, in the first of them. Hidden from screen readers (today's header says
`aria-current`).
-}
viewNow : Frame id msg -> Int -> Shown -> Html msg
viewNow frame c col =
    case Settings.now frame.settings of
        Just now ->
            let
                wall =
                    Wall.minute frame.zone now

                minute =
                    Wall.minuteOfDay wall

                firstToday =
                    frame.columns
                        |> List.indexedMap Tuple.pair
                        |> List.filter (\( _, other ) -> other.date == col.date)
                        |> List.head
                        |> Maybe.map Tuple.first
            in
            if Wall.dayOf wall == col.date && frame.hours.from <= minute && minute < frame.hours.to then
                Html.div
                    [ Internal.cls [ "klar-time-grid__now" ]
                    , Attr.attribute "aria-hidden" "true"
                    , Internal.styleVars [ ( "--klar-time-grid-top", slots frame (minute - frame.hours.from) ) ]
                    ]
                    [ if firstToday == Just c then
                        Html.span [ Internal.cls [ "klar-time-grid__now-label" ] ] [ Html.text (Settings.time frame.settings now) ]

                      else
                        Html.text ""
                    ]

            else
                Html.text ""

        Nothing ->
            Html.text ""



-- SLOT GRID


viewGrid : Frame id msg -> Html msg
viewGrid frame =
    let
        model =
            frame.model

        label =
            if String.isEmpty (String.trim frame.config.ariaLabel) then
                frame.t.schedule

            else
                frame.config.ariaLabel
    in
    Html.div
        [ Attr.id (Core.gridId model.id)
        , Attr.attribute "role" "grid"
        , Attr.attribute "aria-label" label
        , Attr.attribute "aria-rowcount" (String.fromInt (2 + List.length frame.rows))
        , Attr.attribute "aria-colcount" (String.fromInt (1 + List.length frame.columns))
        , Attr.attribute "aria-describedby" (Core.helpId model.id)
        , Internal.attrIf frame.config.readOnly (Attr.attribute "aria-readonly" "true")
        , Internal.cls [ "klar-time-grid__grid" ]
        , Event.on "focusin" (focusedCell frame |> Decode.map frame.toMsg)
        ]
        (viewHead frame :: viewAllDayRow frame :: List.map (viewRow frame) frame.rows)


{-| The cell that got the focus, from its data attributes: one handler for the grid.
-}
focusedCell : Frame id msg -> Decoder Msg
focusedCell frame =
    Decode.map2 Tuple.pair
        (Decode.at [ "target", "dataset", "column" ] Decode.string)
        (Decode.at [ "target", "dataset", "minute" ] Decode.string)
        |> Decode.andThen
            (\( column, minute ) ->
                case ( Maybe.andThen (\c -> List.drop c frame.columns |> List.head) (String.toInt column), String.toInt minute ) of
                    ( Just col, Just m ) ->
                        Decode.succeed (SlotMsg (Core.SlotFocus { date = col.date, resource = col.resource, minute = m }))

                    _ ->
                        Decode.fail "not a slot cell"
            )


viewHead : Frame id msg -> Html msg
viewHead frame =
    Html.div [ Attr.attribute "role" "row", Internal.cls [ "klar-time-grid__head" ] ]
        (Html.div [ Attr.attribute "role" "columnheader", Internal.cls [ "klar-time-grid__corner" ] ]
            [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text frame.t.time ] ]
            :: List.map
                (\col ->
                    let
                        isToday =
                            frame.today == Just col.date
                    in
                    Html.div
                        [ Attr.attribute "role" "columnheader"
                        , Internal.cls
                            [ "klar-time-grid__day"
                            , flag isToday "klar-time-grid__day--today"
                            ]
                        , Internal.attrIf isToday (Attr.attribute "aria-current" "date")
                        ]
                        [ Html.span [ Internal.cls [ "klar-time-grid__day-name" ], Attr.attribute "aria-hidden" "true" ]
                            [ Html.text (Locale.weekdayShort frame.locale (Date.weekday col.date)) ]
                        , Html.span [ Internal.cls [ "klar-time-grid__day-number" ], Attr.attribute "aria-hidden" "true" ]
                            [ Html.text (String.fromInt (Date.day col.date)) ]
                        , case col.label of
                            Just name ->
                                Html.span [ Internal.cls [ "klar-time-grid__resource" ], Attr.attribute "aria-hidden" "true" ] [ Html.text name ]

                            Nothing ->
                                Html.text ""
                        , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (columnLabel frame col) ]
                        ]
                )
                frame.columns
        )


viewAllDayRow : Frame id msg -> Html msg
viewAllDayRow frame =
    Html.div [ Attr.attribute "role" "row", Internal.cls [ "klar-time-grid__row", "klar-time-grid__row--all-day" ] ]
        (Html.div [ Attr.attribute "role" "rowheader", Internal.cls [ "klar-time-grid__time", "klar-time-grid__time--all-day" ] ]
            [ Html.text frame.t.allDay ]
            :: List.map
                (\col ->
                    Html.div
                        [ Attr.attribute "role" "gridcell"
                        , Internal.cls
                            [ "klar-time-grid__cell"
                            , "klar-time-grid__cell--all-day"
                            , flag (frame.today == Just col.date) "klar-time-grid__cell--today"
                            ]
                        , Attr.tabindex -1
                        ]
                        []
                )
                frame.columns
        )


viewRow : Frame id msg -> Int -> Html msg
viewRow frame minute =
    let
        hour =
            modBy 60 minute == 0
    in
    Html.div
        [ Attr.attribute "role" "row"
        , Attr.id (Core.rowId frame.model.id minute)
        , Internal.cls [ "klar-time-grid__row", flag hour "klar-time-grid__row--hour" ]
        ]
        (Html.div [ Attr.attribute "role" "rowheader", Internal.cls [ "klar-time-grid__time", flag (not hour) "klar-time-grid__time--minor" ] ]
            [ if hour then
                Html.text (clock minute)

              else
                Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (clock minute) ]
            ]
            :: List.indexedMap (viewCell frame minute) frame.columns
        )


viewCell : Frame id msg -> Int -> Int -> Shown -> Html msg
viewCell frame minute c col =
    let
        model =
            frame.model

        cell =
            { date = col.date, resource = col.resource, minute = minute }

        stop =
            frame.slotStop == Just cell

        skipped =
            frame.context.skipped c minute

        selected =
            case model.selection of
                Just s ->
                    (s.anchor.date == col.date)
                        && (s.anchor.resource == col.resource)
                        && (min s.anchor.minute s.end.minute <= minute)
                        && (minute <= max s.anchor.minute s.end.minute)

                Nothing ->
                    False
    in
    Html.div
        ([ Attr.attribute "role" "gridcell"
         , Attr.id (Core.cellId model.id cell)
         , Internal.cls
            [ "klar-time-grid__cell"
            , flag skipped "klar-time-grid__cell--skipped"
            , flag selected "klar-time-grid__cell--selected"
            , flag (frame.today == Just col.date) "klar-time-grid__cell--today"
            ]
         , Attr.tabindex
            (if stop then
                0

             else
                -1
            )
         , Attr.attribute "data-column" (String.fromInt c)
         , Attr.attribute "data-minute" (String.fromInt minute)
         , Internal.attrIf skipped (Attr.attribute "aria-disabled" "true")
         , Internal.attrIf selected (Attr.attribute "aria-selected" "true")
         ]
            ++ (if stop then
                    [ Internal.onKeys (List.map (Tuple.mapSecond frame.toMsg) (Core.slotKeys frame.context model cell))
                    , Attr.attribute "aria-label" (cellLabel frame c cell)
                    ]

                else
                    []
               )
        )
        (if skipped then
            [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text frame.t.doesNotExist ] ]

         else
            []
        )



-- HELPERS


{-| What the focused cell says: its column, its time and how many timed events cover
it ("Tuesday 15 December, Room 1, 10:00, 2 events"). Only the Tab stop has it, so the
cells stay lean.
-}
cellLabel : Frame id msg -> Int -> Core.Cell -> String
cellLabel frame c cell =
    let
        covering =
            frame.placed
                |> List.filter
                    (\pl ->
                        (pl.piece.day == c)
                            && (pl.piece.edge == Layout.Inside)
                            && (pl.piece.top <= cell.minute)
                            && (cell.minute < max pl.piece.bottom (pl.piece.top + frame.slot))
                    )
                |> List.length

        col =
            { date = cell.date
            , resource = cell.resource
            , label =
                cell.resource
                    |> Maybe.andThen (\key -> List.filter (\r -> r.key == key) frame.config.resources |> List.head)
                    |> Maybe.map .label
            }
    in
    columnLabel frame col
        ++ ", "
        ++ Core.timeText frame.settings (Wall.slotMoment frame.zone cell.date cell.minute)
        ++ ", "
        ++ Slots.countText frame.locale covering


columnLabel : Frame id msg -> Shown -> String
columnLabel frame col =
    Core.dayLabel frame.locale col.date
        ++ (case col.label of
                Just name ->
                    ", " ++ name

                Nothing ->
                    ""
           )


{-| Minutes as a number of slots, for the CSS of a position.
-}
slots : Frame id msg -> Int -> String
slots frame minutes =
    String.fromFloat (toFloat minutes / toFloat frame.slot)


fraction : Int -> Int -> String
fraction part whole =
    String.fromFloat (toFloat part / toFloat (max 1 whole))


clock : Int -> String
clock minute =
    pad2 (minute // 60) ++ ":" ++ pad2 (modBy 60 minute)


pad2 : Int -> String
pad2 n =
    String.padLeft 2 '0' (String.fromInt n)



-- TEXTS


type alias Texts =
    { schedule : String
    , time : String
    , allDay : String
    , allDayEvents : String
    , allDayWords : String
    , to : String
    , starts : String -> String
    , ends : String -> String
    , loading : String
    , empty : String
    , failed : String
    , tryAgain : String
    , continues : String
    , doesNotExist : String
    , tentative : String
    , cancelled : String
    , readOnly : String
    , saving : String
    , help : String
    , helpReadOnly : String
    , badSlot : String -> String
    , badHours : String
    , noIds : String
    , duplicates : String
    , tooManyCells : String -> String
    }


texts : Locale -> Texts
texts locale =
    let
        pick en nb =
            Locale.pick locale { en = en, nb = nb }
    in
    { schedule = pick "Schedule" "Timeplan"
    , time = pick "Time" "Tid"
    , allDay = pick "All day" "Hele dagen"
    , allDayEvents = pick "All-day events" "Heldagshendelser"
    , allDayWords = pick "all day" "hele dagen"
    , to = pick "to" "til"
    , starts = \at -> pick ("starts " ++ at) ("starter " ++ at)
    , ends = \at -> pick ("ends " ++ at) ("slutter " ++ at)
    , loading = pick "Loading events" "Laster hendelser"
    , empty = pick "No events in this period" "Ingen hendelser i denne perioden"
    , failed = pick "Events could not be loaded:" "Kunne ikke laste hendelser:"
    , tryAgain = pick "Try again" "Prøv igjen"
    , continues = pick "continues" "fortsetter"
    , doesNotExist = pick "Does not exist: the clock is put forward" "Finnes ikke: klokken stilles frem"
    , tentative = pick "tentative" "foreløpig"
    , cancelled = pick "cancelled" "avlyst"
    , readOnly = pick "read only" "skrivebeskyttet"
    , saving = pick "saving" "lagrer"
    , help =
        pick "Events: arrow keys go between events, Enter opens, Space picks one up to move it. Time slots: arrow keys move, Enter starts a new event, Page Up and Page Down change the period."
            "Hendelser: piltastene går mellom hendelser, Enter åpner, mellomrom plukker en opp for å flytte den. Tidsluker: piltastene flytter, Enter starter en ny hendelse, Page Up og Page Down bytter periode."
    , helpReadOnly =
        pick "Events: arrow keys go between events, Enter opens. Time slots: arrow keys move, Page Up and Page Down change the period."
            "Hendelser: piltastene går mellom hendelser, Enter åpner. Tidsluker: piltastene flytter, Page Up og Page Down bytter periode."
    , badSlot =
        \given ->
            pick ("TimeGrid.slotMinutes takes 5, 10, 15, 20, 30 or 60, not " ++ given ++ ": drawing 30.")
                ("TimeGrid.slotMinutes tar 5, 10, 15, 20, 30 eller 60, ikke " ++ given ++ ": tegner 30.")
    , badHours = pick "TimeGrid.hours takes whole hours with 0 <= from < to <= 24: drawing 0 to 24." "TimeGrid.hours tar hele timer med 0 <= from < to <= 24: tegner 0 til 24."
    , noIds = pick "TimeGrid.events needs TimeGrid.eventIds: no events are drawn." "TimeGrid.events trenger TimeGrid.eventIds: ingen hendelser tegnes."
    , duplicates = pick "Two events have the same id: only the first is drawn." "To hendelser har samme id: bare den første tegnes."
    , tooManyCells =
        \n ->
            pick ("The grid draws " ++ n ++ " cells: bound it with TimeGrid.hours, a larger slot or fewer days.")
                ("Rutenettet tegner " ++ n ++ " celler: begrens det med TimeGrid.hours, større tidsluker eller færre dager.")
    }
