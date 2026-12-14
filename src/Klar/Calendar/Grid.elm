module Klar.Calendar.Grid exposing (..)

{-| Calendar arithmetic and checks: limits, ids, years pages, disabled days, marks.
Unexposed.
-}

import Dict exposing (Dict)
import Klar.Calendar.Types exposing (..)
import Klar.Calendar.Util as Util
import Klar.Date as Date exposing (Date)


fallbackDate : Date
fallbackDate =
    Util.dateOf 2000 1 1


{-| The first day a calendar can show: Klar.Date has no year 0.
-}
lowest : Date
lowest =
    Util.dateOf 1 1 1


{-| The last day a calendar can show, the same last day as Klar.Recurrence:
a later year would need five digits.
-}
highest : Date
highest =
    Util.dateOf 9999 12 31


dayId : String -> Date -> String
dayId id day =
    id ++ "-d-" ++ Date.toIso day


monthPickId : String -> Int -> String
monthPickId id month =
    id ++ "-m-" ++ String.fromInt month


yearPickId : String -> Int -> String
yearPickId id year =
    id ++ "-y-" ++ String.fromInt year


ordered : Date -> Date -> ( Date, Date )
ordered a b =
    ( Util.earlier a b, Util.later a b )


yearsPerPage : Int
yearsPerPage =
    20


{-| The first year of the page of the year chooser that holds a year: pages run
from 1 to 20, 21 to 40 ... 2021 to 2040, so there is never a year 0.
-}
yearPage : Int -> Int
yearPage year =
    year - modBy yearsPerPage (year - 1)


clampYear : Int -> Int
clampYear year =
    Basics.max (Date.year lowest) (Basics.min (Date.year highest) year)


clampDay : Bounds -> Date -> Date
clampDay bounds day =
    Util.clampTo (Just bounds.min) (Just bounds.max) day


{-| The limits of a calendar: `min` and `max` when they are given, and never
outside 0001-01-01 and 9999-12-31.
-}
limits : Maybe Date -> Maybe Date -> { min : Date, max : Date }
limits lower upper =
    { min = Maybe.withDefault lowest (Maybe.map (Util.later lowest) lower)
    , max = Maybe.withDefault highest (Maybe.map (Util.earlier highest) upper)
    }


{-| The day an untouched calendar starts on: today, or the placeholder date when
the application gave none, moved into `min` and `max` so that the first month
shown always has days that can be chosen. The library has no clock, so the
placeholder is all it can offer without `today`.
-}
startDay : Maybe Date -> Date -> Date -> Date
startDay maybeToday lower upper =
    Util.clampTo (Just lower) (Just upper) (Maybe.withDefault fallbackDate maybeToday)


{-| Only the marks that can be seen (the visible months and the days of the
weeks around them), so thousands of marks cost almost nothing per render.
-}
visibleMarkers : List Marker -> Inner -> List Marker
visibleMarkers all s =
    let
        ( lastYear, lastMonth ) =
            Util.addMonthsTo (s.months - 1) ( s.year, s.month )

        low =
            Date.toEpochDay (Util.dateOf s.year s.month 1) - 7

        high =
            Date.toEpochDay (Util.dateOf lastYear lastMonth (Date.daysInMonth lastYear lastMonth)) + 14
    in
    case all of
        [] ->
            []

        _ ->
            List.filter
                (\(Marker day _ _) ->
                    let
                        number =
                            Date.toEpochDay day
                    in
                    number >= low && number <= high
                )
                all


markerIndex : List Marker -> Dict Int (List Marker)
markerIndex list =
    List.foldr
        (\((Marker day _ _) as marker) index ->
            Dict.update (Date.toEpochDay day)
                (\existing -> Just (marker :: Maybe.withDefault [] existing))
                index
        )
        Dict.empty
        list


{-| An untouched calendar follows `startDay`: the month of `today`, or the nearest
month inside `min` and `max` when today is outside them, or January 2000 when
there is neither.
-}
effective : Config msg -> Inner -> Inner
effective config s =
    if s.positioned then
        s

    else
        let
            edges =
                limits config.min config.max

            day =
                startDay config.today edges.min edges.max
        in
        { s | year = Date.year day, month = Date.month day, focus = day }


selectionSpan : Inner -> Maybe Span
selectionSpan s =
    case s.selection of
        RangeSelection (RangeDone from to) ->
            Just { from = from, to = to, preview = False }

        RangeSelection (RangeChoosing begin) ->
            let
                ( from, to ) =
                    ordered begin (Maybe.withDefault s.focus s.hover)
            in
            Just { from = from, to = to, preview = True }

        _ ->
            Nothing


outOfBounds : Config msg -> Date -> Bool
outOfBounds config day =
    (case config.min of
        Just bound ->
            Util.before day bound

        Nothing ->
            False
    )
        || (case config.max of
                Just bound ->
                    Util.after day bound

                Nothing ->
                    False
           )


isDisabled : Ctx msg -> Date -> Bool
isDisabled ctx day =
    outOfBounds ctx.config day
        || ctx.config.disabledWhen day
        || tooFar ctx day


tooFar : Ctx msg -> Date -> Bool
tooFar ctx day =
    case ( ctx.s.selection, ctx.config.maxRangeDays ) of
        ( RangeSelection (RangeChoosing begin), Just limit ) ->
            abs (Date.diffDays begin day) + 1 > limit

        _ ->
            False


{-| A month with no selectable day at all.
-}
monthOutOfBounds : Config msg -> Int -> Int -> Bool
monthOutOfBounds config year month =
    (case config.min of
        Just bound ->
            Util.before (Util.dateOf year month (Date.daysInMonth year month)) bound

        Nothing ->
            False
    )
        || (case config.max of
                Just bound ->
                    Util.after (Util.dateOf year month 1) bound

                Nothing ->
                    False
           )
