module Ui.Conflict exposing (Change, Field, field, line, merge, view)

{-| A save that met a newer record: the dialogs and forms that need no choosing between two
versions (`ConflictResolver` is for those that do). `merge` puts what the person changed on top
of the record as it is now, so the next save goes through, and names what somebody else changed.
`view` says it above the fields.

    merge fields { base = as it was opened, mine = as it stands, theirs = as the server has it }

The three are values of one kind: the state of a `Klar.Form`, or a record of the form's values.

-}

import Context exposing (Context)
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


type alias Versions a =
    { base : a, mine : a, theirs : a }


type Field a
    = Field { keep : Versions a -> a -> a, change : Versions a -> Maybe Change }


{-| A field somebody else changed: its value now, and the person's own where both changed it.
-}
type alias Change =
    { label : String, now : String, yours : Maybe String }


field : String -> { get : a -> b, set : b -> a -> a, text : b -> String } -> Field a
field label { get, set, text } =
    Field
        { keep =
            \{ base, mine } ->
                if get mine == get base then
                    identity

                else
                    set (get mine)
        , change =
            \{ base, mine, theirs } ->
                if get theirs == get base || get theirs == get mine then
                    Nothing

                else
                    Just
                        { label = label
                        , now = text (get theirs)
                        , yours =
                            if get mine == get base then
                                Nothing

                            else
                                Just (text (get mine))
                        }
        }


merge : List (Field a) -> Versions a -> { merged : a, changes : List Change }
merge fields versions =
    { merged = List.foldl (\(Field f) -> f.keep versions) versions.theirs fields
    , changes = List.filterMap (\(Field f) -> f.change versions) fields
    }


line : Locale -> Change -> String
line locale change =
    let
        t nb en =
            Locale.pick locale { nb = nb, en = en }

        shown value =
            if String.trim value == "" then
                t "tomt" "empty"

            else if String.length value > 80 then
                String.left 80 value ++ "..."

            else
                value
    in
    change.label
        ++ t " er nå " " is now "
        ++ shown change.now
        ++ "."
        ++ (case change.yours of
                Just yours ->
                    t " Lagrer du, blir det " " Saving changes it to " ++ shown yours ++ "."

                Nothing ->
                    ""
           )


{-| The id takes the focus (`Klar.focus id`) when the save is refused.
-}
view : Context -> String -> Maybe (List Change) -> Html msg
view ctx id conflict =
    case conflict of
        Just changes ->
            Ui.landing id
                [ Alert.viewWith
                    [ Alert.tone Theme.Warning
                    , Alert.title (Ui.pick ctx "Noen andre lagret først" "Someone else saved this first")
                    , Alert.settings ctx.settings
                    ]
                    [ Layout.stack [ Layout.gap 1 ]
                        (List.map (line (Ui.lang ctx) >> Text.paragraph) changes
                            ++ [ Text.paragraph (Ui.pick ctx "Det du har endret, er beholdt. Lagre på nytt når du har sett over verdiene." "What you changed is kept. Save again when you have checked the values.") ]
                        )
                    ]
                ]

        Nothing ->
            Html.text ""
