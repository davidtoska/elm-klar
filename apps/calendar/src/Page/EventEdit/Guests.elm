module Page.EventEdit.Guests exposing (Names, learn, none, option, text)

{-| The names of guests. An event holds addresses only; the picker, the stored event and the address of the
page bring the names, and every place that shows a guest reads them here.
-}

import Dict exposing (Dict)
import Klar.Select as Select


{-| How the guest picker writes an address.
-}
type alias Names =
    Dict String String


none : Names
none =
    Dict.empty


{-| The names of an answer, when there is one. The newest wins.
-}
learn : Result x (List (Select.Option String)) -> { a | names : Names } -> { a | names : Names }
learn result model =
    { model
        | names =
            Result.withDefault [] result
                |> List.foldl (\one -> Dict.insert (Select.optionValue one) (Select.optionLabel one)) model.names
    }


option : Names -> String -> Select.Option String
option names guest =
    Select.option guest (nameOf names guest)


text : Names -> List String -> String
text names =
    List.map (nameOf names) >> List.sort >> String.join ", "


nameOf : Names -> String -> String
nameOf names guest =
    Dict.get guest names |> Maybe.withDefault guest
