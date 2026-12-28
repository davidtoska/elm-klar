module Page.Admin exposing (Msg, Out(..), State, init, open, overlays, update, view)

{-| The administration of people (screens 27 to 29): the users, one user and the roles.
One state and one message for the three routes, so `Main` wires them once.
-}

import Api
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Page.Admin.Queues as Queues
import Page.Admin.Roles as Roles
import Page.Admin.Tags as Tags
import Page.Admin.Topics as Topics
import Page.Admin.UserEdit as UserEdit
import Page.Admin.Users as Users
import Route exposing (Route)


type Out
    = Stay
    | Expired


type alias State =
    { users : Users.State
    , edit : UserEdit.State
    , roles : Roles.State
    , queues : Queues.State
    , tags : Tags.State
    , topics : Topics.State
    }


type Msg
    = UsersMsg Users.Msg
    | EditMsg UserEdit.Msg
    | RolesMsg Roles.Msg
    | QueuesMsg Queues.Msg
    | TagsMsg Tags.Msg
    | TopicsMsg Topics.Msg


init : KlarApi.Keys -> Locale -> State
init before l =
    let
        ( keys, part ) =
            Api.parts before
    in
    { users = Users.init keys l
    , edit = UserEdit.init (part "user") l
    , roles = Roles.init
    , queues = Queues.init (part "queue") l
    , tags = Tags.init (part "tag") l
    , topics = Topics.init (part "topic")
    }


open : Locale -> Route -> State -> ( State, Cmd Msg, Out )
open l route state =
    case route of
        Route.Users ->
            let
                ( users, cmd, expired ) =
                    Users.open l state.users
            in
            ( { state | users = users }, Cmd.map UsersMsg cmd, out expired )

        Route.UserEdit id ->
            let
                ( edit, cmd ) =
                    UserEdit.open l id state.edit
            in
            ( { state | edit = edit }, Cmd.map EditMsg cmd, Stay )

        Route.Roles ->
            let
                ( roles, cmd ) =
                    Roles.open l state.roles
            in
            ( { state | roles = roles }, Cmd.map RolesMsg cmd, Stay )

        Route.Queues ->
            let
                ( queues, cmd ) =
                    Queues.open l state.queues
            in
            ( { state | queues = queues }, Cmd.map QueuesMsg cmd, Stay )

        Route.Tags ->
            let
                ( tags, cmd ) =
                    Tags.open l state.tags
            in
            ( { state | tags = tags }, Cmd.map TagsMsg cmd, Stay )

        Route.Topics ->
            let
                ( topics, cmd ) =
                    Topics.open l state.topics
            in
            ( { state | topics = topics }, Cmd.map TopicsMsg cmd, Stay )

        _ ->
            ( state, Cmd.none, Stay )


out : Bool -> Out
out expired =
    if expired then
        Expired

    else
        Stay


update : Locale -> Msg -> State -> ( State, Cmd Msg, Out )
update l msg state =
    case msg of
        UsersMsg inner ->
            let
                ( users, cmd, expired ) =
                    Users.update l inner state.users
            in
            ( { state | users = users }, Cmd.map UsersMsg cmd, out expired )

        EditMsg inner ->
            let
                ( edit, cmd, expired ) =
                    UserEdit.update l inner state.edit
            in
            ( { state | edit = edit }, Cmd.map EditMsg cmd, out expired )

        RolesMsg inner ->
            let
                ( roles, cmd, expired ) =
                    Roles.update l inner state.roles
            in
            ( { state | roles = roles }, Cmd.map RolesMsg cmd, out expired )

        QueuesMsg inner ->
            let
                ( queues, cmd, expired ) =
                    Queues.update l inner state.queues
            in
            ( { state | queues = queues }, Cmd.map QueuesMsg cmd, out expired )

        TagsMsg inner ->
            let
                ( tags, cmd, expired ) =
                    Tags.update l inner state.tags
            in
            ( { state | tags = tags }, Cmd.map TagsMsg cmd, out expired )

        TopicsMsg inner ->
            let
                ( topics, cmd, expired ) =
                    Topics.update l inner state.topics
            in
            ( { state | topics = topics }, Cmd.map TopicsMsg cmd, out expired )


view : Settings -> Int -> Route -> State -> Html Msg
view settings selfId route state =
    case route of
        Route.UserEdit _ ->
            UserEdit.view settings selfId state.edit |> Html.map EditMsg

        Route.Roles ->
            Roles.view settings state.roles |> Html.map RolesMsg

        Route.Queues ->
            Queues.view settings state.queues |> Html.map QueuesMsg

        Route.Tags ->
            Tags.view settings state.tags |> Html.map TagsMsg

        Route.Topics ->
            Topics.view settings state.topics |> Html.map TopicsMsg

        _ ->
            Users.view settings state.users |> Html.map UsersMsg


overlays : Settings -> Route -> State -> List (Overlay Msg)
overlays settings route state =
    case route of
        Route.Users ->
            Users.overlays settings state.users |> List.map (Overlay.map UsersMsg)

        Route.UserEdit _ ->
            UserEdit.overlays settings state.edit |> List.map (Overlay.map EditMsg)

        Route.Queues ->
            Queues.overlays settings state.queues |> List.map (Overlay.map QueuesMsg)

        Route.Tags ->
            Tags.overlays settings state.tags |> List.map (Overlay.map TagsMsg)

        Route.Topics ->
            Topics.overlays settings state.topics |> List.map (Overlay.map TopicsMsg)

        _ ->
            []
