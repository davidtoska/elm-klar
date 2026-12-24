module Copy.Notices exposing (body, title)

{-| The notifications' texts. The server stores them in English, one fixed pattern per kind; here
they become the reader's language, and an exception's code becomes its name in both.
-}

import Copy exposing (pick)
import Copy.Exceptions as Exceptions
import Klar.Locale as Locale exposing (Locale)


title : Locale -> { a | kind : String, title : String } -> String
title locale item =
    let
        after prefix norwegian =
            if String.startsWith prefix item.title then
                Just (pick locale (norwegian ++ String.dropLeft (String.length prefix) item.title) item.title)

            else
                Nothing
    in
    if item.kind == "exception" then
        case String.words item.title of
            [ number, code ] ->
                number ++ ": " ++ Exceptions.kind locale code

            _ ->
                item.title

    else
        [ after "Work order due: " "Arbeidsordre forfaller: "
        , after "Plan runs out of dates: " "Plan går tom for datoer: "
        , after "Standing order runs out of dates: " "Fast ordre går tom for datoer: "
        , after "Note on " "Notat på " |> Maybe.map (from locale)
        , after "Import " "Import " |> Maybe.map (ending locale " is committed" " er fullført")
        , after "Route " "Rute " |> Maybe.map (ending locale " is published" " er publisert" >> ending locale " needs a driver" " trenger sjåfør")
        ]
            |> List.filterMap identity
            |> List.head
            |> Maybe.withDefault item.title


{-| "Note on E-1007 from Mats Manager": the number has no space, so the first " from " is the pattern's.
-}
from : Locale -> String -> String
from locale text =
    case ( locale == Locale.nb, String.split " from " text ) of
        ( True, number :: name ) ->
            number ++ " fra " ++ String.join " from " name

        _ ->
            text


ending : Locale -> String -> String -> String -> String
ending locale english norwegian text =
    if locale == Locale.nb && String.endsWith english text then
        String.dropRight (String.length english) text ++ norwegian

    else
        text


body : Locale -> String -> String
body locale text =
    case text of
        "You have a new run sheet" ->
            pick locale "Du har en ny kjøreliste" text

        "Draft with no driver" ->
            pick locale "Utkast uten sjåfør" text

        _ ->
            ending locale " orders" " ordrer" text
