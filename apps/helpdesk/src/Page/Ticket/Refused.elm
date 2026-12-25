module Page.Ticket.Refused exposing (Conflict, conflict, error, isReady, showError, whenReady)

{-| The two messages above the ticket's properties about a change that was not saved: somebody
else changed the ticket, or the server refused it. The field that was changed can be a whole
screen below them, so a message takes the focus when it comes, which also brings it into view.
-}

import Api.Tickets as Api
import Copy
import Copy.Properties as Props
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Page.Ticket.Wanted exposing (Wanted)


{-| What the person wanted, and the version of the ticket it was refused for.
-}
type alias Conflict =
    { wanted : Wanted, version : Int }


{-| The question can be answered when the ticket as it is now is here: an answer before that
would be refused for the same version again.
-}
isReady : Maybe Conflict -> Maybe Api.Ticket -> Bool
isReady refused ticket =
    Maybe.map2 (\r t -> t.version /= r.version) refused ticket |> Maybe.withDefault False


{-| The focus goes to the question at the moment it can be answered, once.
-}
whenReady : msg -> Maybe Conflict -> { before : Maybe Api.Ticket, now : Maybe Api.Ticket } -> Cmd msg
whenReady done refused { before, now } =
    if isReady refused now && not (isReady refused before) then
        Klar.focus keepId done

    else
        Cmd.none


conflict : Settings -> { keep : msg, theirs : msg } -> Html msg
conflict settings on =
    let
        l =
            Settings.locale settings
    in
    Alert.view
        [ Alert.tone Theme.Warning
        , Alert.id "ticket-conflict"
        , Alert.actions
            [ Button.view [ Button.primary, Button.small, Button.id keepId, Button.onClick on.keep, Button.settings settings ] (Props.keepMine l)
            , Button.view [ Button.secondary, Button.small, Button.id "conflict-theirs", Button.onClick on.theirs, Button.settings settings ] (Props.takeTheirs l)
            ]
        , Alert.settings settings
        ]
        (Props.conflictTitle l)


error : Settings -> msg -> String -> Html msg
error settings onClose text =
    Alert.view
        [ Alert.tone Theme.Danger
        , Alert.id "ticket-prop-error"
        , Alert.actions [ Button.view [ Button.secondary, Button.small, Button.id closeId, Button.onClick onClose, Button.settings settings ] (Copy.close (Settings.locale settings)) ]
        , Alert.settings settings
        ]
        text


showError : msg -> Cmd msg
showError =
    Klar.focus closeId


keepId : String
keepId =
    "conflict-keep"


closeId : String
closeId =
    "ticket-prop-error-close"
