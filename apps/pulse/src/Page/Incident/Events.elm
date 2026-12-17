module Page.Incident.Events exposing (view)

{-| One event of the incident timeline, with the tone of its kind.
-}

import Api.Incidents exposing (Event)
import Copy.Incidents as Copy
import Klar.Locale exposing (Locale)
import Klar.Theme as Theme
import Klar.Timeline as Timeline


view : Locale -> Event -> Timeline.Event msg
view l e =
    Timeline.event (String.fromInt e.id) e.at (Copy.kindName l e.kind)
        |> Timeline.withDescription e.body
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
