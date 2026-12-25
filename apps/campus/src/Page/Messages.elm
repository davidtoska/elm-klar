module Page.Messages exposing (Model, Msg, enter, overlays, update, view)

{-| Messages to guardians (screen 31): the list, a new message, one message (a draft opens in the
composer, a sent one as a read-only page) and the guardian's inbox. One page for Main: the route
says which of them is open.
-}

import Api
import Api.Messages as Messages exposing (Message)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Layout as Layout
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Page.MessageCompose
import Page.MessageDetail
import Page.MessageInbox
import Page.MessageList
import Query
import Route exposing (Route)
import Ui exposing (Effect(..))


type Model
    = Listing Page.MessageList.Model
    | Opening Int String (Remote Message)
    | Composing Page.MessageCompose.Model
    | Reading Page.MessageDetail.Model
    | Inbox Page.MessageInbox.Model


type Msg
    = ListMsg Page.MessageList.Msg
    | GotMessage (Result Api.Failure Message)
    | Reopen
    | ComposeMsg Page.MessageCompose.Msg
    | DetailMsg Page.MessageDetail.Msg
    | InboxMsg Page.MessageInbox.Msg


{-| The route was entered; `kept` is the page that was open, so that a list keeps itself when only
its query changed.
-}
enter : Context -> String -> Route -> String -> Maybe Model -> ( Model, Cmd Msg, Effect )
enter context nonce route query kept =
    case route of
        Route.Messages ->
            let
                previous =
                    case kept of
                        Just (Listing open) ->
                            open

                        _ ->
                            Page.MessageList.init

                ( list, cmd, effect ) =
                    Page.MessageList.enter context query previous
            in
            ( Listing list, Cmd.map ListMsg cmd, effect )

        Route.MessageNew ->
            let
                ( composer, cmd ) =
                    Page.MessageCompose.init context nonce Nothing (studentsOf query)
            in
            ( Composing composer, Cmd.map ComposeMsg cmd, NoEffect )

        Route.MessageDetail id ->
            ( Opening id nonce Remote.Loading, load context id, NoEffect )

        _ ->
            let
                ( inbox, cmd ) =
                    Page.MessageInbox.init context nonce
            in
            ( Inbox inbox, Cmd.map InboxMsg cmd, NoEffect )


{-| `?students=3,5,8`: the students a bulk action on the students list chose.
-}
studentsOf : String -> List Int
studentsOf query =
    Query.param "students" query
        |> Maybe.map (String.split ",")
        |> Maybe.withDefault []
        |> List.filterMap String.toInt


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/messages/" ++ String.fromInt id) Messages.messageDecoder GotMessage


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case ( msg, model ) of
        ( ListMsg inner, Listing list ) ->
            let
                ( next, cmd, effect ) =
                    Page.MessageList.update context inner list
            in
            ( Listing next, Cmd.map ListMsg cmd, effect )

        ( GotMessage result, Opening id nonce previous ) ->
            case result of
                Ok message ->
                    if message.row.status == "draft" then
                        let
                            ( composer, cmd ) =
                                Page.MessageCompose.init context nonce (Just message) []
                        in
                        ( Composing composer, Cmd.map ComposeMsg cmd, NoEffect )

                    else
                        let
                            ( reading, cmd ) =
                                Page.MessageDetail.init context message
                        in
                        ( Reading reading, Cmd.map DetailMsg cmd, NoEffect )

                Err _ ->
                    let
                        ( settled, effect ) =
                            Ui.settle previous result
                    in
                    ( Opening id nonce settled, Cmd.none, effect )

        ( Reopen, Opening id nonce previous ) ->
            ( Opening id nonce (Remote.refresh previous), load context id, NoEffect )

        ( ComposeMsg inner, Composing composer ) ->
            let
                ( next, cmd, effect ) =
                    Page.MessageCompose.update context inner composer
            in
            case next.sent of
                Just message ->
                    -- a draft opened at its own address keeps that address when it is sent, so the page turns
                    -- to the sent message here and not through the route
                    let
                        ( reading, readingCmd ) =
                            Page.MessageDetail.init context message
                    in
                    ( Reading reading, Cmd.map DetailMsg readingCmd, effect )

                Nothing ->
                    ( Composing next, Cmd.map ComposeMsg cmd, effect )

        ( DetailMsg inner, Reading reading ) ->
            let
                ( next, cmd, effect ) =
                    Page.MessageDetail.update context inner reading
            in
            ( Reading next, Cmd.map DetailMsg cmd, effect )

        ( InboxMsg inner, Inbox inbox ) ->
            let
                ( next, cmd, effect ) =
                    Page.MessageInbox.update context inner inbox
            in
            ( Inbox next, Cmd.map InboxMsg cmd, effect )

        _ ->
            ( model, Cmd.none, NoEffect )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    case model of
        Composing composer ->
            List.map (Overlay.map ComposeMsg) (Page.MessageCompose.overlays context composer)

        _ ->
            []


view : Context -> Model -> Html Msg
view context model =
    case model of
        Listing list ->
            Html.map ListMsg (Page.MessageList.view context list)

        Opening _ _ message ->
            Layout.stack [ Layout.gap 4 ]
                (RemoteView.view [ RemoteView.onRetry Reopen, RemoteView.settings context.settings ] message (\_ -> []))

        Composing composer ->
            Html.map ComposeMsg (Page.MessageCompose.view context composer)

        Reading reading ->
            Html.map DetailMsg (Page.MessageDetail.view context reading)

        Inbox inbox ->
            Html.map InboxMsg (Page.MessageInbox.view context inbox)
