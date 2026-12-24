module Event.Proposal exposing (Column, columns, draftId, movedTo, onDay, shownPeople, standing, toneOf, windowStart, workingMinutes)

{-| The arithmetic of "Find a time" (N14b), without a view: who gets a column, how a proposed
time stands with each of them, their working day on the reader's clock, and where a proposal
goes when it is dragged or its day is changed.
-}

import Api.Schedule exposing (Person, Status(..))
import Klar.Date as Date exposing (Date)
import Klar.Theme as Theme
import Time
import Zone


type alias Window =
    { start : Time.Posix, end : Time.Posix }


type alias Column =
    { person : Person, standing : Status }


maxPeople : Int
maxPeople =
    7


{-| The people who get a column: those with a calendar, at most seven, so that a room fits as
the eighth.
-}
shownPeople : List Person -> List Person
shownPeople all =
    List.filter (\p -> not p.isRoom && p.status /= NoCalendar) all |> List.take maxPeople


columns : Window -> List Person -> List Column
columns window all =
    (shownPeople all ++ List.take 1 (List.filter .isRoom all))
        |> List.map (\p -> { person = p, standing = standing window p })


{-| How the time stands with one person or room: what weighs most comes first, as on the server.
My own focus time does not stop me.
-}
standing : Window -> Person -> Status
standing window person =
    let
        ( from, to ) =
            ( Time.posixToMillis window.start, Time.posixToMillis window.end )

        kinds =
            List.filter (\b -> b.startMs < to && b.endMs > from) person.busy |> List.map .kind

        has kind =
            List.member kind kinds
    in
    if person.status == NoCalendar then
        NoCalendar

    else if has OutOfOffice then
        OutOfOffice

    else if has Busy || (person.isRoom && not (List.isEmpty kinds)) then
        Busy

    else if has Focus && not person.me then
        Focus

    else if person.isRoom || List.any (\w -> w.startMs <= from && w.endMs >= to) person.working then
        if has Tentative || has Focus then
            Tentative

        else
            Free

    else if person.holiday then
        Holiday

    else
        OutsideHours


toneOf : Status -> Theme.Tone
toneOf status =
    case status of
        Free ->
            Theme.Success

        Tentative ->
            Theme.Warning

        NoCalendar ->
            Theme.Neutral

        _ ->
            Theme.Danger


{-| The person's working time on the shown day, as minutes of the reader's day.
-}
workingMinutes : Time.Zone -> Date -> Person -> List { from : Int, to : Int }
workingMinutes zone day person =
    let
        minute ms =
            clamp 0 1440 (Zone.posixToWall zone (Time.millisToPosix ms) - Date.toEpochDay day * 1440)
    in
    if person.isRoom then
        [ { from = 0, to = 1440 } ]

    else
        List.map (\w -> { from = minute w.startMs, to = minute w.endMs }) person.working
            |> List.filter (\w -> w.from < w.to)


draftId : String -> String
draftId person =
    "proposal-" ++ person


{-| The proposal after a gesture: a dragged or resized draft gives its new time; a press on an
empty slot moves the start there and keeps the length.
-}
movedTo : Window -> Maybe String -> Window -> Window
movedTo proposal event gesture =
    case event of
        Just _ ->
            gesture

        Nothing ->
            { start = gesture.start
            , end = Time.millisToPosix (Time.posixToMillis gesture.start + Time.posixToMillis proposal.end - Time.posixToMillis proposal.start)
            }


{-| The same clock time on another day, also across a change of the clock.
-}
onDay : Time.Zone -> Date -> Window -> Window
onDay zone day window =
    let
        shift =
            (Date.toEpochDay day - Date.toEpochDay (Date.fromPosix zone window.start)) * 1440

        move posix =
            Zone.wallToPosix zone (Zone.posixToWall zone posix + shift)
    in
    { start = move window.start, end = move window.end }


{-| The first of the fourteen days searched: it stays while the proposal is inside them, and
never lies in the past.
-}
windowStart : Date -> Date -> Maybe Date -> Date
windowStart today day current =
    case current of
        Just from ->
            if Date.diffDays from day >= 0 && Date.diffDays from day < 14 then
                from

            else
                latest today day

        Nothing ->
            latest today day


latest : Date -> Date -> Date
latest a b =
    if Date.compare a b == LT then
        b

    else
        a
