module Page.Rooms.Booking exposing (Draft, askOf, keyOf, mayBook, movable, newEvent, settled, takenBy, timeText, toEvent, wall)

{-| One booking on the rooms board: who may move it, what is in its way, and how it is drawn.
-}

import Api.Board exposing (Board, Booking)
import Api.Occurrences as Served
import Context exposing (Context)
import Copy.Rooms as Copy
import Klar.Date as Date
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Page.Calendar.Move as Move
import Time
import Zone


{-| What was dragged and is not stored: a new booking (no `key`), or a booking on its way.
-}
type alias Draft =
    { key : Maybe String
    , room : String
    , start : Time.Posix
    , end : Time.Posix
    , title : String
    }


keyOf : Booking -> String
keyOf booking =
    Served.keyInRoom booking.room booking.occurrence


mayBook : Context -> Bool
mayBook ctx =
    List.all (\p -> List.member p ctx.permissions) [ "calendar.write", "room.book" ]


{-| An own, timed booking that this person may move.
-}
movable : Context -> Booking -> Bool
movable ctx booking =
    let
        o =
            booking.occurrence
    in
    mayBook ctx && not o.allDay && o.masked == Served.Unmasked && List.member o.role [ "owner", "writer" ]


{-| The moved booking where it was put, until the day has been read again.
-}
settled : Maybe Draft -> Board -> Board
settled draft board =
    case draft of
        Just d ->
            { board
                | bookings =
                    List.map
                        (\b ->
                            if Just (keyOf b) == d.key then
                                let
                                    o =
                                        b.occurrence
                                in
                                { b | room = d.room, occurrence = { o | startMs = Time.posixToMillis d.start, endMs = Time.posixToMillis d.end } }

                            else
                                b
                        )
                        board.bookings
            }

        Nothing ->
            board


{-| The booking that holds the room at that time, other than the one with the key.
-}
takenBy : Maybe String -> String -> { start : Time.Posix, end : Time.Posix } -> List Booking -> Maybe Booking
takenBy key room time bookings =
    bookings
        |> List.filter
            (\b ->
                (b.room == room)
                    && not b.waiting
                    && (Just (keyOf b) /= key)
                    && (b.occurrence.startMs < Time.posixToMillis time.end)
                    && (b.occurrence.endMs > Time.posixToMillis time.start)
            )
        |> List.head


timeText : Context -> Time.Posix -> Time.Posix -> String
timeText ctx start end =
    Format.time ctx.zone start ++ "–" ++ Format.time ctx.zone end


askOf : Context -> Booking -> String -> { start : Time.Posix, end : Time.Posix } -> Move.Ask
askOf ctx booking room time =
    let
        o =
            booking.occurrence
    in
    { calendarId = o.calendarId
    , eventId = o.eventId
    , title = o.title
    , allDay = False
    , start = wall ctx time.start
    , end = wall ctx time.end
    , zone = ctx.zoneName
    , originalStartMs = o.startMs
    , guests = max 0 (o.attendeeCount - 1)
    , recurring = o.recurring
    , swap =
        if room == booking.room then
            Nothing

        else
            Just { from = booking.room, to = room }
    }


wall : Context -> Time.Posix -> String
wall ctx at =
    let
        minutes =
            Zone.posixToWall ctx.zone at

        two n =
            String.padLeft 2 '0' (String.fromInt n)
    in
    Date.toIso (Date.fromEpochDay (minutes // 1440)) ++ "T" ++ two (modBy 1440 minutes // 60) ++ ":" ++ two (modBy 60 minutes)


toEvent : Context -> Maybe Draft -> Booking -> TimeGrid.Event String
toEvent ctx draft booking =
    let
        o =
            booking.occurrence

        key =
            keyOf booking

        look =
            [ TimeGrid.tone
                (if o.masked /= Served.Unmasked then
                    Theme.Neutral

                 else if booking.waiting then
                    Theme.Warning

                 else
                    Theme.Info
                )
            ]
                ++ (if booking.waiting then
                        [ TimeGrid.tentative, TimeGrid.detail (Copy.waiting (Context.locale ctx)) ]

                    else
                        []
                   )

        stored =
            TimeGrid.event key
                { title = o.title
                , when =
                    case ( o.allDay, o.from, o.to ) of
                        ( True, Just from, Just to ) ->
                            TimeGrid.AllDay { from = from, to = to }

                        _ ->
                            TimeGrid.Timed { start = Time.millisToPosix o.startMs, end = Time.millisToPosix o.endMs }
                }
                (TimeGrid.resource Ids.string booking.room
                    :: look
                    ++ (if movable ctx booking then
                            []

                        else
                            [ TimeGrid.locked ]
                       )
                )
    in
    case draft of
        Just d ->
            if d.key == Just key then
                TimeGrid.event key
                    { title = o.title, when = TimeGrid.Timed { start = d.start, end = d.end } }
                    (TimeGrid.resource Ids.string d.room :: TimeGrid.pending :: look)

            else
                stored

        Nothing ->
            stored


newEvent : Maybe Draft -> List (TimeGrid.Event String)
newEvent draft =
    case draft of
        Just d ->
            if d.key == Nothing then
                [ TimeGrid.event "new"
                    { title = d.title, when = TimeGrid.Timed { start = d.start, end = d.end } }
                    [ TimeGrid.resource Ids.string d.room, TimeGrid.pending ]
                ]

            else
                []

        Nothing ->
            []
