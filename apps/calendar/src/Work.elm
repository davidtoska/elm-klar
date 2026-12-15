module Work exposing (Model, Msg, init, load, session, subscriptions, unread, update, viewGoogle, viewInbox, viewWorkplace)

{-| The two parts of Northstar that are not the calendar: the company workplace and the
connections (Google, the inbox of invitations). Both belong to one sign-in: their answers
carry the number of the session that asked, and an answer from an earlier session is
dropped.
-}

import Connections
import Html exposing (Html)
import Time
import Workplace
import Workplace.View


type alias Model =
    { workplace : Workplace.Model
    , connections : Connections.Model
    , session : Int
    }


type Msg
    = WorkplaceMsg Int Workplace.Msg
    | ConnectionsMsg Int Connections.Msg


{-| Nothing loaded, for session number `n`.
-}
init : Int -> Model
init n =
    { workplace = Workplace.init n, connections = Connections.init n, session = n }


session : Model -> Int
session model =
    model.session


{-| A person has signed in: session number `n` begins and both parts load.
-}
load : Int -> ( Model, Cmd Msg )
load n =
    let
        ( workplace, cmd ) =
            Workplace.load (Workplace.init n)

        ( connections, connectionCmd ) =
            Connections.load (Connections.init n)
    in
    ( { workplace = workplace, connections = connections, session = n }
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
update : { now : Time.Posix, active : Bool } -> Msg -> Model -> ( Model, Cmd Msg )
update env msg model =
    case msg of
        WorkplaceMsg n inner ->
            if n /= model.session || not env.active then
                ( model, Cmd.none )

            else
                Workplace.update inner (Workplace.withClock (Time.posixToMillis env.now) model.workplace)
                    |> Tuple.mapBoth (\s -> { model | workplace = s }) (Cmd.map (WorkplaceMsg n))

        ConnectionsMsg n inner ->
            if n /= model.session || not env.active then
                ( model, Cmd.none )

            else
                Connections.update inner (Connections.withClock (Time.posixToMillis env.now) model.connections)
                    |> Tuple.mapBoth (\s -> { model | connections = s }) (Cmd.map (ConnectionsMsg n))


unread : Model -> Int
unread model =
    Connections.unread model.connections


viewWorkplace : Model -> Html Msg
viewWorkplace model =
    Workplace.View.view model.workplace |> Html.map (WorkplaceMsg model.session)


viewInbox : Model -> Html Msg
viewInbox model =
    Connections.viewInbox model.connections |> Html.map (ConnectionsMsg model.session)


viewGoogle : Model -> Html Msg
viewGoogle model =
    Connections.viewGoogle model.connections |> Html.map (ConnectionsMsg model.session)
