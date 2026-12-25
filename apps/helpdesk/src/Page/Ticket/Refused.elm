module Page.Ticket.Refused exposing (Conflict, conflict, error, isReady, onTop, showError, whenReady)

{-| The two messages above the ticket's properties about a change that was not saved: somebody
else changed the ticket, or the server refused it. The field that was changed can be a whole
screen below them, so a message takes the focus when it comes, which also brings it into view.
-}

import Api.Changes exposing (Change)
import Api.Tickets as Api
import Copy
import Copy.Names as Names
import Copy.Properties as Props
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Page.Ticket.Wanted as Wanted exposing (Wanted)
import Trail


{-| What the person wanted, and the ticket as it was then: the version that was refused.
-}
type alias Conflict =
    { wanted : Wanted, before : Api.Ticket }


{-| The person's own change on top of the ticket as it is now.
-}
onTop : Api.Ticket -> Conflict -> Wanted
onTop now { wanted, before } =
    Wanted.onTop { before = Wanted.wantedOf before, mine = wanted } (Wanted.wantedOf now)


{-| What somebody else changed meanwhile, in the words of the History tab.
-}
theirs : Settings -> Conflict -> Api.Ticket -> String
theirs settings { before } now =
    let
        l =
            Settings.locale settings

        filled text =
            if text == "" then
                Nothing

            else
                Just text

        change : String -> (Api.Ticket -> Maybe String) -> Maybe Change
        change name read =
            if read before == read now then
                Nothing

            else
                Just { field = name, from = Just (read before |> Maybe.withDefault (Copy.p l "ingen" "none")), to = read now }
    in
    [ change "subject" (.subject >> Just)
    , change "status" (.status >> Just)
    , change "waitingOn" (.waitingOn >> filled)
    , change "priority" (.priority >> Just)
    , change "queueId" (.queue >> Just)
    , change "assigneeId" .assignee
    , change "topicId" (\t -> filled (Copy.p l t.topicNb t.topic))
    , change "tags" (.tags >> List.map .name >> String.join ", " >> filled)
    ]
        |> List.filterMap identity
        |> Trail.changes settings


{-| The question can be answered when the ticket as it is now is here: an answer before that
would be refused for the same version again.
-}
isReady : Maybe Conflict -> Maybe Api.Ticket -> Bool
isReady refused ticket =
    Maybe.map2 (\r t -> t.version /= r.before.version) refused ticket |> Maybe.withDefault False


{-| The focus goes to the question at the moment it can be answered, once.
-}
whenReady : msg -> Maybe Conflict -> { before : Maybe Api.Ticket, now : Maybe Api.Ticket } -> Cmd msg
whenReady done refused { before, now } =
    if isReady refused now && not (isReady refused before) then
        Klar.focus keepId done

    else
        Cmd.none


{-| The question says what the other person changed and which field of mine is written on top.
-}
conflict : Settings -> { keep : msg, theirs : msg } -> Conflict -> Api.Ticket -> Html msg
conflict settings on refused now =
    let
        l =
            Settings.locale settings

        mine =
            Wanted.changed (Wanted.wantedOf refused.before) refused.wanted |> List.map (Names.field l)
    in
    Alert.view
        [ Alert.tone Theme.Warning
        , Alert.id "ticket-conflict"
        , Alert.title (Props.conflictTitle l)
        , Alert.actions
            [ Button.view [ Button.primary, Button.small, Button.id keepId, Button.onClick on.keep, Button.settings settings ] (Props.keepMine l)
            , Button.view [ Button.secondary, Button.small, Button.id "conflict-theirs", Button.onClick on.theirs, Button.settings settings ] (Props.takeTheirs l)
            ]
        , Alert.settings settings
        ]
        (Props.conflictText l { theirs = theirs settings refused now, mine = String.join ", " mine })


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
