module Page.Users exposing (Model, Msg, init, update, urlChanged, view)

{-| Administration: the people who can sign in. A `ServerList` with the role, state and team filters in
`rule=`; Deactivate says which shifts lose their person, asks with `typeToConfirm` (the person's name) and ends their
sessions on the server; Activate opens the account again.
-}

import Api
import Api.Admin as Admin exposing (UserRow)
import Context exposing (Context, Out(..))
import Copy
import Copy.Admin as Copy
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Route
import Ui


type alias Model =
    { list : ServerList.State Int UserRow
    , confirm : ConfirmDialog.State
    , asking : Maybe UserRow
    , duties : Remote (List Admin.Duty)
    , keys : KlarApi.Keys
    , changed : Maybe Int
    }


type Msg
    = ListMsg (ServerList.Msg UserRow)
    | GotUsers ServerList.Request (Result Remote.Problem (ServerList.Answer UserRow))
    | Open UserRow
    | Ask UserRow
    | ConfirmMsg ConfirmDialog.Msg
    | Confirmed
    | Deactivated (KlarApi.Reply UserRow)
    | GotDuties Int (Result Remote.Problem (List Admin.Duty))
    | Activate UserRow
    | Activated (KlarApi.Reply UserRow)
    | Focused


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        base =
            (ServerList.init "users" []).state

        asked =
            ServerList.fromQueryString query base

        step =
            if List.isEmpty asked.requests then
                ServerList.refresh asked.state

            else
                asked
    in
    follow ctx { list = base, confirm = ConfirmDialog.init "deactivate-dialog", asking = Nothing, duties = Remote.NotAsked, keys = KlarApi.keys ctx.keySeed, changed = Nothing } step


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    follow ctx model (ServerList.fromQueryString query model.list)


follow : Context -> Model -> ServerList.Step Int UserRow -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    ( { model | list = step.state }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (fetch ctx) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ Replace ("/admin/users?" ++ ServerList.toQueryString step.state) ]
    )


fetch : Context -> ServerList.Request -> Cmd Msg
fetch ctx request =
    Api.get (Settings.locale ctx.settings) (Api.listUrl "/users" request) (KlarApi.pageDecoder Admin.userDecoder) (GotUsers request)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        GotUsers request (Err failure) ->
            if KlarApi.sessionEnded failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx model (ServerList.update (ServerList.got request (Err failure)) model.list)

        GotUsers request (Ok answer) ->
            let
                ( next, cmd, outs ) =
                    follow ctx { model | changed = Nothing } (ServerList.update (ServerList.got request (Ok answer)) model.list)
            in
            ( next, Cmd.batch [ cmd, Maybe.map (focusRow answer.rows) model.changed |> Maybe.withDefault Cmd.none ], outs )

        Focused ->
            ( model, Cmd.none, [] )

        Open row ->
            ( model, Cmd.none, [ Go (Route.UserEdit row.id) ] )

        Ask row ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open ("deactivate-user-" ++ String.fromInt row.id) model.confirm
            in
            ( { model | asking = Just row, duties = Remote.Loading, confirm = ConfirmDialog.clearFailure confirm }
            , Cmd.batch [ Cmd.map ConfirmMsg cmd, Api.get l ("/users/" ++ String.fromInt row.id) Admin.dutiesDecoder (GotDuties row.id) ]
            , []
            )

        GotDuties id result ->
            if Maybe.map .id model.asking == Just id then
                ( { model | duties = Remote.settle model.duties result }, Cmd.none, [] )

            else
                ( model, Cmd.none, [] )

        Activate row ->
            let
                ( keys, cmd ) =
                    switch l "activate" row Activated model.keys
            in
            ( { model | keys = keys }, cmd, [] )

        Activated reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> activated ctx l result { model | keys = keys })

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] )

        Confirmed ->
            case model.asking of
                Just row ->
                    let
                        ( keys, cmd ) =
                            switch l "deactivate" row Deactivated model.keys
                    in
                    ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }, cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Deactivated reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> deactivated ctx l result { model | keys = keys })


deactivated : Context -> Locale -> Result Remote.Problem UserRow -> Model -> ( Model, Cmd Msg, List Out )
deactivated ctx l result model =
    case result of
        Ok done ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.confirm

                ( next, listCmd, outs ) =
                    follow ctx { model | confirm = confirm, asking = Nothing, changed = Just done.id } (ServerList.refresh model.list)
            in
            ( next, Cmd.batch [ Cmd.map ConfirmMsg cmd, listCmd ], Notify Theme.Success (Copy.deactivatedToast l done.name) :: outs )

        Err failure ->
            if KlarApi.sessionEnded failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( { model | confirm = ConfirmDialog.setFailed failure model.confirm }, Cmd.none, [] )


{-| `activate` or `deactivate`. The server does not read the version, but it makes a second deactivation, after somebody has
activated the person again, another request than the first.
-}
switch : Locale -> String -> UserRow -> (KlarApi.Reply UserRow -> Msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd Msg )
switch l action row toMsg =
    Api.send l "POST" ("/users/" ++ String.fromInt row.id ++ "/" ++ action) (Just (E.object [ ( "version", E.int row.version ) ])) Admin.userDecoder toMsg


activated : Context -> Locale -> Result Remote.Problem UserRow -> Model -> ( Model, Cmd Msg, List Out )
activated ctx l result model =
    case result of
        Ok done ->
            follow ctx { model | changed = Just done.id } (ServerList.refresh model.list) |> (\( next, cmd, outs ) -> ( next, cmd, Notify Theme.Success (Copy.activatedToast l done.name) :: outs ))

        Err failure ->
            ( model
            , Cmd.none
            , [ if KlarApi.sessionEnded failure then
                    SessionEnded

                else
                    Notify Theme.Danger (Api.explain l failure)
              ]
            )


fields : Context -> List (Rule.Field UserRow)
fields ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    [ Rule.choiceField "role" (Copy.roleFilter l) (List.map (\r -> { value = r, label = Copy.roleName l r }) [ "admin", "lead", "engineer", "comms", "viewer" ]) .role
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "state"
        (Copy.stateFilter l)
        [ { value = "active", label = Copy.activeBadge l }, { value = "inactive", label = Copy.inactiveBadge l } ]
        (\u ->
            if u.active then
                "active"

            else
                "inactive"
        )
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "team" (Copy.teamFilter l) (List.map (\t -> { value = t.key, label = t.name }) ctx.teams) (.teams >> List.map .key >> String.join ",")
        |> Rule.withOperators [ Rule.Is ]
    ]


{-| After Activate or Deactivate the button that was pressed is another one, or gone with its row under a filter.
-}
focusRow : List UserRow -> Int -> Cmd Msg
focusRow rows id =
    Klar.focus
        (case List.filter (\row -> row.id == id) rows of
            row :: _ ->
                (if row.active then
                    "deactivate-user-"

                 else
                    "activate-user-"
                )
                    ++ String.fromInt id

            [] ->
                "users-scroll"
        )
        Focused


columns : Context -> List (Table.Column UserRow Msg)
columns ctx =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    [ Table.custom (id "name")
        (Copy.nameLabel l)
        (\row -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.UserEdit row.id))) row.name)
        [ Table.width 160, Table.sortText .name ]
    , Table.text (id "email") (Copy.emailColumn l) .email [ Table.minWidth 190 ]
    , Table.text (id "role") (Copy.roleColumn l) (.role >> Copy.roleName l) [ Table.width 130 ]
    , Table.text (id "teams") (Copy.teamColumn l) (.teams >> List.map .name >> String.join Copy.comma) [ Table.width 140, Table.unsortable ]
    , Table.custom (id "lastSignIn")
        (Copy.lastSignInColumn l)
        (\row -> Html.text (Maybe.map (Ui.timeText ctx.settings) row.lastSignIn |> Maybe.withDefault (Copy.neverSignedIn l)))
        [ Table.width 140 ]
    , Table.custom (id "active")
        (Copy.stateFilter l)
        (\row ->
            if row.active then
                Badge.view [ Badge.tone Theme.Success, Badge.dot, Badge.settings ctx.settings ] (Copy.activeBadge l)

            else
                Badge.view [ Badge.tone Theme.Neutral, Badge.settings ctx.settings ] (Copy.inactiveBadge l)
        )
        [ Table.width 110, Table.unsortable ]
    , Table.custom (id "actions")
        ""
        (\row ->
            if not row.active then
                Button.view
                    [ Button.small
                    , Button.id ("activate-user-" ++ String.fromInt row.id)
                    , Button.ariaLabel (Copy.activate l ++ " " ++ row.name)
                    , Button.onClick (Activate row)
                    , Button.settings ctx.settings
                    ]
                    (Copy.activate l)

            else if row.id /= ctx.user.id then
                Button.view
                    [ Button.small
                    , Button.secondary
                    , Button.id ("deactivate-user-" ++ String.fromInt row.id)
                    , Button.onClick (Ask row)
                    , Button.settings ctx.settings
                    ]
                    (Copy.deactivate l)

            else
                Html.text ""
        )
        [ Table.width 110, Table.unsortable ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        name =
            Maybe.map .name model.asking |> Maybe.withDefault ""
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.usersTitle l)
            , PageHeader.subtitle (Copy.usersLead l)
            , PageHeader.actions
                [ Button.view [ Button.primary, Button.id "new-user", Button.href (Link.internal (Route.href Route.UserNew)), Button.settings ctx.settings ] (Copy.newUser l) ]
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields ctx), FilterBar.ariaLabel (Copy.usersAria l), FilterBar.settings ctx.settings ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.columns (columns ctx)
                , Table.rowId Ids.int .id
                , Table.rowLabel .name
                , Table.ariaLabel (Copy.usersAria l)
                , Table.searchable
                , Table.searchPlaceholder (Copy.searchPlaceholder l)
                , Table.onRowClick Open
                , Table.settings ctx.settings
                ]
                model.list
            ]
    , overlays =
        [ ConfirmDialog.view ConfirmMsg
            [ ConfirmDialog.message (Copy.deactivateBody l)
            , ConfirmDialog.consequences
                (List.map
                    (\d ->
                        if d.kind == "policy" then
                            Copy.dutyPolicy l d.name

                        else
                            Copy.duty l d.now d.name
                    )
                    (Remote.withDefault [] model.duties)
                )
            , ConfirmDialog.confirmDisabled (model.duties == Remote.Loading)
            , ConfirmDialog.typeToConfirm name
            , ConfirmDialog.confirmLabel (Copy.deactivate l)
            , ConfirmDialog.cancelLabel (Copy.cancel l)
            , ConfirmDialog.tone Theme.Danger
            , ConfirmDialog.onConfirm Confirmed
            , ConfirmDialog.settings ctx.settings
            ]
            model.confirm
            (Copy.confirmDeactivate l name)
        ]
    }
