module Page.Schedule.Events exposing (Draft, EventId(..), Moving, all, dayMarkers, eventIds)

{-| What the shift grid draws: the id of an event, a shift or an absence as an event, and the marks of
the calendar (the days with unconfirmed shifts).
-}

import Api.Drivers as Drivers
import Api.Schedule exposing (Shift)
import Context exposing (Context)
import Copy.Drivers as DriverWords
import Copy.Schedule as Words
import Dict
import Klar.Calendar as Calendar
import Klar.Date as Date
import Klar.Ids as Ids exposing (Ids)
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Time


type EventId
    = ShiftEvent Int
    | AbsenceEvent Int
    | DraftEvent


eventIds : Ids EventId
eventIds =
    Ids.make
        { toKey =
            \id ->
                case id of
                    ShiftEvent n ->
                        "s" ++ String.fromInt n

                    AbsenceEvent n ->
                        "a" ++ String.fromInt n

                    DraftEvent ->
                        "draft"
        , fromKey =
            \key ->
                case String.uncons key of
                    Just ( 's', rest ) ->
                        String.toInt rest |> Maybe.map ShiftEvent

                    Just ( 'a', rest ) ->
                        String.toInt rest |> Maybe.map AbsenceEvent

                    _ ->
                        if key == "draft" then
                            Just DraftEvent

                        else
                            Nothing
        }


type alias Draft =
    { when : TimeGrid.When, driver : Maybe Int }


type alias Moving =
    { shift : Shift, start : Time.Posix, end : Time.Posix, driver : Int }


{-| Every event of the grid: the shifts, the one being moved and the one being made as drafts, and the
absences.
-}
all : Context -> { a | moving : Maybe Moving, creating : Maybe Draft, absences : List Drivers.Absence } -> List Shift -> List (TimeGrid.Event EventId)
all ctx model shifts =
    let
        drawn s =
            if s.status == "cancelled" || Maybe.map (\m -> m.shift.id == s.id) model.moving == Just True then
                Nothing

            else
                Just (shiftEvent ctx s)

        moving m =
            TimeGrid.event (ShiftEvent m.shift.id)
                { title = DriverWords.shiftKind ctx.locale m.shift.kind, when = TimeGrid.Timed { start = m.start, end = m.end } }
                [ TimeGrid.resource Ids.int m.driver, TimeGrid.pending ]

        creating d =
            TimeGrid.event DraftEvent
                { title = Words.word ctx.locale "newShift", when = d.when }
                (TimeGrid.pending :: (Maybe.map (\id -> [ TimeGrid.resource Ids.int id ]) d.driver |> Maybe.withDefault []))
    in
    List.concat
        [ List.filterMap drawn shifts
        , Maybe.map (moving >> List.singleton) model.moving |> Maybe.withDefault []
        , List.filterMap (absenceEvent ctx) model.absences
        , Maybe.map (creating >> List.singleton) model.creating |> Maybe.withDefault []
        ]


shiftEvent : Context -> Shift -> TimeGrid.Event EventId
shiftEvent ctx shift =
    let
        base =
            [ TimeGrid.resource Ids.int shift.driverId
            , TimeGrid.detail (String.join " " (List.filter (\t -> t /= "") [ shift.plate, shift.routeCode ]))
            , TimeGrid.tone
                (case shift.kind of
                    "overtime" ->
                        Theme.Warning

                    "standby" ->
                        Theme.Neutral

                    _ ->
                        Theme.Info
                )
            ]
                ++ (if shift.status == "planned" then
                        [ TimeGrid.tentative ]

                    else
                        []
                   )
                ++ (if shift.status == "worked" then
                        [ TimeGrid.locked ]

                    else
                        []
                   )
    in
    TimeGrid.event (ShiftEvent shift.id)
        { title = DriverWords.shiftKind ctx.locale shift.kind
        , when = TimeGrid.Timed { start = Time.millisToPosix shift.startsAt, end = Time.millisToPosix shift.endsAt }
        }
        base


absenceEvent : Context -> Drivers.Absence -> Maybe (TimeGrid.Event EventId)
absenceEvent ctx a =
    case ( Date.fromIso a.fromOn, Date.fromIso a.toOn ) of
        ( Just from, Just to ) ->
            Just
                (TimeGrid.event (AbsenceEvent a.id)
                    { title = Words.word ctx.locale "absence" ++ ": " ++ DriverWords.kindName ctx.locale a.kind, when = TimeGrid.AllDay { from = from, to = to } }
                    [ TimeGrid.resource Ids.int a.driverId, TimeGrid.locked, TimeGrid.tone Theme.Neutral ]
                )

        _ ->
            Nothing


dayMarkers : Context -> List Shift -> List Calendar.Marker
dayMarkers ctx shifts =
    let
        zone =
            Settings.zone ctx.settings

        counts =
            List.foldl
                (\s acc ->
                    if s.status == "planned" then
                        Dict.update (Date.toIso (Date.fromPosix zone (Time.millisToPosix s.startsAt))) (\n -> Just (Maybe.withDefault 0 n + 1)) acc

                    else
                        acc
                )
                Dict.empty
                shifts
    in
    Dict.toList counts
        |> List.filterMap (\( day, n ) -> Date.fromIso day |> Maybe.map (\d -> Calendar.count d n (Words.word ctx.locale "unconfirmed")))
