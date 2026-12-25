module Ui.Refused exposing (field, focus, settled)

{-| What a form does when its save is refused: the focus goes to the first field the answer names, so that
a person with a keyboard or a screen reader stands where it is put right, and the message stays on that
field until its value is another.
-}

import Api exposing (Failure)
import Dict exposing (Dict)
import Klar


{-| The id of the first field the refusal names. The list is the form's fields from the top: the name
the server uses, and the id on the page.
-}
field : List ( String, String ) -> Failure -> Maybe String
field ids failure =
    List.filter (\( name, _ ) -> Dict.member name failure.fields) ids
        |> List.head
        |> Maybe.map Tuple.second


{-| Focus that field. A refusal that names none leaves the focus where it is: its message is announced.
-}
focus : List ( String, String ) -> msg -> Failure -> Cmd msg
focus ids done failure =
    case field ids failure of
        Just id ->
            Klar.focus id done

        Nothing ->
            Cmd.none


{-| The messages left after an update of the fields named. A picker and a number field send messages for the
focus and for an opened list too, and the focus is what `focus` just moved there: only another value takes
the message away. `value` reads the state before and after.
-}
settled : (state -> value) -> state -> state -> List String -> Dict String String -> Dict String String
settled value before after names fields =
    if value before == value after then
        fields

    else
        List.foldl Dict.remove fields names
