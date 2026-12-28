module Work exposing (Model, Msg, googleOverlays, init, left, load, session, showShare, subscriptions, unread, update, viewGoogle, viewInbox, viewWorkplace)

{-| The two parts of Northstar that are not the calendar: the company workplace and the
connections (Google, the inbox of invitations). Both belong to one sign-in: their answers
carry the number of the session that asked, and an answer from an earlier session is
dropped.
-}

import Connections
import Context exposing (Context)
import Html exposing (Html)
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Workplace
import Workplace.View


type alias Model =
    { workplace : Workplace.Model
    , connections : Connections.Model
    , session : Int
    , seed : String
    }


type Msg
    = WorkplaceMsg Int Workplace.Msg
    | ConnectionsMsg Int Connections.Msg


{-| Nothing loaded, for session number `n`; the keys of the writes begin with the seed.
-}
init : String -> Int -> Model
init seed n =
    { workplace = Workplace.init seed, connections = Connections.init seed, session = n, seed = seed }


session : Model -> Int
session model =
    model.session


{-| A person has signed in: session number `n` begins and both parts load.
-}
load : String -> Int -> ( Model, Cmd Msg )
load seed n =
    let
        ( workplace, cmd ) =
            Workplace.load (Workplace.init seed)

        ( connections, connectionCmd ) =
            Connections.load (Connections.init seed)
    in
    ( { workplace = workplace, connections = connections, session = n, seed = seed }
    , Cmd.batch [ Cmd.map (WorkplaceMsg n) cmd, Cmd.map (ConnectionsMsg n) connectionCmd ]
    )


subscriptions : Bool -> Model -> Sub Msg
subscriptions active model =
    if active then
        Sub.map (ConnectionsMsg model.session) (Connections.subscriptions model.connections)

    else
        Sub.none


{-| Nothing is sent while `active` is false (nobody is signed in, or the sign-out is on
its way and a request would be refused).
-}
update : { active : Bool, locale : Locale } -> Msg -> Model -> ( Model, Cmd Msg )
update env msg model =
    case msg of
        WorkplaceMsg n inner ->
            if n /= model.session || not env.active then
                ( model, Cmd.none )

            else
                Workplace.update env.locale inner model.workplace
                    |> Tuple.mapBoth (\s -> { model | workplace = s }) (Cmd.map (WorkplaceMsg n))

        ConnectionsMsg n inner ->
            if n /= model.session || not env.active then
                ( model, Cmd.none )

            else
                Connections.update env.locale inner model.connections
                    |> Tuple.mapBoth (\s -> { model | connections = s }) (Cmd.map (ConnectionsMsg n))


{-| Another page is open: neither part tells again of a write that is done.
-}
left : Model -> Model
left model =
    { model | workplace = Workplace.left model.workplace, connections = Connections.left model.connections }


{-| The invitation of a shared calendar gets the focus on the invitations page.
-}
showShare : String -> Model -> ( Model, Cmd Msg )
showShare id model =
    Connections.showShare id model.connections
        |> Tuple.mapBoth (\s -> { model | connections = s }) (Cmd.map (ConnectionsMsg model.session))


unread : Model -> Int
unread model =
    Connections.unread model.connections


viewWorkplace : Context -> Model -> Html Msg
viewWorkplace ctx model =
    Workplace.View.view ctx model.workplace |> Html.map (WorkplaceMsg model.session)


viewInbox : Context -> Model -> Html Msg
viewInbox ctx model =
    Connections.viewInbox ctx model.connections |> Html.map (ConnectionsMsg model.session)


googleOverlays : Context -> Model -> List (Overlay Msg)
googleOverlays ctx model =
    Connections.overlays ctx model.connections |> List.map (Overlay.map (ConnectionsMsg model.session))


viewGoogle : Context -> Model -> Html Msg
viewGoogle ctx model =
    Connections.viewGoogle ctx model.connections |> Html.map (ConnectionsMsg model.session)
