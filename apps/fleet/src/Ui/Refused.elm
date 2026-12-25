module Ui.Refused exposing (field, focus)

{-| Where the focus goes when a save is refused: the first field of the form the answer names, so that
a person with a keyboard or a screen reader stands where it is put right.
-}

import Api exposing (Failure)
import Dict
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
