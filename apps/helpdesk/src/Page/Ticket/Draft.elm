module Page.Ticket.Draft exposing (State(..), view, waits)

{-| Where the draft of a reply is: typed only, on its way to the server, or kept there, and
the line under the reply box that says so.
-}

import Copy.Conversation as Copy
import Html exposing (Html)
import Klar.Format as Format
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Time


type State
    = NoDraft
    | Unsaved
    | Saving
    | Saved Time.Posix
    | DraftFailed


{-| Whether the box has a text that the server is not known to have.
-}
waits : State -> Bool
waits draft =
    case draft of
        NoDraft ->
            False

        Saved _ ->
            False

        _ ->
            True


view : Settings -> State -> Html msg
view settings draft =
    let
        l =
            Settings.locale settings
    in
    case draft of
        Saved at ->
            Text.caption (Copy.draftSaved l (Format.time (Settings.zone settings) at))

        Saving ->
            Text.caption (Copy.draftSaving l)

        DraftFailed ->
            Text.caption (Copy.draftFailed l)

        _ ->
            Html.text ""
