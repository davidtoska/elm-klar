module Page.Rooms.RequestParts exposing (dateOf, dayView, facts, keyOf, summary, timeOf)

{-| What `Page.Rooms.Requests` shows without asking for anything: the texts of a row and the day of the
room with the request drawn in it.
-}

import Api.Board exposing (Board, Request)
import Api.Occurrences as Served
import Context exposing (Context)
import Copy.Rooms as Copy
import Html exposing (Html)
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Remote as Remote exposing (Remote)
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Time


keyOf : Request -> String
keyOf request =
    String.join "/" [ request.calendarId, request.eventId, request.roomId ]


summary : Context -> Request -> String
summary ctx request =
    request.room ++ " · " ++ timeOf ctx request


{-| What a row says beside its title: how long it has waited, and whether the room is taken.
-}
facts : Context -> Request -> List { text : String, tone : Maybe Theme.Tone }
facts ctx request =
    let
        l =
            Context.locale ctx
    in
    { text = Copy.age l request.ageDays
    , tone =
        Just
            (if request.late then
                Theme.Warning

             else
                Theme.Neutral
            )
    }
        :: (if request.clashes > 0 then
                [ { text = Copy.clashTag l, tone = Just Theme.Danger } ]

            else
                []
           )


dateOf : Context -> Request -> Date
dateOf ctx request =
    Date.fromPosix ctx.zone (Time.millisToPosix request.startMs)


timeOf : Context -> Request -> String
timeOf ctx request =
    Format.dateTime (Context.locale ctx) ctx.zone (Time.millisToPosix request.startMs) ++ " – " ++ Format.time ctx.zone (Time.millisToPosix request.endMs)


{-| The room's day, read-only, with the request drawn as a proposal. `known` are the requests of the queue.
-}
dayView : { grid : TimeGrid.Msg -> msg, retry : msg } -> Context -> { known : List Request, board : Remote Board, grid : TimeGrid.State } -> Request -> Html msg
dayView on ctx model request =
    let
        l =
            Context.locale ctx

        date =
            dateOf ctx request

        toEvent booking =
            let
                o =
                    booking.occurrence

                own =
                    o.calendarId == request.calendarId && o.eventId == request.eventId
            in
            TimeGrid.event (Served.keyInRoom booking.room o)
                { title =
                    -- A request in the queue is known, also when its calendar is not shared with me.
                    model.known
                        |> List.filter (\r -> r.calendarId == o.calendarId && r.eventId == o.eventId)
                        |> List.head
                        |> Maybe.map .title
                        |> Maybe.withDefault o.title
                , when =
                    case ( o.allDay, o.from, o.to ) of
                        ( True, Just from, Just to ) ->
                            TimeGrid.AllDay { from = from, to = to }

                        _ ->
                            TimeGrid.Timed { start = Time.millisToPosix o.startMs, end = Time.millisToPosix o.endMs }
                }
                (if own then
                    [ TimeGrid.pending
                    , TimeGrid.tone
                        (if request.clashes > 0 then
                            Theme.Danger

                         else
                            Theme.Success
                        )
                    ]

                 else if booking.waiting then
                    [ TimeGrid.locked, TimeGrid.tentative, TimeGrid.tone Theme.Warning, TimeGrid.detail (Copy.waiting l) ]

                 else
                    [ TimeGrid.locked, TimeGrid.tone Theme.Neutral ]
                )
    in
    TimeGrid.view on.grid
        [ TimeGrid.ariaLabel (Copy.dayOf l request.room (Format.dateLong l date))
        , TimeGrid.settings ctx.settings
        , TimeGrid.remote Ids.string { from = date, to = date } (Remote.map (.bookings >> List.map toEvent) model.board)
        , TimeGrid.readOnly True
        , TimeGrid.maxHeight 360
        , TimeGrid.onRetry on.retry
        , TimeGrid.workingHours [ { days = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ], from = 8 * 60, to = 17 * 60 } ]
        ]
        model.grid
