module Copy.Notices exposing (body, title)

{-| The notifications' texts. The server sends the kind and the parts of the sentence; the sentence is
made here, in the reader's language. The rows from before the server did so hold the English sentence as
`title` and `body`, one fixed pattern per kind, and are translated.
-}

import Copy exposing (pick)
import Copy.Exceptions as Exceptions
import Copy.Standing as Standing
import Dict exposing (Dict)
import Klar.Locale as Locale exposing (Locale)


type alias Item a =
    { a | kind : String, params : Dict String String }


title : Locale -> Item a -> String
title locale item =
    let
        part name =
            Dict.get name item.params |> Maybe.withDefault ""
    in
    case ( Dict.get "title" item.params, item.kind ) of
        ( Just stored, kind ) ->
            storedTitle locale kind stored

        ( Nothing, "exception" ) ->
            part "number" ++ ": " ++ Exceptions.kind locale (part "code")

        ( Nothing, "route" ) ->
            if part "state" == "needsDriver" then
                pick locale ("Rute " ++ part "route" ++ " trenger sjåfør") ("Route " ++ part "route" ++ " needs a driver")

            else
                pick locale ("Rute " ++ part "route" ++ " er publisert") ("Route " ++ part "route" ++ " is published")

        ( Nothing, "import" ) ->
            pick locale ("Import " ++ part "file" ++ " er fullført") ("Import " ++ part "file" ++ " is committed")

        ( Nothing, "workOrder" ) ->
            pick locale "Arbeidsordre forfaller: " "Work order due: " ++ part "order"

        ( Nothing, "plan" ) ->
            pick locale "Plan går tom for datoer: " "Plan runs out of dates: " ++ part "plan"

        ( Nothing, "standing" ) ->
            pick locale "Fast ordre går tom for datoer: " "Standing order runs out of dates: " ++ part "customer"

        ( Nothing, "note" ) ->
            pick locale ("Notat på " ++ part "number" ++ " fra " ++ part "by") ("Note on " ++ part "number" ++ " from " ++ part "by")

        ( Nothing, other ) ->
            other


body : Locale -> Item a -> String
body locale item =
    let
        part name =
            Dict.get name item.params |> Maybe.withDefault ""
    in
    case ( Dict.get "body" item.params, item.kind ) of
        ( Just stored, "standing" ) ->
            repeats locale stored

        ( Just stored, _ ) ->
            storedBody locale stored

        ( Nothing, "exception" ) ->
            part "ref"

        ( Nothing, "route" ) ->
            if part "state" == "needsDriver" then
                pick locale "Utkast uten sjåfør" "Draft with no driver"

            else
                pick locale "Du har en ny kjøreliste" "You have a new run sheet"

        ( Nothing, "import" ) ->
            if part "orders" == "1" then
                pick locale "1 ordre" "1 order"

            else
                pick locale (part "orders" ++ " ordrer") (part "orders" ++ " orders")

        ( Nothing, "standing" ) ->
            repeats locale (part "repeat")

        ( Nothing, "note" ) ->
            part "text"

        _ ->
            part "plate"


{-| The rule of a standing order as words. The notification does not say when it started, so a rule that
takes its day from the start (two starts give two sentences) is shown as it is.
-}
repeats : Locale -> String -> String
repeats locale rule =
    case List.map (Standing.rule locale >> (|>) rule) [ "2026-01-01", "2026-02-03" ] of
        [ one, other ] ->
            if one == other then
                one

            else
                rule

        _ ->
            rule


storedTitle : Locale -> String -> String -> String
storedTitle locale kind stored =
    let
        after prefix norwegian =
            if String.startsWith prefix stored then
                Just (pick locale (norwegian ++ String.dropLeft (String.length prefix) stored) stored)

            else
                Nothing
    in
    if kind == "exception" then
        case String.words stored of
            [ number, code ] ->
                number ++ ": " ++ Exceptions.kind locale code

            _ ->
                stored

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
            |> Maybe.withDefault stored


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


storedBody : Locale -> String -> String
storedBody locale text =
    case text of
        "You have a new run sheet" ->
            pick locale "Du har en ny kjøreliste" text

        "Draft with no driver" ->
            pick locale "Utkast uten sjåfør" text

        _ ->
            ending locale " orders" " ordrer" text
