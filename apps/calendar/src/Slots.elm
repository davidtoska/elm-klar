module Slots exposing (byDay, isSlug, on, slugOf, window, zoneFor)

{-| The free times of a booking page (E2), as moments from the server, on the visitor's own calendar,
and the address a page gets from its title (E1).
-}

import Klar.Date as Date exposing (Date)
import Time


{-| The times of each day that has any, in the zone the visitor reads them in.
-}
byDay : Time.Zone -> List Int -> List ( Date, List Int )
byDay zone starts =
    List.foldr
        (\ms days ->
            let
                day =
                    Date.fromPosix zone (Time.millisToPosix ms)
            in
            case days of
                ( first, times ) :: rest ->
                    if first == day then
                        ( day, ms :: times ) :: rest

                    else
                        ( day, [ ms ] ) :: days

                [] ->
                    [ ( day, [ ms ] ) ]
        )
        []
        (List.sort starts)


{-| The times of one day.
-}
on : Date -> List ( Date, List Int ) -> List Int
on day days =
    List.filter (\( date, _ ) -> date == day) days |> List.concatMap Tuple.second


{-| The days to ask about: those the calendar shows that the page is open for. The page counts its days
in its owner's zone, so the visitor's calendar can have one more at either end.
-}
window : { first : Date, last : Date } -> { from : Date, to : Date } -> Maybe { from : Date, to : Date }
window page shown =
    let
        from =
            max (Date.toEpochDay page.first - 1) (Date.toEpochDay shown.from)

        to =
            min (Date.toEpochDay page.last + 1) (Date.toEpochDay shown.to)
    in
    if from > to then
        Nothing

    else
        Just { from = Date.fromEpochDay from, to = Date.fromEpochDay to }


{-| The zone of a browser that only tells its offset (minutes east of UTC): the first that has it now.
-}
zoneFor : Int -> List { a | name : String, offset : Int } -> Maybe String
zoneFor offset zones =
    List.filter (\zone -> zone.offset == offset) zones |> List.head |> Maybe.map .name


{-| "30 min intro!" is `30-min-intro`: lower case a to z and digits, everything else a hyphen, 40 at the
most. The server says whether it is taken.
-}
slugOf : String -> String
slugOf title =
    String.toLower title
        |> String.replace "æ" "ae"
        |> String.replace "ø" "o"
        |> String.replace "å" "a"
        |> String.map
            (\c ->
                if Char.isLower c && Char.toCode c < 128 || Char.isDigit c then
                    c

                else
                    ' '
            )
        |> String.words
        |> String.join "-"
        |> String.left 40
        |> trimHyphen


{-| May this be the address of a page? The server asks for the same.
-}
isSlug : String -> Bool
isSlug text =
    let
        slug =
            String.toLower (String.trim text)
    in
    String.length slug >= 3 && String.length slug <= 40 && String.all (\c -> Char.isLower c && Char.toCode c < 128 || Char.isDigit c || c == '-') slug


trimHyphen : String -> String
trimHyphen text =
    if String.endsWith "-" text then
        String.dropRight 1 text

    else
        text
