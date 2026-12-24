module When exposing (between, dayOf, range)

{-| When something happens, in words, on the clock of the person who reads it.
-}

import Api.Occurrences exposing (Occurrence)
import Context exposing (Context)
import Copy.Event as Copy
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Time


{-| "15 Dec 2026, 09:00 – 09:30", or the dates of an all-day event.
-}
range : Context -> Occurrence -> String
range ctx o =
    let
        l =
            Context.locale ctx
    in
    if o.allDay then
        case ( o.from, o.to ) of
            ( Just from, Just to ) ->
                Copy.allDay l
                    (if from == to then
                        Format.dateLong l from

                     else
                        Format.dateLong l from ++ " – " ++ Format.dateLong l to
                    )

            _ ->
                ""

    else
        between ctx o.startMs o.endMs


{-| "15 Dec 2026, 09:00 – 09:30": the date once, unless it ends on another.
-}
between : Context -> Int -> Int -> String
between ctx startMs endMs =
    let
        l =
            Context.locale ctx

        start =
            Time.millisToPosix startMs

        end =
            Time.millisToPosix endMs
    in
    Format.dateTime l ctx.zone start
        ++ " – "
        ++ (if Date.fromPosix ctx.zone start == Date.fromPosix ctx.zone end then
                Format.time ctx.zone end

            else
                Format.dateTime l ctx.zone end
           )


{-| The date it starts on, for the reader.
-}
dayOf : Context -> Occurrence -> Date
dayOf ctx o =
    case ( o.allDay, o.from ) of
        ( True, Just from ) ->
            from

        _ ->
            Date.fromPosix ctx.zone (Time.millisToPosix o.startMs)
