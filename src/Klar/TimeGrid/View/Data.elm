module Klar.TimeGrid.View.Data exposing (..)

{-| The prepared events, the shapes the view passes around, the placing of events in columns and the texts of `Klar.TimeGrid.View`. Not exposed.
-}

import Dict exposing (Dict)
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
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


{-| An event of the application with its key. `id` is `Nothing` only for the copy
of an event the keyboard has carried into another period (`Core.Away`): the grid
draws it from the grab, and it opens nothing.
-}
type alias Prepared id =
    { key : String, id : Maybe id, title : String, when : Placement, extra : Extra }


{-| "Could not load the events", what went wrong and, when the server gave one, the detail
(which person or room it could not find).
-}
failedText : { frame | t : Texts, locale : Locale } -> Remote.Problem -> String
failedText frame problem =
    let
        title =
            frame.t.failed ++ " " ++ Remote.title frame.locale problem
    in
    case Remote.detail frame.locale problem of
        Just detail ->
            (if List.any (\end -> String.endsWith end title) [ ".", "!", "?" ] then
                title

             else
                title ++ "."
            )
                ++ " "
                ++ detail

        Nothing ->
            title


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
    , backdrops : List Backdrop
    }


{-| A background range (`TimeGrid.background`) as drawn in one column: `from` to `to`
in minutes of the day, inside the shown hours. `title` is its own (spoken by the slots
it covers); `label` is what its piece writes: every piece writes its title (a holiday
over a week is named in each of its days), except that pieces of one column starting
within a slot of each other write their titles once, joined, on the first of them, so
they never paint over each other.
-}
type alias Backdrop =
    { key : String
    , column : Int
    , from : Int
    , to : Int
    , title : String
    , label : String
    , extra : Extra
    }


{-| The background ranges over the shown columns, cut to the shown hours: a timed one
over its minutes of each day it touches, an all-day one over the whole of each of its
days. The moments are made wall minutes once per range, and the ranges are grouped by
resource, so a column only goes through the ranges of its own resource.
-}
placeBackdrops : Time.Zone -> Layout.Hours -> Int -> List Shown -> Bool -> List (Prepared id) -> List Backdrop
placeBackdrops zone hours slot columns withResources list =
    let
        spanned =
            List.map
                (\p ->
                    case p.when of
                        TimedAt w ->
                            { p = p, start = Wall.minute zone w.start, end = Wall.minute zone w.end }

                        AllDayOn d ->
                            { p = p, start = Date.toEpochDay d.from * 1440, end = (Date.toEpochDay d.to + 1) * 1440 }
                )
                list

        -- by resource key ("" for none); without resources every column takes them all
        byResource =
            List.foldr
                (\s ->
                    Dict.update (Maybe.withDefault "" s.p.extra.resource)
                        (\found -> Just (s :: Maybe.withDefault [] found))
                )
                Dict.empty
                spanned

        candidates col =
            if withResources then
                case col.resource of
                    Just key ->
                        Dict.get key byResource |> Maybe.withDefault []

                    Nothing ->
                        []

            else
                spanned

        pieceIn c col s =
            let
                dayStart =
                    Date.toEpochDay col.date * 1440

                from =
                    max hours.from (max s.start dayStart - dayStart)

                to =
                    min hours.to (min s.end (dayStart + 1440) - dayStart)
            in
            if from < to then
                Just { key = s.p.key, column = c, from = from, to = to, title = s.p.title, label = s.p.title, extra = s.p.extra }

            else
                Nothing
    in
    List.indexedMap
        (\c col ->
            List.filterMap (pieceIn c col) (candidates col)
                |> List.sortBy .from
                |> joinLabels slot
        )
        columns
        |> List.concat


{-| The pieces of one column, by start: a piece starting less than a slot after the
last one that writes a label adds its title to that label and writes none itself.
-}
joinLabels : Int -> List Backdrop -> List Backdrop
joinLabels slot pieces =
    let
        flush group done =
            case group of
                Just ( first, rest ) ->
                    -- `done` and `rest` are both latest first
                    rest
                        ++ [ { first | label = String.join ", " (first.title :: List.map .title (List.reverse rest)) } ]
                        ++ done

                Nothing ->
                    done

        step b ( group, done ) =
            case group of
                Just ( first, rest ) ->
                    if b.from - first.from < slot then
                        ( Just ( first, { b | label = "" } :: rest ), done )

                    else
                        ( Just ( b, [] ), flush group done )

                Nothing ->
                    ( Just ( b, [] ), done )
    in
    List.foldl step ( Nothing, [] ) pieces
        |> (\( group, done ) -> flush group done)
        |> List.reverse


{-| The titles of the background ranges over a slot of a column (any of its minutes,
as drawn), in their order.
-}
backdropsAt : List Backdrop -> Int -> Int -> Int -> List String
backdropsAt backdrops slot c minute =
    backdrops
        |> List.filter (\b -> b.column == c && b.from < minute + slot && minute < b.to)
        |> List.map .title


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


{-| An entry written in hours by mistake (8 to 16, as `TimeGrid.hours` takes them): a
stretch of the first 24 minutes of the day, which nobody works. It is drawn as it says,
with a warning.
-}
looksLikeHours : { days : List Time.Weekday, from : Int, to : Int } -> Bool
looksLikeHours w =
    validWorking w && w.to <= 24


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


{-| What the focused cell says: its column, its time, the titles of the background
ranges drawn over any part of it, how many timed events cover it and whether it is
outside working hours, all of it or a part ("Tuesday 15 December, Room 1, 18:00,
Out of office, 2 events, outside working hours"; "..., partly outside working
hours"). Only the Tab stop has it, so the cells stay lean.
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
        ++ String.concat (List.map (\title -> title ++ ", ") (backdropsAt frame.backdrops frame.slot c cell.minute))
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
    , declined : String
    , readOnly : String
    , saving : String
    , help : { opens : Bool, moves : Bool, creates : Bool } -> String
    , badSlot : String -> String
    , badHours : String
    , badWorkingHours : String
    , badResourceWorkingHours : String
    , workingHoursInHours : String -> String
    , unknownWorkingResource : String
    , twiceWorkingResource : String
    , outsideWorkingHours : String
    , partlyOutsideWorkingHours : String
    , noResource : String -> String
    , duplicates : String
    , tooManyCells : String -> String
    , monthHelp : Bool -> String
    , monthEmpty : String
    , dayEvents : Int -> String
    , menuHelp : String
    , monthHelpMove : String
    , eventActions : String -> String
    , openDay : String -> String
    , openDayHelp : String
    , monthOpenDayHelp : String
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
    , declined = pick "declined" "avslått"
    , readOnly = pick "read only" "skrivebeskyttet"
    , saving = pick "saving" "lagrer"
    , help =
        -- a key that does nothing here is not promised
        \{ opens, moves, creates } ->
            let
                only yes words =
                    if yes then
                        words

                    else
                        ""
            in
            pick
                ("Events: arrow keys go between events"
                    ++ only opens ", Enter opens"
                    ++ only moves ", Space picks one up to move it"
                    ++ ". Time slots: arrow keys move"
                    ++ only creates ", Enter starts a new event"
                    ++ ", Page Up and Page Down change the period."
                )
                ("Hendelser: piltastene går mellom hendelser"
                    ++ only opens ", Enter åpner"
                    ++ only moves ", mellomrom plukker en opp for å flytte den"
                    ++ ". Tidsluker: piltastene flytter"
                    ++ only creates ", Enter starter en ny hendelse"
                    ++ ", Page Up og Page Down bytter periode."
                )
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
    , workingHoursInHours =
        \name ->
            pick (name ++ " takes minutes: 8 * 60 is 08:00. An entry here ends within 24 minutes of midnight.")
                (name ++ " tar minutter: 8 * 60 er 08:00. En oppføring her slutter innen 24 minutter etter midnatt.")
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
        \opens ->
            let
                enter =
                    if opens then
                        pick ", Enter opens" ", Enter åpner"

                    else
                        ""
            in
            pick ("Events: arrow keys go between events" ++ enter ++ ". Days: arrow keys move by a day or a week, Home and End go to the start and end of the week, Page Up and Page Down change the month, Enter lists the events of the day.")
                ("Hendelser: piltastene går mellom hendelser" ++ enter ++ ". Dager: piltastene flytter en dag eller en uke, Home og End går til starten og slutten av uka, Page Up og Page Down bytter måned, Enter viser hendelsene den dagen.")
    , monthEmpty = pick "No events this month" "Ingen hendelser denne måneden"
    , dayEvents =
        \n ->
            if n == 0 then
                pick "no events" "ingen hendelser"

            else if n == 1 then
                pick "1 event" "1 hendelse"

            else
                pick (String.fromInt n ++ " events") (String.fromInt n ++ " hendelser")
    , menuHelp = pick "Shift+F10 or the context menu key opens the actions of an event." "Shift+F10 eller menytasten åpner handlingene for en hendelse."
    , monthHelpMove =
        pick "Space picks up an all-day event: the arrow keys move it by a day or a week, Shift+Left and Shift+Right change its last day, Enter drops it."
            "Mellomrom plukker opp en heldagshendelse: piltastene flytter den en dag eller en uke, Shift+pil venstre og Shift+pil høyre endrer siste dag, Enter slipper den."
    , eventActions = \title -> pick ("Actions for " ++ title) ("Handlinger for " ++ title)
    , openDay = \day -> pick ("Open " ++ day) ("Åpne " ++ day)
    , openDayHelp = pick "Shift+Enter on a time slot opens its day." "Shift+Enter på en tidsluke åpner dagen."
    , monthOpenDayHelp = pick "Shift+Enter on a day opens it." "Shift+Enter på en dag åpner den."
    }
