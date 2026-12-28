module Copy.Trail exposing (change, summary)

{-| The lines of the audit log that klar-go writes, in words: a change of the preferences and of the saved views. The names of
the actions and the record types are in `Copy.Admin`.
-}

import Copy.Preferences as Preferences
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


{-| The summary of a line in the language of the screen. The server wrote it when it happened; the two that klar-go writes
are always English.
-}
summary : Locale -> String -> String
summary l text =
    if text == "Preferences changed" then
        pick l text "Innstillingene er endret"

    else if String.startsWith "Saved views changed: " text then
        pick l text ("Lagrede visninger endret: " ++ String.dropLeft 21 text)

    else
        text


{-| One changed field of a line. The preferences are told in the words of the settings page; the fields of the other records
keep their names and values.
-}
change : Locale -> { entity : String, field : String, from : Maybe String, to : Maybe String } -> { label : String, before : Maybe String, after : Maybe String }
change l c =
    case ( c.entity, List.filter (.code >> (==) c.field) Preferences.all ) of
        ( "preferences", setting :: _ ) ->
            let
                word code =
                    List.filter (Tuple.first >> (==) code) setting.choices |> List.head |> Maybe.map (Tuple.second >> (|>) l) |> Maybe.withDefault code
            in
            { label = setting.label l, before = Maybe.map word c.from, after = Maybe.map word c.to }

        _ ->
            { label = c.field, before = c.from, after = c.to }
