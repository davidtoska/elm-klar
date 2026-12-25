module Shifts exposing (Column(..), Entry(..), Piece, columnIds, columnKey, entry, pieces, toEvents)

{-| Shifts as TimeGrid events (plan 5.5). A shift of a week is cut on the wall clock of the schedule's
zone: a `Timed` piece for the part of the day it starts in, an `AllDay` bar for the whole days between,
and a `Timed` piece for the part of the day it ends in. Midnight is found on the zone's own clock, so
the 25-hour day of 25 October is one whole day, not 24 hours and an hour of the next.

Layer and final shifts are `locked`; an override is one event (the grid draws 24 hours or more in the
all-day row) so a move or a resize is one change of the override.

-}

import Api.OnCall exposing (Override, Shifts, Span)
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Time


type Column
    = LayerColumn Int
    | Overrides
    | Final


columnKey : Column -> String
columnKey column =
    case column of
        LayerColumn id ->
            "layer-" ++ String.fromInt id

        Overrides ->
            "overrides"

        Final ->
            "final"


type alias Piece =
    TimeGrid.When


{-| The local midnight that starts the day of a moment, on the zone's own clock.
-}
midnight : Time.Zone -> Time.Posix -> Time.Posix
midnight zone posix =
    Date.toPosix zone (Date.fromPosix zone posix)


ms : Time.Posix -> Int
ms =
    Time.posixToMillis


{-| The pieces of one span: whole days become one `AllDay` bar.
-}
pieces : Time.Zone -> { start : Time.Posix, end : Time.Posix } -> List Piece
pieces zone { start, end } =
    let
        startDay =
            Date.fromPosix zone start

        startMidnight =
            midnight zone start

        firstWhole =
            if ms startMidnight == ms start then
                startDay

            else
                Date.addDays 1 startDay

        endDay =
            Date.fromPosix zone end

        endMidnight =
            midnight zone end

        lastWhole =
            Date.addDays -1 endDay

        head =
            if ms startMidnight == ms start then
                []

            else
                [ TimeGrid.Timed { start = start, end = Date.toPosix zone firstWhole } ]

        whole =
            if Date.compare firstWhole lastWhole /= GT then
                [ TimeGrid.AllDay { from = firstWhole, to = lastWhole } ]

            else
                []

        tail =
            if ms endMidnight == ms end then
                []

            else
                [ TimeGrid.Timed { start = endMidnight, end = end } ]
    in
    if ms end <= ms start then
        []

    else if Date.compare startDay endDay == EQ || (Date.compare (Date.addDays 1 startDay) endDay == EQ && ms endMidnight == ms end) then
        [ TimeGrid.Timed { start = start, end = end } ]

    else
        head ++ whole ++ tail


{-| The grid's resources, keyed as `columnKey` says.
-}
columnIds : Ids.Ids Column
columnIds =
    Ids.make
        { toKey = columnKey
        , fromKey =
            \k ->
                case k of
                    "overrides" ->
                        Just Overrides

                    "final" ->
                        Just Final

                    _ ->
                        if String.startsWith "layer-" k then
                            String.toInt (String.dropLeft 6 k) |> Maybe.map LayerColumn

                        else
                            Nothing
        }


nameOf : Span -> String
nameOf s =
    Maybe.map .name s.user |> Maybe.withDefault "—"


{-| Every event of the grid: layer shifts and the final schedule cut into pieces and locked, the overrides
whole and movable (or `pending` while one is saved), and each gap as a red locked event in Final.
-}
toEvents :
    Time.Zone
    -> { gapTitle : String, overrideDetail : String, saving : Maybe ( Int, TimeGrid.When ) }
    -> Shifts
    -> List (TimeGrid.Event String)
toEvents zone words data =
    let
        cut prefix column attrs title span =
            pieces zone { start = span.startsAt, end = span.endsAt }
                |> List.indexedMap
                    (\i w ->
                        TimeGrid.event (prefix ++ String.fromInt (ms span.startsAt) ++ "-" ++ String.fromInt i)
                            { title = title, when = w }
                            (TimeGrid.resource columnIds column :: TimeGrid.locked :: attrs)
                    )

        layerEvents =
            List.concatMap (\l -> List.concatMap (\s -> cut ("l" ++ String.fromInt l.id ++ "-") (LayerColumn l.id) [] (nameOf s) s) l.shifts) data.layers

        finalEvents =
            -- a final span with nobody is a gap: the gap events draw it
            List.concatMap (\s -> cut "f-" Final [ TimeGrid.tone Theme.Primary ] (nameOf s) s) (List.filter (\s -> s.user /= Nothing) data.final)

        gapEvents =
            List.concatMap (\g -> cut "g-" Final [ TimeGrid.tone Theme.Danger ] words.gapTitle { startsAt = g.startsAt, endsAt = g.endsAt, user = Nothing, layerName = "", overrideId = Nothing }) data.gaps

        overrideEvents =
            List.map
                (\o ->
                    case words.saving of
                        Just ( id, w ) ->
                            if id == o.id then
                                TimeGrid.event ("o-" ++ String.fromInt o.id)
                                    { title = Maybe.map .name o.user |> Maybe.withDefault "—", when = w }
                                    [ TimeGrid.resource columnIds Overrides, TimeGrid.pending, TimeGrid.tone Theme.Warning ]

                            else
                                overrideEvent o

                        Nothing ->
                            overrideEvent o
                )
                data.overrides

        overrideEvent o =
            TimeGrid.event ("o-" ++ String.fromInt o.id)
                { title = Maybe.map .name o.user |> Maybe.withDefault "—", when = TimeGrid.Timed { start = o.startsAt, end = o.endsAt } }
                [ TimeGrid.resource columnIds Overrides, TimeGrid.tone Theme.Warning, TimeGrid.detail words.overrideDetail ]
    in
    layerEvents ++ overrideEvents ++ finalEvents ++ gapEvents


{-| What an event of the grid stands for.
-}
type Entry
    = OverrideEntry Override
    | ShiftEntry Span
    | GapEntry { startsAt : Time.Posix, endsAt : Time.Posix }


{-| The record behind an event, by the id `toEvents` gave it: every piece of a shift leads to the whole shift, and a
final shift that comes from an override to the override.
-}
entry : String -> Shifts -> Maybe Entry
entry eventId data =
    let
        startingAt start =
            List.filter (\s -> String.fromInt (ms s.startsAt) == start) >> List.head

        override id =
            List.filter (\o -> o.id == id) data.overrides |> List.head |> Maybe.map OverrideEntry

        final s =
            case Maybe.andThen override s.overrideId of
                Just found ->
                    found

                Nothing ->
                    ShiftEntry s
    in
    case String.split "-" eventId of
        [ "o", id ] ->
            String.toInt id |> Maybe.andThen override

        [ "f", start, _ ] ->
            startingAt start data.final |> Maybe.map final

        [ "g", start, _ ] ->
            startingAt start data.gaps |> Maybe.map GapEntry

        [ layer, start, _ ] ->
            List.filter (\l -> "l" ++ String.fromInt l.id == layer) data.layers
                |> List.head
                |> Maybe.andThen (.shifts >> startingAt start)
                |> Maybe.map ShiftEntry

        _ ->
            Nothing
