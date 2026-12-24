module Copy.Activity exposing (line)

{-| One sentence of an issue's history, in both languages: "Mia changed priority from High to
Urgent". Built from the activity row's kind, field and values; `statusName` turns a status key into
the project's name for it.
-}

import Copy
import Klar.Locale as Locale exposing (Locale)


line :
    Locale
    -> (String -> String)
    -> { actor : String, kind : String, field : String, old : String, new : String }
    -> String
line l statusName a =
    let
        pick en nb =
            Locale.pick l { en = en, nb = nb }

        value field text =
            if text == "" then
                pick "none" "ingen"

            else if field == "status" then
                statusName text

            else if field == "priority" then
                Copy.priorityName l text

            else if field == "type" then
                Copy.issueType l text

            else
                text
    in
    case a.kind of
        "created" ->
            a.actor ++ pick " created the issue" " opprettet saken"

        "commented" ->
            a.actor ++ pick " commented" " kommenterte"

        "attached" ->
            a.actor ++ pick " attached " " la ved " ++ a.new

        "detached" ->
            a.actor ++ pick " deleted the attachment " " slettet vedlegget " ++ a.old

        "reopened" ->
            a.actor ++ pick " reopened the issue" " gjenåpnet saken"

        "undone" ->
            if a.field == "description" then
                a.actor ++ pick " undid the change of the description" " angret endringen av beskrivelsen"

            else
                a.actor
                    ++ pick " undid the change of " " angret endringen av "
                    ++ String.toLower (Copy.fieldName l a.field)
                    ++ pick " (back to " " (tilbake til "
                    ++ value a.field a.new
                    ++ ")"

        _ ->
            if a.field == "description" then
                a.actor ++ pick " edited the description" " endret beskrivelsen"

            else
                a.actor
                    ++ pick " changed " " endret "
                    ++ String.toLower (Copy.fieldName l a.field)
                    ++ pick " from " " fra "
                    ++ value a.field a.old
                    ++ pick " to " " til "
                    ++ value a.field a.new
