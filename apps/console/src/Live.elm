module Live exposing (Answer, State, button, init, isRunning, request, setVisible, toggle, withLatest)

{-| The live mark and the changes poll (COMMON 1.17). While the tab is visible and the person has
not paused it, Main asks `GET /api/changes?since=<latest audit id>` every `pollMs`; the answer names
the entities written since, and the page that shows them asks again (`Pages.refresh`). The mark
in the top bar says "Live" or "Paused" and is a toggle.
-}

import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Transport


type alias State =
    { paused : Bool
    , visible : Bool
    , latest : Int
    }


{-| `unread` and `newestNotification` say how the inbox behind the bell stands (`Shell.Bell.sync`).
-}
type alias Answer =
    { latest : Int
    , entities : List String
    , unread : Int
    , newestNotification : Int
    }


init : State
init =
    { paused = False, visible = True, latest = 0 }


isRunning : State -> Bool
isRunning state =
    not state.paused && state.visible


toggle : State -> State
toggle state =
    { state | paused = not state.paused }


setVisible : Bool -> State -> State
setVisible visible state =
    { state | visible = visible }


withLatest : Int -> State -> State
withLatest latest state =
    { state | latest = latest }


answerDecoder : Decoder Answer
answerDecoder =
    Decode.map4 Answer
        (Decode.field "latest" Decode.int)
        (Decode.field "entities" (Decode.list Decode.string))
        (Decode.field "unread" Decode.int)
        (Decode.field "newestNotification" Decode.int)


request : Settings -> State -> (Result Remote.Problem Answer -> msg) -> Cmd msg
request settings state =
    Transport.send (Settings.locale settings) (KlarApi.get ("/api/changes?since=" ++ String.fromInt state.latest) answerDecoder)


label : Locale -> Bool -> String
label locale paused =
    if paused then
        Locale.pick locale { nb = "Satt på pause", en = "Paused" }

    else
        Locale.pick locale { nb = "Live", en = "Live" }


hint : Locale -> Bool -> String
hint locale paused =
    if paused then
        Locale.pick locale { nb = "Sett oppdateringene i gang igjen", en = "Resume live updates" }

    else
        Locale.pick locale { nb = "Sett oppdateringene på pause", en = "Pause live updates" }


{-| The mark: a toggle button that says whether the screen follows the changes.
-}
button : Settings -> msg -> State -> Html msg
button settings onToggle state =
    let
        locale =
            Settings.locale settings
    in
    Button.view
        [ Button.ghost
        , Button.small
        , Button.id "live-toggle"
        , Button.icon
            (if state.paused then
                Icon.pause

             else
                Icon.activity
            )
        , Button.pressed (not state.paused)
        , Button.ariaLabel (hint locale state.paused)
        , Button.onClick onToggle
        , Button.settings settings
        ]
        (label locale state.paused)
