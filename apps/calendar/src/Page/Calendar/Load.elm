module Page.Calendar.Load exposing
    ( Tags
    , daysIfMoved
    , events
    , miniRange
    , more
    )

{-| The requests of the calendar page: the occurrences of the period on screen, the
counts of the days of the mini month, and the next 30 days of the agenda. They need the
page's model only for the fields named in `Shown`, and the page's messages through
`Tags`, so this module does not import the page.
-}

import Api
import Api.Occurrences as Served
import Dict exposing (Dict)
import Gcal exposing (CalendarEntry)
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.Remote as Remote exposing (Remote)
import Klar.TimeGrid as TimeGrid
import Page.Calendar.Narrow as Narrow
import Page.Calendar.Range as Range
import Route exposing (Mode)


type alias Shown a =
    { a
        | calendars : Remote (List CalendarEntry)
        , mode : Mode
        , focus : Date
        , grid : TimeGrid.State
        , mini : Calendar.State
        , ticket : Int
        , more : Int
        , weekStart : Int
        , narrow : Narrow.Model
    }


{-| The messages the answers are sent as.
-}
type alias Tags msg =
    { items : Int -> Result Api.Failure Served.Answer -> msg
    , more : Int -> Result Api.Failure Served.Answer -> msg
    , days : ( Date, Date ) -> Result Api.Failure (Dict String Int) -> msg
    }


{-| The occurrences of every shown calendar for the period on screen, with the public
holidays, in one request; and the counts of the days of the mini month. Answers carry
`model.ticket + 1`, so an answer that comes late is dropped.
-}
events : Tags msg -> String -> Shown a -> Cmd msg
events tags zoneName model =
    case Remote.toMaybe model.calendars of
        Just calendars ->
            let
                ( from, to ) =
                    Range.fetchRange model

                ids =
                    shownIds calendars
            in
            Cmd.batch
                [ Served.range { from = from, to = Date.addDays -1 to, zone = zoneName, calendars = ids, holidays = True } (tags.items (model.ticket + 1))
                , days tags zoneName ids model
                ]

        Nothing ->
            Cmd.none


{-| The next 30 days after those the agenda shows (the server answers at most 62 days
in one request, so the agenda asks for them in pieces). The answer carries the ticket
the page has now.
-}
more : Tags msg -> String -> Shown a -> Cmd msg
more tags zoneName model =
    case Remote.toMaybe model.calendars of
        Just calendars ->
            let
                ( _, shownTo ) =
                    Range.visibleRange model

                from =
                    Date.addDays (30 * model.more) shownTo
            in
            Served.range { from = from, to = Date.addDays 29 from, zone = zoneName, calendars = shownIds calendars, holidays = True } (tags.more model.ticket)

        Nothing ->
            Cmd.none


{-| The date range of the mini month, as the counts of its days are asked for.
-}
miniRange : Shown a -> ( Date, Date )
miniRange model =
    let
        r =
            Calendar.visibleRange model.mini
    in
    ( r.from, r.to )


{-| The mini month moved: its counts are asked for again.
-}
daysIfMoved : Tags msg -> String -> Shown a -> Shown a -> Cmd msg
daysIfMoved tags zoneName before after =
    if miniRange before == miniRange after then
        Cmd.none

    else
        days tags zoneName (shownIds (Remote.toMaybe after.calendars |> Maybe.withDefault [])) after


days : Tags msg -> String -> List String -> Shown a -> Cmd msg
days tags zoneName ids model =
    let
        ( from, to ) =
            miniRange model
    in
    Served.days { from = from, to = to, zone = zoneName, calendars = ids } (tags.days ( from, to ))


{-| The ids of the calendars that are shown. With none, only the holidays are asked
for (an empty list would mean all).
-}
shownIds : List CalendarEntry -> List String
shownIds calendars =
    case List.map .id (List.filter .selected calendars) of
        [] ->
            [ "none" ]

        some ->
            some
