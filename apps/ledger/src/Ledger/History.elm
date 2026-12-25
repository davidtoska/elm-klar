module Ledger.History exposing (Item, moment, newestFirst, onDay)

{-| The order of a history that mixes days and moments: a document has a day (`2026-12-25`), a change
of a record has a time. Within a day the documents stand first, in the order they came.
-}

import Klar.Date as Date exposing (Date)
import Klar.Settings as Settings exposing (Settings)
import Time


type Item a
    = Item When a


type When
    = Day Date
    | Moment Time.Posix


{-| Something dated with a plain ISO day. `Nothing` when the text is not a day.
-}
onDay : String -> (Date -> a) -> Maybe (Item a)
onDay iso make =
    Date.fromIso iso |> Maybe.map (\day -> Item (Day day) (make day))


moment : Time.Posix -> a -> Item a
moment at value =
    Item (Moment at) value


{-| Newest first; the day of a moment is the one in the time zone of the settings.
-}
newestFirst : Settings -> List (Item a) -> List a
newestFirst settings items =
    let
        order (Item when _) =
            case when of
                Day day ->
                    ( negate (Date.toEpochDay day), 0 )

                Moment at ->
                    ( negate (Date.toEpochDay (Settings.toDate settings at)), Time.posixToMillis at |> negate |> (+) latest )
    in
    items
        |> List.sortBy order
        |> List.map (\(Item _ value) -> value)


{-| Later than any moment of the ledger (the year 9999), so a moment sorts after the documents of its day.
-}
latest : Int
latest =
    253402300800000
