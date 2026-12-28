module Copy.Notices exposing (words)

{-| The notices of the bell in words. The server keeps a code and the values that go with it, so a notice is told in the
language the screen shows now, and its times in the person's own zone.
-}

import Dict
import Klar.Api as KlarApi
import Klar.Date as Date
import Klar.Format as Format
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Time


{-| The title of a notice and the line under it. A notice from before the server kept codes has its finished sentence in
the values `title` and `body`, which no code uses, and is told as it was written.
-}
words : Settings -> KlarApi.Notification -> { title : String, body : String }
words settings notice =
    let
        l =
            Settings.locale settings

        pick en nb =
            Locale.pick l { en = en, nb = nb }

        value name =
            Dict.get name notice.params |> Maybe.withDefault ""

        told title parts =
            { title = title, body = List.filter ((/=) "") parts |> String.join " " }

        moment name =
            String.toInt (value name) |> Maybe.map (Time.millisToPosix >> Settings.dateTime settings) |> Maybe.withDefault ""
    in
    if Dict.member "body" notice.params then
        { title = value "title", body = value "body" }

    else
        case notice.kind of
            "page" ->
                told (pick "You are being paged: " "Du blir varslet: " ++ value "incident") [ value "subject" ]

            "error.regressed" ->
                told (pick "Regressed: " "Kommet tilbake: " ++ value "error") [ value "service", value "version" ]

            "oncall.override" ->
                told (pick "On-call change in " "Endring i vaktplanen " ++ value "schedule")
                    [ value "by"
                    , case value "change" of
                        "changed" ->
                            pick "changed an override:" "endret et vaktbytte:"

                        "removed" ->
                            pick "removed an override:" "slettet et vaktbytte:"

                        _ ->
                            pick "added an override:" "la til et vaktbytte:"
                    , moment "from" ++ " – " ++ moment "to"
                    ]

            "postmortem.review" ->
                told (pick "Review requested: " "Gjennomgang ønskes: " ++ value "incident") [ value "postmortem" ]

            "postmortem.reviewed" ->
                told
                    ((if value "decision" == "approved" then
                        pick "Approved: " "Godkjent: "

                      else
                        pick "Changes asked for: " "Endringer ønskes: "
                     )
                        ++ value "incident"
                    )
                    [ value "by" ++ ":", value "postmortem" ]

            "postmortem.published" ->
                told (pick "Published: " "Publisert: " ++ value "incident") [ value "postmortem" ]

            "postmortem.comment" ->
                told (pick "Comment on " "Kommentar til " ++ value "incident") [ value "by" ++ ":", value "text" ]

            "actionItem.assigned" ->
                told
                    (pick "Action item for you, due " "Tiltak til deg, frist "
                        ++ (Date.fromIso (value "due") |> Maybe.map (Format.date l) |> Maybe.withDefault (value "due"))
                    )
                    [ value "item" ]

            _ ->
                -- a kind this page does not know, from a newer server
                told (pick "Something happened" "Noe skjedde") []
