module Klar.TimeGrid.View exposing
    ( Prepared
    , Texts
    , flag
    , focusLeft
    , onVisualKeys
    , openMsg
    , prepare
    , remoteFor
    , texts
    , uniqueEvents
    , view
    )

{-| The markup of `Klar.TimeGrid`. Not exposed. A month span is drawn by
`Klar.TimeGrid.MonthView`, which shares the parts on the second line of the exposing
list.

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

The pointer (`Klar.TimeGrid.Drag`) has one delegated `pointerdown` handler on the
body, which walks up from the target to a slot cell or an event button and reads
their data attributes and offsets (`pressDecoder`); while a press or a drag goes on,
the body also follows the moves, the release, its own scroll and Escape
(`pointerHooks`). A mouse drag adds a transparent window layer as the body's last
child (`viewLayer`), so the canvas is never rebuilt; a move or resize draws its
preview in the column it would land in (`viewPreview`) and dims the event, and a
create draws its selection on the cells, as the keyboard's.

The events' state is drawn the same way in every state of the `Remote`: loading
(said, the events layer busy), failed (said, the status line with Try again from
`onRetry`), empty (said quietly), and the data fresh, refreshing or old inside
`Freshness.wrap`. Data for another range than the one shown is loading
(`remoteFor`). The root's live region says the state with the period when it just
moved, or a gesture's step (`Core.liveText`).

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Html.Lazy as Lazy
import Json.Decode as Decode exposing (Decoder)
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay.Focus as Focus
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid.Core as Core exposing (Config, Context, Event(..), Extra, Model, Msg(..), Placement(..), Spot, State(..))
import Klar.TimeGrid.Drag as Drag
import Klar.TimeGrid.Layout as Layout
import Klar.TimeGrid.Slots as Slots
import Klar.TimeGrid.Span as Span
import Klar.TimeGrid.Wall as Wall
import Set
import Time



-- PREPARED DATA


{-| An event of the application with its key. `id` is `Nothing` only for the copy
of an event the keyboard has carried into another period (`Core.Away`): the grid
draws it from the grab, and it opens nothing.
-}
type alias Prepared id =
    { key : String, id : Maybe id, title : String, when : Placement, extra : Extra }


{-| The message that opens an event (`onOpen` with its id), if any.
-}
openMsg : Config id msg -> Prepared id -> Maybe msg
openMsg config p =
    Maybe.map2 (<|) config.onOpen p.id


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
    , more : List Layout.More
    , segments : List Segment
    , lanes : Int
    , allDayToggle : Maybe Int
    , context : Context
    , slotStop : Maybe Core.Cell
    , eventStop : Maybe String
    , today : Maybe Date
    , spotOf : Dict String Spot
    , skippedRanges : Dict Int (List { from : Int, to : Int })
    , split : Bool
    , days : List Date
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

        days =
            Span.dates model.span model.shown

        columns =
            columnsOf config.resources days

        -- resources over more than one day: a header row of days over one of resources
        split =
            config.resources /= [] && List.length days > 1

        rows =
            List.range 0 ((hours.to - hours.from) // slot - 1)
                |> List.map (\r -> hours.from + r * slot)

        ( settled, freshness ) =
            Freshness.settle (remoteFor config range)

        loaded =
            case settled of
                Remote.Loaded list ->
                    prepare config list

                _ ->
                    []

        -- a grab carried into another period is drawn from the grab, in place of
        -- any event of its key, whatever the data of that period holds
        prepared =
            case carriedCopy zone model of
                Just copy ->
                    List.filter (\p -> p.key /= copy.key) loaded ++ [ copy ]

                Nothing ->
                    loaded

        -- The first event of a key wins; a second one is reported, not drawn.
        ( events, unique ) =
            uniqueEvents prepared

        heldKey =
            Maybe.map .key model.grab

        placeAndLimit list =
            placeTimed zone hours slot columns (config.resources /= []) list
                |> Layout.limit (mostColumns (List.length columns))

        -- the held event is always drawn (it has the focus, and its keys are the only
        -- way to drop or cancel it): when its cluster would hide it behind "+n", it is
        -- laid out on its own, over the others (it is drawn where it would go anyway)
        limited =
            let
                all =
                    placeAndLimit unique
            in
            case heldKey of
                Just key ->
                    if List.any (\m -> List.member key m.keys) all.more then
                        let
                            ( held, others ) =
                                List.partition (\p -> p.key == key) unique

                            rest =
                                placeAndLimit others
                        in
                        { rest | shown = rest.shown ++ placeTimed zone hours slot columns (config.resources /= []) held }

                    else
                        all

                Nothing ->
                    all

        placed =
            limited.shown

        allSegments =
            placeBars zone range columns config.resources unique

        allLanes =
            List.foldl (\s m -> max m (s.lane + 1)) 0 allSegments

        -- more than `allDayLanes` lanes: the rest is behind "+n more", which takes a
        -- lane of its own (and stays to close the row again)
        allDayToggle =
            allLanes > allDayLanes

        -- a held bar in a lane the closed row would hide opens the row while it is held
        heldBarHidden =
            List.any (\s -> Just s.key == heldKey && s.lane >= allDayLanes) allSegments

        segments =
            if allDayToggle && not model.allDayOpen && not heldBarHidden then
                List.filter (\s -> s.lane < allDayLanes) allSegments

            else
                allSegments

        hiddenBars =
            allSegments
                |> List.filter (\s -> s.lane >= allDayLanes && s.head)
                |> List.length

        lanes =
            List.foldl (\s m -> max m (s.lane + 1)) 0 segments
                + (if allDayToggle then
                    1

                   else
                    0
                  )

        skippedByColumn =
            List.indexedMap (\c col -> ( c, Wall.skipped zone col.date )) columns
                |> Dict.fromList

        skippedAt c minute =
            Dict.get c skippedByColumn
                |> Maybe.withDefault []
                |> List.any (\r -> r.from <= minute && minute < r.to)

        spots =
            spotsOf zone config events placed segments
                ++ moreSpots columns events limited.more
                |> orderSpots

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
            , more = limited.more
            , segments = segments
            , lanes = lanes
            , allDayToggle =
                if allDayToggle then
                    Just hiddenBars

                else
                    Nothing
            , context = context
            , slotStop = Core.slotTabStop context model
            , eventStop = Core.eventTabStop context model
            , today = Settings.today settings
            , spotOf = Dict.fromList (List.map (\s -> ( s.key, s )) spots)
            , skippedRanges = skippedByColumn
            , split = split
            , days = days
            }
    in
    Freshness.region (Core.rootId model.id)
        [ Internal.cls
            [ "klar-time-grid"
            , flag (dragging model) "klar-time-grid--dragging"
            , flag split "klar-time-grid--split-head"
            ]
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
                (warnings frame (List.length prepared /= Dict.size events) (unplacedCount config.resources unique))
            ++ [ Freshness.wrap
                    { locale = locale, settings = settings, onRetry = config.onRetry, inline = False }
                    [ Internal.cls [ "klar-time-grid__frame" ] ]
                    freshness
                    [ viewStatus frame settled
                    , Html.div
                        (Attr.id (Core.bodyId model.id)
                            :: Internal.cls [ "klar-time-grid__body" ]
                            -- not a Tab stop: it keeps the focus, and so Escape, while a
                            -- mouse drag held past the edge shows another period
                            :: Attr.tabindex -1
                            :: pointerHooks frame
                        )
                        [ Html.div [ Internal.cls [ "klar-time-grid__canvas" ] ]
                            [ viewEvents frame settled freshness
                            , viewGrid frame
                            ]
                        , viewLayer frame
                        ]
                    ]
               ]
        )



-- DATA


{-| The copy of a held event that the keyboard has carried into another period:
laid out where it came into the shown period (`Core.Away`), then drawn where it would
go like any held event.
-}
carriedCopy : Time.Zone -> Model -> Maybe (Prepared id)
carriedCopy zone model =
    case model.grab of
        Just g ->
            case g.away of
                Just away ->
                    let
                        extra =
                            away.extra
                    in
                    Just
                        { key = g.key
                        , id = Nothing
                        , title = g.title
                        , when = Core.grabTarget zone { g | to = away.at }
                        , extra = { extra | resource = away.at.resource, locked = False }
                        }

                Nothing ->
                    Nothing

        Nothing ->
            Nothing


remoteFor : Config id msg -> { from : Date, to : Date } -> Remote (List (Event id))
remoteFor config range =
    case config.events of
        Just given ->
            -- Data for a range that does not cover the one shown is never drawn on it;
            -- data for a wider range (the month, for a week) is, as only the shown
            -- columns are drawn anyway.
            if covers given.range range then
                given.remote

            else
                Remote.Loading

        Nothing ->
            Remote.Loaded []


{-| Whether a range of dates holds all of another (both inclusive).
-}
covers : { from : Date, to : Date } -> { from : Date, to : Date } -> Bool
covers outer inner =
    Date.toEpochDay outer.from
        <= Date.toEpochDay inner.from
        && Date.toEpochDay inner.to
        <= Date.toEpochDay outer.to


{-| The events by key and in the order given: the first event of a key wins (a
second one is reported by the view, not drawn).
-}
uniqueEvents : List (Prepared id) -> ( Dict String (Prepared id), List (Prepared id) )
uniqueEvents prepared =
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


prepare : Config id msg -> List (Event id) -> List (Prepared id)
prepare config list =
    case config.events of
        Just given ->
            List.map
                (\(Event e) -> { key = Ids.toKey given.ids e.id, id = Just e.id, title = e.title, when = e.when, extra = e.extra })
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


{-| An entry of `TimeGrid.workingHours` that can be drawn: minutes of the day with
`0 <= from < to <= 1440`. The others are left out with a warning.
-}
validWorking : { days : List Time.Weekday, from : Int, to : Int } -> Bool
validWorking w =
    0 <= w.from && w.from < w.to && w.to <= 1440


{-| The keys of `TimeGrid.resourceWorkingHours` that name no resource of
`TimeGrid.resources`, and those named more than once (the first is used), for the
warnings.
-}
resourceHoursMistakes : Config id msg -> { unknown : Bool, twice : Bool }
resourceHoursMistakes config =
    let
        keys =
            List.map .key config.resourceWorkingHours

        known =
            Set.fromList (List.map .key config.resources)
    in
    { unknown = List.any (\k -> not (Set.member k known)) keys
    , twice = Set.size (Set.fromList keys) /= List.length keys
    }


{-| The working stretches of a column (minutes of the day, `from` inclusive, `to`
exclusive): its resource's own entries of `TimeGrid.resourceWorkingHours` when it
has some (none valid on the weekday: off all day), else the valid entries of
`TimeGrid.workingHours`; `Nothing` when neither gives one, so nothing is shaded.
-}
workingOn : Config id msg -> Maybe String -> Date -> Maybe (List { from : Int, to : Int })
workingOn config resource date =
    let
        onDay entries =
            entries
                |> List.filter (\w -> validWorking w && List.any (\d -> Span.weekdayNumber d == Date.weekday date) w.days)
                |> List.map (\w -> { from = w.from, to = w.to })

        own =
            resource
                |> Maybe.andThen (\key -> List.filter (\r -> r.key == key) config.resourceWorkingHours |> List.head)
    in
    case own of
        Just r ->
            Just (onDay r.workingHours)

        Nothing ->
            if List.any validWorking config.workingHours then
                Just (onDay config.workingHours)

            else
                Nothing


{-| The stretches of a slot (`minute` to `minute + slot`) outside the working
stretches, in order, as minutes of the day: none when the slot is all working time,
the whole slot when none of it is. Exact to the minute, so 08:15 shades the first
half of a 30-minute slot.
-}
offParts : Int -> Int -> List { from : Int, to : Int } -> List { from : Int, to : Int }
offParts minute slot working =
    let
        end =
            minute + slot

        clipped =
            working
                |> List.map (\s -> { from = max minute s.from, to = min end s.to })
                |> List.filter (\s -> s.from < s.to)
                |> List.sortBy .from

        step s ( cursor, gaps ) =
            if s.from > cursor then
                ( max cursor s.to, { from = cursor, to = s.from } :: gaps )

            else
                ( max cursor s.to, gaps )

        ( reached, found ) =
            List.foldl step ( minute, [] ) clipped
    in
    List.reverse
        (if reached < end then
            { from = reached, to = end } :: found

         else
            found
        )


{-| How much of a slot is outside working hours.
-}
type Off
    = Working
    | PartlyOff (List { from : Int, to : Int })
    | AllOff


offOf : Maybe (List { from : Int, to : Int }) -> Int -> Int -> Off
offOf working minute slot =
    case working of
        Just open ->
            case offParts minute slot open of
                [] ->
                    Working

                [ one ] ->
                    if one.from == minute && one.to == minute + slot then
                        AllOff

                    else
                        PartlyOff [ one ]

                parts ->
                    PartlyOff parts

        Nothing ->
            Working


{-| The shading of a slot that is partly outside working hours: a vertical gradient
with a band of `--klar-time-grid-off-bg` over each stretch outside, the rest
transparent. Vertical, so the same in a right-to-left page.
-}
offBand : Int -> Int -> List { from : Int, to : Int } -> String
offBand minute slot parts =
    let
        at m =
            String.fromFloat (toFloat ((m - minute) * 100) / toFloat (max 1 slot)) ++ "%"

        step part ( cursor, stops ) =
            ( part.to
            , stops
                ++ (if part.from > cursor then
                        [ "transparent " ++ at cursor ++ " " ++ at part.from ]

                    else
                        []
                   )
                ++ [ "var(--klar-time-grid-off-bg) " ++ at part.from ++ " " ++ at part.to ]
            )

        ( reached, all ) =
            List.foldl step ( minute, [] ) parts
    in
    "linear-gradient(to bottom, "
        ++ String.join ", "
            (all
                ++ (if reached < minute + slot then
                        [ "transparent " ++ at reached ++ " 100%" ]

                    else
                        []
                   )
            )
        ++ ")"


{-| The events that belong in no column: with resources, those with no resource or
one that is not among them (M3). They are not drawn, so the view warns.
-}
unplacedCount : List { key : String, label : String } -> List (Prepared id) -> Int
unplacedCount resources list =
    case resources of
        [] ->
            0

        _ ->
            let
                keys =
                    Set.fromList (List.map .key resources)
            in
            List.filter
                (\p ->
                    case p.extra.resource of
                        Just key ->
                            not (Set.member key keys)

                        Nothing ->
                            True
                )
                list
                |> List.length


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
                                    , extra = p.extra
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
                                    , extra = p.extra
                                    }
                                )
                    )
    in
    bars ++ timed


{-| How many overlap columns a cluster may draw before "+n" takes its last one. Elm
cannot measure the column, so this stands in for the minimum event width: the more
columns the grid has, the narrower each is.
-}
mostColumns : Int -> Int
mostColumns count =
    if count <= 1 then
        6

    else if count <= 3 then
        5

    else if count <= 7 then
        4

    else
        3


{-| The "+n" buttons as stops of the events' roving: not movable, at the time of the
first event they hide (whose time they carry, for the keys that need one).
-}
moreSpots : List Shown -> Dict String (Prepared id) -> List Layout.More -> List Spot
moreSpots columns events more =
    List.filterMap
        (\m ->
            case ( List.drop m.day columns |> List.head, List.head m.keys |> Maybe.andThen (\k -> Dict.get k events) ) of
                ( Just col, Just first ) ->
                    Just
                        { key = Core.moreKey (moreCell col m)
                        , title = "+" ++ String.fromInt (List.length m.keys)
                        , column = m.day
                        , lane = 0
                        , top = m.top
                        , bottom = m.bottom
                        , place = { resource = col.resource, start = Wall.dayStart col.date + m.top, end = Wall.dayStart col.date + m.bottom }
                        , when = first.when
                        , allDay = False
                        , movable = False
                        , extra = first.extra
                        }

                _ ->
                    Nothing
        )
        more


moreCell : Shown -> Layout.More -> Core.Cell
moreCell col m =
    { date = col.date, resource = col.resource, minute = m.top }


{-| The all-day bars first (as they come), then the timed stops by column and top, a
"+n" after the events that start with it.
-}
orderSpots : List Spot -> List Spot
orderSpots spots =
    let
        ( bars, timed ) =
            List.partition .allDay spots

        isMore s =
            if String.startsWith "\u{0001}" s.key then
                1

            else
                0
    in
    bars ++ List.sortBy (\s -> ( ( s.column, s.top ), isMore s, s.key )) timed



-- WARNINGS AND LIVE TEXT


{-| Configuration that is wrong is shown, never guessed silently.
-}
warnings : Frame id msg -> Bool -> Int -> List String
warnings frame duplicates unplaced =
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
        , if unplaced > 0 then
            Just (t.noResource (Format.int frame.locale unplaced))

          else
            Nothing
        , if duplicates then
            Just t.duplicates

          else
            Nothing
        , if List.any (\w -> not (validWorking w)) config.workingHours then
            Just t.badWorkingHours

          else
            Nothing
        , if List.any (\w -> not (validWorking w)) (List.concatMap .workingHours config.resourceWorkingHours) then
            Just t.badResourceWorkingHours

          else
            Nothing
        , if (resourceHoursMistakes config).unknown then
            Just t.unknownWorkingResource

          else
            Nothing
        , if (resourceHoursMistakes config).twice then
            Just t.twiceWorkingResource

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
    Core.liveText frame.locale frame.settings frame.model (remoteText frame settled)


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
        [ Keyed.node "div"
            [ Internal.cls [ "klar-time-grid__all-day" ]
            , Attr.attribute "role" "group"
            , Attr.attribute "aria-label" frame.t.allDayEvents
            ]
            -- the toggle first, so it stays the same element when lanes come and go
            -- and keeps the focus; the bars are keyed by their event (and column, a bar
            -- of a resource being drawn once per day), so the focused one stays itself
            -- when the data changes around it
            (( "\u{0001}toggle", viewAllDayToggle frame )
                :: List.filterMap
                    (\s -> viewSegment frame s |> Maybe.map (\html -> ( segmentKey s, html )))
                    frame.segments
            )
        , Html.div [ Internal.cls [ "klar-time-grid__columns" ] ]
            (List.indexedMap (viewColumn frame) frame.columns)
        ]


{-| The key of an all-day bar in its keyed group.
-}
segmentKey : Segment -> String
segmentKey s =
    s.key ++ "\u{0001}" ++ String.fromInt s.first


{-| The lanes the all-day row shows before "+n more".
-}
allDayLanes : Int
allDayLanes =
    3


{-| "+n more" under the first lanes of the all-day row when more lanes are needed, and
"Show fewer" when they are all shown: a plain button (`aria-expanded`) in a lane of
its own over all columns. It is a Tab stop of its own, drawn only when needed.
-}
viewAllDayToggle : Frame id msg -> Html msg
viewAllDayToggle frame =
    case frame.allDayToggle of
        Just hidden ->
            Html.button
                [ Attr.type_ "button"
                , Attr.id (Core.allDayToggleId frame.model.id)
                , Internal.cls [ "klar-time-grid__all-day-toggle" ]
                , Internal.styleVars [ ( "grid-row", String.fromInt frame.lanes ) ]
                , Attr.attribute "aria-expanded"
                    (if frame.model.allDayOpen then
                        "true"

                     else
                        "false"
                    )
                , Events.onClick (frame.toMsg (LayoutMsg Core.ToggleAllDay))
                ]
                [ Html.text
                    (if frame.model.allDayOpen then
                        frame.t.fewerAllDay

                     else
                        frame.t.moreAllDay hidden
                    )
                ]

        Nothing ->
            Html.text ""


{-| A column's events, keyed by their event key (H1): when the application's data
changes (an event inserted earlier, a poll, a pending draft), the focused event stays
the same element instead of being patched into its neighbour, so focus and a keyboard
grab stay on the held event. The preview and the now line have fixed keys.
-}
viewColumn : Frame id msg -> Int -> Shown -> Html msg
viewColumn frame c col =
    Keyed.node "div"
        [ Internal.cls [ "klar-time-grid__column" ]
        , Attr.attribute "role" "group"
        , Attr.attribute "aria-label" (columnLabel frame col)
        , Attr.attribute "data-column" (String.fromInt c)
        ]
        (List.filterMap
            (\pl ->
                if pl.piece.day == c then
                    viewPiece frame pl |> Maybe.map (\html -> ( pl.piece.key, html ))

                else
                    Nothing
            )
            frame.placed
            ++ List.filterMap
                (\m ->
                    if m.day == c then
                        Just ( Core.moreKey (moreCell col m), viewMore frame col m )

                    else
                        Nothing
                )
                frame.more
            ++ [ ( "\u{0001}preview", viewPreview frame c ), ( "\u{0001}edge", viewEdge frame c ), ( "\u{0001}now", viewNow frame c col ) ]
        )


{-| The note of a pointer's move held past the first or last column shown
(`Core.NoteEdge`), drawn beside where the event would land: a mouse held there shows
the next period, a finger or a pen drops the event on the edge and moves it on in the
next period (`Core.edgeText`). Hidden from assistive technology, which hears the same
text from the live region. (The keyboard goes on into the next period, `GrabCarry`.)
-}
viewEdge : Frame id msg -> Int -> Html msg
viewEdge frame c =
    let
        held =
            case frame.model.drag of
                Core.Dragging d ->
                    case d.target of
                        Just (Drag.Placing place) ->
                            Just place

                        _ ->
                            Nothing

                _ ->
                    Nothing
    in
    case ( Core.edgeOf frame.model.note, held ) of
        ( Just later, Just place ) ->
            if placeColumn frame place == Just c then
                let
                    top =
                        clamp frame.hours.from frame.hours.to (Wall.minuteOfDay place.start)

                    bottom =
                        clamp top frame.hours.to (top + (place.end - place.start))

                    -- under an event in the upper half of the hours shown, so it is
                    -- never lifted under the sticky header; above one in the lower half
                    below =
                        2 * (top - frame.hours.from) < frame.hours.to - frame.hours.from
                in
                Html.div
                    [ Internal.cls
                        [ "klar-time-grid__edge-hint"
                        , flag later "klar-time-grid__edge-hint--end"
                        , flag below "klar-time-grid__edge-hint--below"
                        ]
                    , Attr.attribute "aria-hidden" "true"
                    , Internal.styleVars
                        [ ( "--klar-time-grid-top", slots frame (top - frame.hours.from) )
                        , ( "--klar-time-grid-size", slots frame (max frame.slot (bottom - top)) )
                        ]
                    ]
                    [ Html.text (Core.edgeText frame.locale later (Core.holdsAtEdge frame.model)) ]

            else
                Html.text ""

        _ ->
            Html.text ""


{-| The index of the column a place is in (its day, and its resource with resources).
-}
placeColumn : Frame id msg -> Core.Place -> Maybe Int
placeColumn frame place =
    let
        day =
            Wall.dayOf place.start

        withResources =
            frame.config.resources /= []
    in
    frame.columns
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, col ) -> col.date == day && (not withResources || col.resource == place.resource))
        |> List.head
        |> Maybe.map Tuple.first


{-| A "+n" button in the last overlap column a cluster may draw, over the time of the
events it hides. It is a stop of the events' roving (`moreSpots`); Enter, Space or a
click opens a list of the hidden events (a popup: focused on open, Escape or a click
away closes it and focus goes back to the button, Tab closes it and goes on). Picking
an event in the list opens it (`onOpen`) and closes the list without moving the focus,
so what the application opened keeps it.
-}
viewMore : Frame id msg -> Shown -> Layout.More -> Html msg
viewMore frame col m =
    let
        model =
            frame.model

        cell =
            moreCell col m

        key =
            Core.moreKey cell

        open =
            model.overflow == Just cell

        count =
            List.length m.keys

        hidden =
            List.filterMap (\k -> Dict.get k frame.events) m.keys

        spot =
            Dict.get key frame.spotOf

        navigation =
            case spot of
                Just s ->
                    List.map (Tuple.mapSecond frame.toMsg) (Core.eventKeys frame.context model s)

                Nothing ->
                    []

        listLabel =
            frame.t.moreEvents count ++ ", " ++ Core.dayLabel frame.locale col.date ++ " " ++ clock m.top ++ "–" ++ clock m.bottom
    in
    Html.div
        [ Internal.cls [ "klar-anchor", "klar-time-grid__more" ]
        , Internal.styleVars
            [ ( "--klar-time-grid-top", slots frame (m.top - frame.hours.from) )
            , ( "--klar-time-grid-size", slots frame (max frame.slot (m.bottom - m.top)) )
            , ( "--klar-time-grid-x", fraction m.column m.columns )
            , ( "--klar-time-grid-w", fraction 1 m.columns )
            ]
        ]
        [ Html.button
            [ Attr.type_ "button"
            , Attr.id (Core.eventDomId model.id key)
            , Internal.cls [ "klar-time-grid__more-button" ]
            , Attr.tabindex
                (if frame.eventStop == Just key then
                    0

                 else
                    -1
                )
            , Attr.attribute "aria-label" listLabel
            , Attr.attribute "aria-haspopup" "dialog"
            , Attr.attribute "aria-expanded"
                (if open then
                    "true"

                 else
                    "false"
                )
            , Events.onFocus (frame.toMsg (GrabMsg (Core.EventFocus key)))
            , Events.onClick (frame.toMsg (LayoutMsg (Core.OpenOverflow cell)))
            , onVisualKeys navigation
            ]
            [ Html.text ("+" ++ String.fromInt count) ]
        , if open then
            Html.div
                [ Internal.cls [ "klar-layer" ]
                , Events.onClick (frame.toMsg (LayoutMsg Core.CloseOverflow))
                , Event.preventDefaultOn "keydown" (Focus.escape (Core.moreListId model.id) (frame.toMsg (LayoutMsg Core.CloseOverflow)))
                ]
                [ Html.div
                    [ Internal.cls [ "klar-popup", "klar-time-grid__more-list" ]
                    , Attr.id (Core.moreListId model.id)
                    , Attr.tabindex -1
                    , Attr.attribute "role" "dialog"
                    , Attr.attribute "aria-label" listLabel
                    , focusLeft (Core.moreListId model.id) (frame.toMsg (LayoutMsg Core.LeaveOverflow))
                    ]
                    [ Html.ul [ Internal.cls [ "klar-time-grid__more-items" ] ]
                        (List.map
                            (\p ->
                                -- a pick opens the event (the button's `onOpen`), then
                                -- closes the list here without taking the focus back, and
                                -- stops the click before the layer, whose close would
                                -- focus "+n" one frame later and take the focus from
                                -- whatever the application opened (with no `onOpen`
                                -- nothing opens, and the focus goes back to "+n")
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
                                        , Internal.cls [ "klar-time-grid__more-item", flag p.extra.cancelled "klar-time-grid__more-item--cancelled" ]
                                        , Attr.attribute "aria-label" (eventLabel frame p False)
                                        , Internal.attrMaybe Events.onClick (openMsg frame.config p)
                                        ]
                                        [ Html.span [ Internal.cls [ "klar-time-grid__event-title" ] ] [ Html.text p.title ]
                                        , Html.span [ Internal.cls [ "klar-time-grid__event-time" ] ]
                                            [ Html.text
                                                (case p.when of
                                                    TimedAt w ->
                                                        Core.timeText frame.settings w.start ++ "–" ++ Core.timeText frame.settings w.end

                                                    AllDayOn _ ->
                                                        ""
                                                )
                                            ]
                                        ]
                                    ]
                            )
                            hidden
                        )
                    ]
                ]

          else
            Html.text ""
        ]


{-| Sends `msg` when the focus leaves the element with the id for one outside it (Tab);
a click away has no related target and is the layer's.
-}
focusLeft : String -> msg -> Html.Attribute msg
focusLeft ownerId msg =
    Event.on "focusout"
        (Decode.field "relatedTarget" (Decode.nullable (Focus.isInside ownerId))
            |> Decode.andThen
                (\found ->
                    case found of
                        Just False ->
                            Decode.succeed msg

                        _ ->
                            Decode.fail "focus stays inside"
                )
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
                    eventButton frame
                        p
                        (classes ++ [ "klar-time-grid__event--timed" ])
                        position
                        (piece.continuesAfter || piece.continuesBefore)
                        -- the end is in this piece and can be taken by its handle
                        (not piece.continuesAfter && not piece.cutBottom && piece.edge == Layout.Inside)
                        shownTime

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
                                    -- from where it is laid out: where it was, or where a
                                    -- carry brought it into the shown period
                                    (Date.toEpochDay (Wall.dayOf g.to.start) - Date.toEpochDay (Wall.dayOf (anchorOf g).start))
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
                    eventButton frame p classes position (segment.continuesAfter || segment.continuesBefore) False ""

                else
                    Html.div
                        [ Internal.cls (classes ++ [ "klar-time-grid__event--piece" ])
                        , position
                        , Attr.attribute "aria-hidden" "true"
                        , Attr.attribute "data-key" p.key
                        ]
                        (eventContent frame p "")
            )


eventButton : Frame id msg -> Prepared id -> List String -> Html.Attribute msg -> Bool -> Bool -> String -> Html msg
eventButton frame p classes position continues endShown shownTime =
    let
        model =
            frame.model

        spot =
            Dict.get p.key frame.spotOf

        handle =
            -- the pointer's resize handle (a press on it is read by the body's handler)
            if endShown && (Maybe.map .movable spot == Just True) then
                [ Html.span [ Internal.cls [ "klar-time-grid__handle" ], Attr.attribute "aria-hidden" "true" ] [] ]

            else
                []

        internalKeys =
            case spot of
                Just s ->
                    List.map (Tuple.mapSecond frame.toMsg) (Core.eventKeys frame.context model s)

                Nothing ->
                    []

        openKeys =
            case ( openMsg frame.config p, model.grab ) of
                ( Just open, Nothing ) ->
                    [ ( "Enter", open ) ]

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
        , Internal.attrMaybe Events.onClick (openMsg frame.config p)
        , onVisualKeys (internalKeys ++ openKeys)
        ]
        (eventContent frame p shownTime ++ handle)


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
    , flag p.extra.cancelled "klar-time-grid__event--cancelled"
    , flag p.extra.pending "klar-time-grid__event--pending"
    , flag (p.extra.locked || frame.config.readOnly) "klar-time-grid__event--locked"
    , flag (Maybe.map .key frame.model.grab == Just p.key) "klar-time-grid__event--grabbed"
    , flag (draggedKey frame.model == Just p.key) "klar-time-grid__event--dragged"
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
    , flag p.extra.cancelled t.cancelled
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



-- POINTER


dragging : Model -> Bool
dragging model =
    case model.drag of
        Core.Dragging _ ->
            True

        _ ->
            False


{-| The event a pointer drag holds, drawn dimmed where it was.
-}
draggedKey : Model -> Maybe String
draggedKey model =
    case model.drag of
        Core.Dragging d ->
            case d.press.gesture of
                Drag.Moving key ->
                    Just key

                Drag.Resizing key ->
                    Just key

                Drag.Creating ->
                    Nothing

        _ ->
            Nothing


{-| The body's pointer handlers: one delegated `pointerdown` always, and while a
press or a drag goes on the moves, the release, the scroll of the body (so the drag
stays under the pointer), Escape and `pointercancel`. A finger's or a pen's press
also keeps the long press from opening a context menu, and once it drags, keeps the
finger from scrolling (the `touchmove` handler is there from the press on, so the
browser knows of it before the finger moves).
-}
pointerHooks : Frame id msg -> List (Html.Attribute msg)
pointerHooks frame =
    let
        toMsg =
            frame.toMsg

        send m =
            toMsg (DragMsg m)
    in
    Event.on "pointerdown" (pressDecoder frame |> Decode.map toMsg)
        :: (case frame.model.drag of
                Core.Idle ->
                    []

                Core.Pressed press ->
                    tracking send ++ touchHooks frame press False

                Core.Dragging d ->
                    tracking send ++ touchHooks frame d.press True
           )


tracking : (Core.DragMsg -> msg) -> List (Html.Attribute msg)
tracking send =
    [ Event.on "pointermove" (Decode.map (send << Core.DragMove) sampleDecoder)
    , Event.on "pointerup" (Decode.map (send << Core.DragRelease) sampleDecoder)
    , Event.on "pointercancel" (Decode.succeed (send Core.DragCancel))
    , Event.on "scroll" (Decode.map (send << Core.DragScroll) scrollDecoder)
    , Internal.onKeys [ ( "Escape", send Core.DragCancel ) ]
    ]


touchHooks : Frame id msg -> Drag.Press -> Bool -> List (Html.Attribute msg)
touchHooks frame press lifted =
    if Drag.waitsForLongPress press then
        [ Event.preventDefaultOn "contextmenu" (Decode.succeed ( frame.toMsg NoOp, True ))
        , Event.preventDefaultOn "touchmove"
            (if lifted then
                Decode.succeed ( frame.toMsg NoOp, True )

             else
                Decode.fail "a finger that has not been held still scrolls"
            )
        ]

    else
        []


{-| Where the pointer is and how far the body is scrolled (`currentTarget` is the
body, which holds the handlers).
-}
sampleDecoder : Decoder Drag.Sample
sampleDecoder =
    Decode.map3 Drag.Sample
        (Decode.map2 Drag.Point (Decode.field "clientX" Decode.float) (Decode.field "clientY" Decode.float))
        (Decode.oneOf [ Decode.field "currentTarget" scrollDecoderOf, Decode.succeed { x = 0, y = 0 } ])
        (Decode.oneOf [ Decode.field "buttons" Decode.int, Decode.succeed 1 ])


scrollDecoder : Decoder Drag.Point
scrollDecoder =
    Decode.field "currentTarget" scrollDecoderOf


scrollDecoderOf : Decoder Drag.Point
scrollDecoderOf =
    Decode.map2 Drag.Point (Decode.field "scrollLeft" Decode.float) (Decode.field "scrollTop" Decode.float)


{-| What a press landed on, read by walking up from its target.
-}
type Hit
    = HitCell { column : Int, minute : Int, width : Float, height : Float }
    | HitEvent { key : String, handle : Bool, x : Float, y : Float, column : Int, width : Float, height : Float }


{-| A press of the primary button on a slot cell (create), on an event (move) or on
its handle (resize). Anything else fails, so its click does what it always does: an
all-day bar, a piece of an event that began on an earlier day, a mark at the edge of
the shown hours, a skipped slot, an event that may not be moved, any slot when the
grid is read only.
-}
pressDecoder : Frame id msg -> Decoder Msg
pressDecoder frame =
    Decode.map5
        (\pointer primary sample offset hit ->
            if primary then
                pressOf frame pointer sample offset hit

            else
                Nothing
        )
        (Decode.field "pointerType" Decode.string)
        (Decode.map2 (\button primary -> button == 0 && primary)
            (Decode.field "button" Decode.int)
            (Decode.oneOf [ Decode.field "isPrimary" Decode.bool, Decode.succeed True ])
        )
        sampleDecoder
        (Decode.map2 Drag.Point (Decode.field "offsetX" Decode.float) (Decode.field "offsetY" Decode.float))
        (Decode.field "target" (hitDecoder 0 { x = 0, y = 0 } False))
        |> Decode.map2 (\rtl -> Maybe.map (\p -> { p | rtl = rtl }))
            (Decode.oneOf [ Decode.field "currentTarget" (rtlDecoder 0), Decode.succeed False ])
        |> Decode.andThen
            (\press ->
                case press of
                    Just p ->
                        Decode.succeed (DragMsg (Core.DragPress p))

                    Nothing ->
                        Decode.fail "not a press the grid takes"
            )


{-| Walks up from the pressed element to a slot cell (only the cell itself: its
`offsetX`/`offsetY` are the press's) or an event button, adding up the offsets of the
elements passed (each one's `offsetParent` is the next: the button is positioned), so
the press's place inside the column is known without measuring the page.
-}
hitDecoder : Int -> Drag.Point -> Bool -> Decoder Hit
hitDecoder depth acc handle =
    Decode.map2 Tuple.pair
        (Decode.oneOf [ Decode.field "className" Decode.string, Decode.succeed "" ] |> Decode.map String.words)
        (Decode.map2 Drag.Point (numberField "offsetLeft") (numberField "offsetTop"))
        |> Decode.andThen
            (\( classes, own ) ->
                let
                    has name =
                        List.member name classes
                in
                if has "klar-time-grid__cell" then
                    if depth == 0 then
                        Decode.map4 (\column minute width height -> HitCell { column = column, minute = minute, width = width, height = height })
                            (intData "column")
                            (intData "minute")
                            (Decode.field "offsetWidth" Decode.float)
                            (Decode.field "offsetHeight" Decode.float)

                    else
                        Decode.fail "inside a cell"

                else if has "klar-time-grid__event" then
                    if List.any has [ "klar-time-grid__event--piece", "klar-time-grid__event--mark", "klar-time-grid__event--bar" ] then
                        Decode.fail "not an event the pointer moves"

                    else
                        Decode.map4
                            (\key column width height ->
                                HitEvent
                                    { key = key
                                    , handle = handle
                                    , x = acc.x + own.x
                                    , y = acc.y + own.y
                                    , column = column
                                    , width = width
                                    , height = height
                                    }
                            )
                            (Decode.at [ "dataset", "key" ] Decode.string)
                            (Decode.field "parentElement" (intData "column"))
                            (Decode.at [ "parentElement", "offsetWidth" ] Decode.float)
                            (Decode.at [ "parentElement", "offsetHeight" ] Decode.float)

                else if depth < 4 then
                    Decode.field "parentElement"
                        (Decode.lazy (\_ -> hitDecoder (depth + 1) { x = acc.x + own.x, y = acc.y + own.y } (handle || has "klar-time-grid__handle")))

                else
                    Decode.fail "not in the grid"
            )


{-| Where a held event is laid out: where it was, or where the keyboard carried it into
the shown period (`Core.Away`). It is drawn where it would go, shifted from there.
-}
anchorOf : Core.Grab -> Core.Place
anchorOf g =
    case g.away of
        Just away ->
            away.at

        Nothing ->
            g.from


{-| Key bindings (as `Internal.onKeys`) whose Left and Right follow the screen: the
bindings name them in the columns' order (Right is the next column, a later day), and
in a right-to-left page, where the first column is on the right, ArrowLeft is read as
ArrowRight and ArrowRight as ArrowLeft (the WAI-ARIA grid practice; a pointer drag
follows the page the same way, `Drag.Press.rtl`). The direction is read at each
Left or Right from the focused element up (`rtlDecoder`), so a page that changes its
`dir` is followed at once.
-}
onVisualKeys : List ( String, msg ) -> Html.Attribute msg
onVisualKeys bindings =
    Event.preventDefaultOn "keydown"
        (Internal.keyEvent
            |> Decode.andThen
                (\event ->
                    if event.key == "ArrowLeft" || event.key == "ArrowRight" then
                        Decode.oneOf [ Decode.field "currentTarget" (rtlDecoder 0), Decode.succeed False ]
                            |> Decode.map
                                (\rtl ->
                                    if rtl then
                                        { event | key = mirroredArrow event.key }

                                    else
                                        event
                                )

                    else
                        Decode.succeed event
                )
            |> Decode.andThen
                (\event ->
                    case Internal.binding event bindings of
                        Just msg ->
                            Decode.succeed ( msg, True )

                        Nothing ->
                            Decode.fail "unhandled key"
                )
        )


mirroredArrow : String -> String
mirroredArrow key =
    if key == "ArrowLeft" then
        "ArrowRight"

    else
        "ArrowLeft"


{-| Whether the grid is drawn right to left: the `dir` attribute of the nearest element
from the body up that has one (`rtl` or `ltr`; `auto` and none go on up). Read once,
at a press, and at each Left or Right (`onVisualKeys`).
-}
rtlDecoder : Int -> Decoder Bool
rtlDecoder depth =
    Decode.oneOf [ Decode.field "dir" Decode.string, Decode.succeed "" ]
        |> Decode.andThen
            (\dir ->
                if String.toLower dir == "rtl" then
                    Decode.succeed True

                else if String.toLower dir == "ltr" || depth >= 60 then
                    Decode.succeed False

                else
                    Decode.oneOf
                        [ Decode.field "parentElement" (Decode.lazy (\_ -> rtlDecoder (depth + 1)))
                        , Decode.succeed False
                        ]
            )


numberField : String -> Decoder Float
numberField name =
    Decode.oneOf [ Decode.field name Decode.float, Decode.succeed 0 ]


intData : String -> Decoder Int
intData name =
    Decode.at [ "dataset", name ] Decode.string
        |> Decode.andThen
            (\text ->
                case String.toInt text of
                    Just n ->
                        Decode.succeed n

                    Nothing ->
                        Decode.fail ("data-" ++ name ++ " is not a number")
            )


pressOf : Frame id msg -> String -> Drag.Sample -> Drag.Point -> Hit -> Maybe Drag.Press
pressOf frame pointer sample offset hit =
    let
        press gesture column within width height place length =
            { gesture = gesture
            , pointer = pointer
            , at = sample
            , column = column
            , rtl = False
            , period = 0
            , inColumn = within
            , columnWidth = width
            , slotHeight = height
            , place = place
            , length = length
            , columns = frame.context.columns
            , slot = frame.slot
            , hours = frame.hours
            , zone = frame.zone
            }
    in
    case hit of
        HitCell cell ->
            if frame.config.readOnly || frame.context.skipped cell.column cell.minute || cell.column >= List.length frame.columns then
                Nothing

            else
                Just
                    (press Drag.Creating
                        cell.column
                        { x = offset.x, y = toFloat ((cell.minute - frame.hours.from) // frame.slot) * cell.height + offset.y }
                        cell.width
                        cell.height
                        Nothing
                        0
                    )

        HitEvent event ->
            frame.context.spots
                |> List.filter (\s -> s.key == event.key && s.movable && not s.allDay && s.column == event.column)
                |> List.head
                |> Maybe.map
                    (\spot ->
                        press
                            (if event.handle then
                                Drag.Resizing spot.key

                             else
                                Drag.Moving spot.key
                            )
                            event.column
                            { x = event.x + offset.x, y = event.y + offset.y }
                            event.width
                            (event.height / toFloat (max 1 (List.length frame.rows)))
                            (Just spot.place)
                            (case spot.when of
                                TimedAt w ->
                                    Time.posixToMillis w.end - Time.posixToMillis w.start

                                AllDayOn _ ->
                                    0
                            )
                    )


{-| The window layer of a mouse drag: one cursor and no text selection over the whole
page, and the moves and the release over it reach the body's handlers. A finger keeps
its events on the element it touched, so it has no layer. Always a child of the body
(an empty text when not dragging), so the canvas before it is never rebuilt.
-}
viewLayer : Frame id msg -> Html msg
viewLayer frame =
    case frame.model.drag of
        Core.Dragging d ->
            if Drag.waitsForLongPress d.press then
                Html.text ""

            else
                Html.div
                    [ Internal.cls
                        [ "klar-time-grid__layer"
                        , case d.press.gesture of
                            Drag.Creating ->
                                "klar-time-grid__layer--create"

                            Drag.Moving _ ->
                                ""

                            Drag.Resizing _ ->
                                "klar-time-grid__layer--resize"
                        ]
                    , Attr.attribute "aria-hidden" "true"
                    ]
                    []

        _ ->
            Html.text ""


{-| Where a pointer move or resize would land, in the column it would land in, with
its time; the event itself stays dimmed where it is until the application moves it.
Create needs none: its selection is drawn on the cells.
-}
viewPreview : Frame id msg -> Int -> Html msg
viewPreview frame c =
    case frame.model.drag of
        Core.Dragging d ->
            case d.target of
                Just (Drag.Placing place) ->
                    let
                        day =
                            Wall.dayOf place.start

                        withResources =
                            frame.config.resources /= []

                        here =
                            List.drop c frame.columns
                                |> List.head
                                |> Maybe.map (\col -> col.date == day && (not withResources || col.resource == place.resource))
                                |> Maybe.withDefault False

                        top =
                            clamp frame.hours.from frame.hours.to (Wall.minuteOfDay place.start)

                        bottom =
                            clamp top frame.hours.to (top + (place.end - place.start))

                        times =
                            Drag.when d.press (Drag.Placing place)
                    in
                    if here then
                        Html.div
                            [ Internal.cls [ "klar-time-grid__preview" ]
                            , Attr.attribute "aria-hidden" "true"
                            , Internal.styleVars
                                [ ( "--klar-time-grid-top", slots frame (top - frame.hours.from) )
                                , ( "--klar-time-grid-size", slots frame (max frame.slot (bottom - top)) )
                                ]
                            ]
                            [ Html.span [ Internal.cls [ "klar-time-grid__event-time" ] ]
                                [ Html.text (Core.timeText frame.settings times.start ++ "–" ++ Core.timeText frame.settings times.end) ]
                            ]

                    else
                        Html.text ""

                _ ->
                    Html.text ""

        _ ->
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
        , Attr.attribute "aria-rowcount"
            (String.fromInt
                (2
                    + List.length frame.rows
                    + (if frame.split then
                        1

                       else
                        0
                      )
                )
            )
        , Attr.attribute "aria-colcount" (String.fromInt (1 + List.length frame.columns))
        , Attr.attribute "aria-describedby" (Core.helpId model.id)
        , Internal.attrIf frame.config.readOnly (Attr.attribute "aria-readonly" "true")
        , Internal.cls [ "klar-time-grid__grid" ]
        , Event.on "focusin" (focusedCell frame |> Decode.map frame.toMsg)
        , -- Tab, or a click on another control, drops a keyboard selection: it is
          -- not drawn on after the focus left, and a later Enter does not create it.
          -- Focus that leaves the window (no related target) keeps it.
          Internal.attrIf (model.selection /= Nothing && not (dragging model))
            (focusLeft (Core.gridId model.id) (frame.toMsg (SlotMsg Core.SlotCancel)))
        ]
        (viewHead frame :: viewAllDayRow frame :: viewRows frame)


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
    if frame.split then
        viewSplitHead frame

    else
        viewOneRowHead frame


{-| The header of resources over more than one day: a sticky `rowgroup` of two rows,
the days (each a `columnheader` with `aria-colspan` over its resources, and
`aria-colindex` so the columns line up for a screen reader) over the resources (one
`columnheader` per column, `aria-colindex` from 2). The corner spans both rows
(`aria-rowspan`). A day's first column is marked, so the days stand apart.
-}
viewSplitHead : Frame id msg -> Html msg
viewSplitHead frame =
    let
        perDay =
            max 1 (List.length frame.config.resources)
    in
    Html.div
        [ Attr.attribute "role" "rowgroup"
        , Attr.id (Core.headId frame.model.id)
        , Internal.cls [ "klar-time-grid__head", "klar-time-grid__head--split" ]
        ]
        [ Html.div [ Attr.attribute "role" "row", Internal.cls [ "klar-time-grid__head-row", "klar-time-grid__head-row--days" ] ]
            (Html.div
                [ Attr.id (Core.cornerId frame.model.id)
                , Attr.attribute "role" "columnheader"
                , Attr.attribute "aria-colindex" "1"
                , Attr.attribute "aria-rowspan" "2"
                , Internal.cls [ "klar-time-grid__corner" ]
                ]
                [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text frame.t.time ] ]
                :: List.indexedMap
                    (\d date ->
                        let
                            isToday =
                                frame.today == Just date
                        in
                        Html.div
                            [ Attr.attribute "role" "columnheader"
                            , Attr.attribute "aria-colindex" (String.fromInt (2 + d * perDay))
                            , Attr.attribute "aria-colspan" (String.fromInt perDay)
                            , Internal.cls
                                [ "klar-time-grid__day"
                                , "klar-time-grid__day--span"
                                , flag isToday "klar-time-grid__day--today"
                                ]
                            , Internal.styleVars [ ( "grid-column", "span " ++ String.fromInt perDay ) ]
                            , Internal.attrIf isToday (Attr.attribute "aria-current" "date")
                            ]
                            [ Html.span [ Internal.cls [ "klar-time-grid__day-name" ], Attr.attribute "aria-hidden" "true" ]
                                [ Html.text (Locale.weekdayShort frame.locale (Date.weekday date)) ]
                            , Html.span [ Internal.cls [ "klar-time-grid__day-number" ], Attr.attribute "aria-hidden" "true" ]
                                [ Html.text (String.fromInt (Date.day date)) ]
                            , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (Core.dayLabel frame.locale date) ]
                            ]
                    )
                    frame.days
            )
        , Html.div [ Attr.attribute "role" "row", Internal.cls [ "klar-time-grid__head-row", "klar-time-grid__head-row--resources" ] ]
            (List.indexedMap
                (\c col ->
                    Html.div
                        [ Attr.attribute "role" "columnheader"
                        , Attr.attribute "aria-colindex" (String.fromInt (2 + c))
                        , Internal.cls
                            [ "klar-time-grid__resource-head"
                            , flag (c > 0 && modBy perDay c == 0) "klar-time-grid__resource-head--day-start"
                            , flag (frame.today == Just col.date) "klar-time-grid__resource-head--today"
                            ]
                        ]
                        -- the day too, for header navigation that skips aria-colspan
                        [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (Core.dayLabel frame.locale col.date ++ ", ") ]
                        , Html.text (Maybe.withDefault "" col.label)
                        ]
                )
                frame.columns
            )
        ]


viewOneRowHead : Frame id msg -> Html msg
viewOneRowHead frame =
    Html.div [ Attr.id (Core.headId frame.model.id), Attr.attribute "role" "row", Internal.cls [ "klar-time-grid__head" ] ]
        (Html.div [ Attr.id (Core.cornerId frame.model.id), Attr.attribute "role" "columnheader", Internal.cls [ "klar-time-grid__corner" ] ]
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


{-| The all-day row of the grid: a row header and one empty cell per column, under
the all-day bars of the events layer. The cells are not focusable: the arrows never
reach them, so a click must not leave the focus on a cell with no name and no keys.
-}
viewAllDayRow : Frame id msg -> Html msg
viewAllDayRow frame =
    Html.div [ Attr.attribute "role" "row", Internal.cls [ "klar-time-grid__row", "klar-time-grid__row--all-day" ] ]
        (Html.div [ Attr.attribute "role" "rowheader", Internal.cls [ "klar-time-grid__time", "klar-time-grid__time--all-day" ] ]
            [ Html.text frame.t.allDay ]
            :: List.indexedMap
                (\c col ->
                    Html.div
                        [ Attr.attribute "role" "gridcell"
                        , Internal.cls
                            [ "klar-time-grid__cell"
                            , "klar-time-grid__cell--all-day"
                            , flag (frame.today == Just col.date) "klar-time-grid__cell--today"
                            , flag (frame.split && c > 0 && modBy (max 1 (List.length frame.config.resources)) c == 0) "klar-time-grid__cell--day-start"
                            ]
                        ]
                        []
                )
                frame.columns
        )


{-| The slot rows, each drawn lazily from plain values only (`slotRow`): the grid's
id, the columns as one text (`columnsKey`), the words of a cell that does not exist,
the row's minute, the column of a selection that covers it and the column of the Tab
stop with its label. So a pointer move, the events' data or a gesture on the events
draws none of the (up to 3 000) cells again: a row is drawn again only when one of
those values changes. The row of the Tab stop also takes the stop's keys, which are
new on every view, so it is always drawn again. Every row is the same kind of node (a
lazy one), so a row that gets or loses the Tab stop is patched, not replaced, and the
focused cell keeps the focus.
-}
viewRows : Frame id msg -> List (Html msg)
viewRows frame =
    let
        model =
            frame.model

        columnsKey =
            columnsKeyOf frame

        indexOf cell =
            frame.columns
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, col ) -> col.date == cell.date && col.resource == cell.resource)
                |> List.head
                |> Maybe.map Tuple.first

        selection =
            model.selection
                |> Maybe.andThen
                    (\s ->
                        indexOf s.anchor
                            |> Maybe.map
                                (\c ->
                                    { column = c
                                    , from = min s.anchor.minute s.end.minute
                                    , to = max s.anchor.minute s.end.minute
                                    }
                                )
                    )

        stop =
            frame.slotStop
                |> Maybe.andThen (\cell -> indexOf cell |> Maybe.map (\c -> ( c, cell )))

        plain minute selectedColumn =
            Lazy.lazy8 slotRow Nothing model.id columnsKey frame.t.doesNotExist minute selectedColumn -1 ""
    in
    List.map
        (\minute ->
            let
                selectedColumn =
                    case selection of
                        Just s ->
                            if s.from <= minute && minute <= s.to then
                                s.column

                            else
                                -1

                        Nothing ->
                            -1
            in
            case stop of
                Just ( c, cell ) ->
                    if cell.minute == minute then
                        Lazy.lazy8 slotRow
                            (Just (onVisualKeys (List.map (Tuple.mapSecond frame.toMsg) (Core.slotKeys frame.context model cell))))
                            model.id
                            columnsKey
                            frame.t.doesNotExist
                            minute
                            selectedColumn
                            c
                            (cellLabel frame c cell)

                    else
                        plain minute selectedColumn

                Nothing ->
                    plain minute selectedColumn
        )
        frame.rows


{-| The columns as one plain text for the lazy rows, a word per column: the part of
a cell id that names it (`Core.columnIdPart`, with no space, comma, colon or slash),
`1` when it is today, the stretches of its day that do not exist
(`from:to/from:to`), `1` when it is the first column of a day after another in a split
header, the working stretches of its day and resource (`*` when nothing is shaded,
`workingOn`), and the slot length, separated by commas.
-}
columnsKeyOf : Frame id msg -> String
columnsKeyOf frame =
    let
        perDay =
            max 1 (List.length frame.config.resources)
    in
    frame.columns
        |> List.indexedMap
            (\c col ->
                Core.columnIdPart col.date col.resource
                    ++ ","
                    ++ (if frame.today == Just col.date then
                            "1"

                        else
                            "0"
                       )
                    ++ ","
                    ++ stretches (Dict.get c frame.skippedRanges |> Maybe.withDefault [])
                    ++ ","
                    ++ (if frame.split && c > 0 && modBy perDay c == 0 then
                            "1"

                        else
                            "0"
                       )
                    ++ ","
                    ++ (case workingOn frame.config col.resource col.date of
                            Just working ->
                                stretches working

                            Nothing ->
                                "*"
                       )
                    ++ ","
                    ++ String.fromInt frame.slot
            )
        |> String.join " "


{-| Stretches of minutes as plain text for `columnsKeyOf`: `from:to/from:to`.
-}
stretches : List { from : Int, to : Int } -> String
stretches list =
    list
        |> List.map (\r -> String.fromInt r.from ++ ":" ++ String.fromInt r.to)
        |> String.join "/"


{-| The stretches of `stretches` read back; text that is not one is left out.
-}
readStretches : String -> List { from : Int, to : Int }
readStretches text =
    text
        |> String.split "/"
        |> List.filterMap
            (\stretch ->
                case List.map String.toInt (String.split ":" stretch) of
                    [ Just from, Just to ] ->
                        Just { from = from, to = to }

                    _ ->
                        Nothing
            )


{-| A slot row from plain values (see `viewRows`): `keys` are the keys of the Tab stop
when it is in this row, in column `stopColumn` with its label; `selectedColumn` is
the column whose cell in this row is selected (`-1` for none). The cells have no
handlers of their own: focus is followed by the grid's `focusin` and a press by the
body's `pointerdown`.
-}
slotRow : Maybe (Html.Attribute msg) -> String -> String -> String -> Int -> Int -> Int -> String -> Html msg
slotRow keys gridDomId columnsKey doesNotExist minute selectedColumn stopColumn stopLabel =
    let
        hour =
            modBy 60 minute == 0

        columns =
            if String.isEmpty columnsKey then
                []

            else
                String.split " " columnsKey
    in
    Html.div
        [ Attr.attribute "role" "row"
        , Attr.id (Core.rowId gridDomId minute)
        , Internal.cls [ "klar-time-grid__row", flag hour "klar-time-grid__row--hour" ]
        ]
        (Html.div [ Attr.attribute "role" "rowheader", Internal.cls [ "klar-time-grid__time", flag (not hour) "klar-time-grid__time--minor" ] ]
            [ if hour then
                Html.text (clock minute)

              else
                Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (clock minute) ]
            ]
            :: List.indexedMap
                (\c word ->
                    let
                        parts =
                            String.split "," word

                        part i =
                            List.drop i parts |> List.head |> Maybe.withDefault ""

                        skipped =
                            List.any (\r -> r.from <= minute && minute < r.to) (readStretches (part 2))

                        off =
                            if part 4 == "*" then
                                Working

                            else
                                offOf (Just (readStretches (part 4))) minute (Maybe.withDefault 30 (String.toInt (part 5)))

                        stop =
                            c == stopColumn

                        selected =
                            c == selectedColumn
                    in
                    Html.div
                        ([ Attr.attribute "role" "gridcell"
                         , Attr.id (Core.cellIdOf gridDomId (part 0) minute)
                         , Internal.cls
                            [ "klar-time-grid__cell"
                            , flag skipped "klar-time-grid__cell--skipped"
                            , flag selected "klar-time-grid__cell--selected"
                            , flag (part 1 == "1") "klar-time-grid__cell--today"
                            , flag (part 3 == "1") "klar-time-grid__cell--day-start"
                            , flag (off == AllOff) "klar-time-grid__cell--off-hours"
                            , case off of
                                PartlyOff _ ->
                                    "klar-time-grid__cell--off-part"

                                _ ->
                                    ""
                            ]
                         , case off of
                            PartlyOff outside ->
                                Internal.styleVars [ ( "--klar-time-grid-off-band", offBand minute (Maybe.withDefault 30 (String.toInt (part 5))) outside ) ]

                            _ ->
                                Internal.noAttr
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
                                    Attr.attribute "aria-label" stopLabel
                                        :: (case keys of
                                                Just onKeys ->
                                                    [ onKeys ]

                                                Nothing ->
                                                    []
                                           )

                                else
                                    []
                               )
                        )
                        (if skipped then
                            [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text doesNotExist ] ]

                         else
                            []
                        )
                )
                columns
        )



-- HELPERS


{-| What the focused cell says: its column, its time, how many timed events cover
it and whether it is outside working hours, all of it or a part ("Tuesday 15
December, Room 1, 18:00, 2 events, outside working hours"; "..., partly outside
working hours"). Only the Tab stop has it, so the cells stay lean.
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
        ++ (case offOf (workingOn frame.config cell.resource cell.date) cell.minute frame.slot of
                AllOff ->
                    ", " ++ frame.t.outsideWorkingHours

                PartlyOff _ ->
                    ", " ++ frame.t.partlyOutsideWorkingHours

                Working ->
                    ""
           )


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
    , moreEvents : Int -> String
    , moreAllDay : Int -> String
    , fewerAllDay : String
    , doesNotExist : String
    , tentative : String
    , cancelled : String
    , readOnly : String
    , saving : String
    , help : String
    , helpReadOnly : String
    , badSlot : String -> String
    , badHours : String
    , badWorkingHours : String
    , badResourceWorkingHours : String
    , unknownWorkingResource : String
    , twiceWorkingResource : String
    , outsideWorkingHours : String
    , partlyOutsideWorkingHours : String
    , noResource : String -> String
    , duplicates : String
    , tooManyCells : String -> String
    , monthHelp : String
    , monthEmpty : String
    , dayEvents : Int -> String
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
    , moreEvents =
        \n ->
            if n == 1 then
                pick "1 more event" "1 hendelse til"

            else
                pick (String.fromInt n ++ " more events") (String.fromInt n ++ " hendelser til")
    , moreAllDay = \n -> pick ("+" ++ String.fromInt n ++ " more") ("+" ++ String.fromInt n ++ " til")
    , fewerAllDay = pick "Show fewer" "Vis færre"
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
    , badWorkingHours =
        pick "TimeGrid.workingHours takes minutes of the day with 0 <= from < to <= 1440: an entry outside is left out."
            "TimeGrid.workingHours tar minutter av døgnet med 0 <= from < to <= 1440: en oppføring utenfor er utelatt."
    , badResourceWorkingHours =
        pick "TimeGrid.resourceWorkingHours takes minutes of the day with 0 <= from < to <= 1440: an entry outside is left out."
            "TimeGrid.resourceWorkingHours tar minutter av døgnet med 0 <= from < to <= 1440: en oppføring utenfor er utelatt."
    , unknownWorkingResource =
        pick "TimeGrid.resourceWorkingHours names a resource that is not in TimeGrid.resources: its hours are not used."
            "TimeGrid.resourceWorkingHours nevner en ressurs som ikke er i TimeGrid.resources: arbeidstiden dens brukes ikke."
    , twiceWorkingResource =
        pick "TimeGrid.resourceWorkingHours names a resource more than once: the first is used."
            "TimeGrid.resourceWorkingHours nevner en ressurs mer enn én gang: den første brukes."
    , outsideWorkingHours = pick "outside working hours" "utenfor arbeidstid"
    , partlyOutsideWorkingHours = pick "partly outside working hours" "delvis utenfor arbeidstid"
    , noResource =
        \n ->
            pick (n ++ " events have no resource of TimeGrid.resources: they are not drawn.")
                (n ++ " hendelser har ingen ressurs fra TimeGrid.resources: de tegnes ikke.")
    , duplicates = pick "Two events have the same id: only the first is drawn." "To hendelser har samme id: bare den første tegnes."
    , tooManyCells =
        \n ->
            pick ("The grid draws " ++ n ++ " cells: bound it with TimeGrid.hours, a larger slot or fewer days.")
                ("Rutenettet tegner " ++ n ++ " celler: begrens det med TimeGrid.hours, større tidsluker eller færre dager.")
    , monthHelp =
        pick "Events: arrow keys go between events, Enter opens. Days: arrow keys move by a day or a week, Home and End go to the start and end of the week, Page Up and Page Down change the month, Enter lists the events of the day."
            "Hendelser: piltastene går mellom hendelser, Enter åpner. Dager: piltastene flytter en dag eller en uke, Home og End går til starten og slutten av uka, Page Up og Page Down bytter måned, Enter viser hendelsene den dagen."
    , monthEmpty = pick "No events this month" "Ingen hendelser denne måneden"
    , dayEvents =
        \n ->
            if n == 0 then
                pick "no events" "ingen hendelser"

            else if n == 1 then
                pick "1 event" "1 hendelse"

            else
                pick (String.fromInt n ++ " events") (String.fromInt n ++ " hendelser")
    }
