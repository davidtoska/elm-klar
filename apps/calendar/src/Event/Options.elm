module Event.Options exposing (calendars, colorName, colors)

{-| The choices of a calendar and of a colour, as the quick dialog and the event editor show them.
-}

import Copy.Calendar as Copy
import Gcal exposing (CalendarEntry)
import Klar.Color as Color
import Klar.Locale exposing (Locale)
import Klar.Select as Select


calendars : List CalendarEntry -> List (Select.Option String)
calendars =
    List.map (\c -> Select.option c.id c.summary |> colored c.backgroundColor)


{-| The colour of the calendar first (no colour of its own, the empty id), then the event colours.
-}
colors : Locale -> List (Select.Option String)
colors l =
    Select.option "" (Copy.calendarColor l)
        :: List.map (\c -> Select.option c.id (Copy.colorName l c.id c.name) |> colored c.hex) Gcal.eventColors


colorName : Locale -> String -> String
colorName l id =
    Gcal.eventColors
        |> List.filter (\c -> c.id == id)
        |> List.head
        |> Maybe.map (\c -> Copy.colorName l c.id c.name)
        |> Maybe.withDefault (Copy.calendarColor l)


colored : String -> Select.Option String -> Select.Option String
colored hex =
    Color.hex hex |> Maybe.map Select.withColor |> Maybe.withDefault identity
