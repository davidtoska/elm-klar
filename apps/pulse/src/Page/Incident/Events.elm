module Page.Incident.Events exposing (view)

{-| One event of the incident timeline, with the tone of its kind. A note and a public update are Markdown: the line shows
their words without the marks, and a text with formatting (a link, a list, code) folds out as it was previewed.
-}

import Api.Incidents exposing (Event)
import Copy.Incidents as Copy
import Klar.Markdown as Markdown
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Ui


view : Settings -> Event -> Timeline.Event msg
view settings e =
    Timeline.event (String.fromInt e.id) e.at (Copy.kindName (Settings.locale settings) e.kind)
        |> Timeline.withDescription (Ui.eventText e)
        |> (if Ui.eventText e == String.join " " (String.words e.body) then
                identity

            else
                Timeline.withDetails (Markdown.view [ Markdown.headingOffset 3, Markdown.settings settings ] e.body)
           )
        |> Timeline.withTone (kindTone e.kind)
        |> (case e.actor of
                Just who ->
                    Timeline.withAuthor who.name

                Nothing ->
                    identity
           )


kindTone : String -> Theme.Tone
kindTone kind =
    case kind of
        "opened" ->
            Theme.Danger

        "alert" ->
            Theme.Warning

        "recovered" ->
            Theme.Success

        "ack" ->
            Theme.Success

        "rollback" ->
            Theme.Info

        "escalate" ->
            Theme.Warning

        _ ->
            Theme.Neutral
