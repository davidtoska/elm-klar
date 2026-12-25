module Copy.Activity exposing (feedLine, line)

{-| One sentence of an issue's history, in both languages: "Mia changed priority from High to
Urgent". Built from the activity row's kind, field and values; `statusName` turns a status key into
the project's name for it.
-}

import Copy
import Klar.Date as Date
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


{-| The sentence of a row that comes with the values as a person reads them (the activity feeds): a
status by its name in the project of the issue.
-}
feedLine : Locale -> { row | actorName : String, kind : String, field : String, oldValue : String, newValue : String, oldName : String, newName : String } -> String
feedLine l r =
    let
        nameOf key =
            if key == r.oldValue && r.oldName /= "" then
                r.oldName

            else if key == r.newValue && r.newName /= "" then
                r.newName

            else
                key
    in
    line l nameOf { actor = r.actorName, kind = r.kind, field = r.field, old = r.oldValue, new = r.newValue }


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

            else if field == "startDate" || field == "dueDate" then
                Date.fromIso text |> Maybe.map (Format.date l) |> Maybe.withDefault text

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

        "triaged" ->
            a.actor
                ++ (case a.new of
                        "accept" ->
                            pick " accepted the issue" " godtok saken"

                        "duplicate" ->
                            pick " closed the issue as a duplicate" " lukket saken som duplikat"

                        "decline" ->
                            pick " declined the issue" " avslo saken"

                        _ ->
                            pick " triaged the issue" " sorterte saken"
                   )

        "closedAs" ->
            a.actor
                ++ (case a.new of
                        "duplicate" ->
                            pick " closed the issue as a duplicate" " lukket saken som duplikat"

                        "wontfix" ->
                            pick " closed the issue without doing it" " lukket saken uten å gjøre den"

                        _ ->
                            pick " closed the issue" " lukket saken"
                   )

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
