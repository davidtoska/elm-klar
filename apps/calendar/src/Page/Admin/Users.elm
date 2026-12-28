module Page.Admin.Users exposing (Model, Msg, addressChanged, enter, init, overlays, update, view)

{-| Users and roles (screen 17, N13b), for an administrator: everybody in the directory with their
role and account, a new person, another role or manager, leaving the company and coming back, and the
server's own table of what each role may do.
-}

import Api
import Api.Admin as Admin exposing (Access)
import Api.EventEdit
import Api.People as People exposing (Person)
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy.Admin as Copy
import Copy.Events
import Copy.People
import Dict
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Menu as Menu
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.PermissionMatrix as PermissionMatrix
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Theme as Theme
import Links
import Page.Admin.UserDialogs as Dialogs
import Route


type alias Model =
    { list : ServerList.State String Person
    , departments : Remote (List String)
    , sites : Remote (List { value : String, label : String })
    , query : String
    , dialogs : Dialogs.Model
    , access : Remote Access
    , matrix : PermissionMatrix.State
    , keys : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Person)
    | GotRows ServerList.Request (Result Problem (ServerList.Answer Person))
    | GotDepartments (Result Problem (List String))
    | GotSites (Result Problem (List { value : String, label : String }))
    | GotAccess (Result Problem Access)
    | MatrixMsg PermissionMatrix.Msg
    | ReadAccess
    | Refresh
    | DialogMsg Dialogs.Msg
    | New
    | Change Person
    | Leave Person
    | Reactivate Person
    | Reactivated (KlarApi.Reply Person)


init : String -> Model
init seed =
    { list = (ServerList.init "users" []).state
    , departments = Remote.NotAsked
    , sites = Remote.NotAsked
    , query = ""
    , dialogs = Dialogs.init seed
    , access = Remote.NotAsked
    , matrix = PermissionMatrix.init "role-access"
    , keys = KlarApi.keys (seed ++ "-users-active")
    }


fieldsOf : Context -> Model -> List (Rule.Field Person)
fieldsOf ctx model =
    let
        l =
            Context.locale ctx

        several name label choices get =
            Rule.choiceField name label choices get |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]

        yesNo name label =
            Rule.choiceField name label (Copy.Events.yesNoChoices l) (always "") |> Rule.withOperators [ Rule.Is ]
    in
    [ several "role" (Copy.People.role l) (Copy.People.roles l) .role
    , several "department" (Copy.People.department l) (Remote.withDefault [] model.departments |> List.map (\d -> { value = d, label = d })) .department
    , yesNo "active" (Copy.People.active l)
    , yesNo "hasAccount" (Copy.People.account l)
    ]


{-| The departments are the choices of a filter the address may name, so they come before the list.
-}
enter : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
enter ctx key query model =
    if Remote.isLoaded model.departments then
        let
            step =
                ServerList.fromQueryString query model.list
        in
        follow ctx
            key
            { model | query = query }
            (if List.isEmpty step.requests then
                ServerList.refresh step.state

             else
                step
            )

    else
        ( { model | query = query, departments = Remote.Loading, sites = Remote.Loading, access = Remote.Loading }
        , Cmd.batch [ People.options GotDepartments, Api.EventEdit.siteChoices GotSites, Admin.access GotAccess ]
        )


addressChanged : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
addressChanged ctx key query model =
    if Remote.isLoaded model.departments then
        follow ctx key model (ServerList.fromQueryString query model.list)

    else
        ( { model | query = query }, Cmd.none )


follow : Context -> Nav.Key -> Model -> ServerList.Step String Person -> ( Model, Cmd Msg )
follow ctx key model step =
    ( { model | list = step.state }
    , Cmd.batch
        [ Cmd.map ListMsg step.cmd
        , Cmd.batch (List.map (\request -> People.fetch (fieldsOf ctx model) request (GotRows request)) step.requests)
        , if List.isEmpty step.requests then
            Cmd.none

          else
            Links.replace key
                { open = ctx.page, own = Route.UsersPage }
                (case ServerList.toQueryString step.state of
                    "" ->
                        "#/admin/users"

                    query ->
                        "#/admin/users?" ++ query
                )
        ]
    )


update : Context -> Nav.Key -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx key msg model =
    let
        l =
            Context.locale ctx

        quiet ( next, cmd ) =
            ( next, cmd, [] )

        dialogs =
            Tuple.mapBoth (\d -> { model | dialogs = d }) (Cmd.map DialogMsg) >> quiet
    in
    case msg of
        ListMsg inner ->
            follow ctx key model (ServerList.update inner model.list) |> quiet

        GotRows request result ->
            follow ctx key model (ServerList.update (ServerList.got request result) model.list) |> quiet

        GotDepartments result ->
            -- Without them the list still opens; the filter is then empty.
            enter ctx key model.query { model | departments = Remote.Loaded (Result.withDefault [] result) } |> quiet

        GotSites result ->
            ( { model | sites = Remote.settle model.sites result }, Cmd.none, [] )

        GotAccess result ->
            ( { model | access = Remote.settle model.access result }, Cmd.none, [] )

        ReadAccess ->
            ( { model | access = Remote.refresh model.access }, Admin.access GotAccess, [] )

        MatrixMsg inner ->
            PermissionMatrix.update inner model.matrix |> Tuple.mapBoth (\s -> { model | matrix = s }) (Cmd.map MatrixMsg) |> quiet

        Refresh ->
            follow ctx key model (ServerList.refresh model.list) |> quiet

        DialogMsg inner ->
            let
                ( next, cmd, result ) =
                    Dialogs.update ctx inner model.dialogs

                after =
                    { model | dialogs = next }
            in
            case result of
                Dialogs.Quiet ->
                    ( after, Cmd.map DialogMsg cmd, [] )

                Dialogs.Lost ->
                    ( after, Cmd.map DialogMsg cmd, [ SessionLost ] )

                Dialogs.Done text ->
                    follow ctx key after (ServerList.refresh model.list)
                        |> (\( m, c ) -> ( m, Cmd.batch [ Cmd.map DialogMsg cmd, c ], [ Notify Theme.Success text ] ))

        New ->
            Dialogs.openNew "users-new" model.dialogs |> dialogs

        Change person ->
            Dialogs.openChange (opener person model) person model.dialogs |> dialogs

        Leave person ->
            Dialogs.openLeave (opener person model) person model.dialogs |> dialogs

        Reactivate person ->
            let
                ( keys, cmd ) =
                    Api.write (Admin.change person [ ( "active", Encode.bool True ) ]) Reactivated model.keys
            in
            ( { model | keys = keys }, cmd, [] )

        Reactivated reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok person ) ->
                    follow ctx key { model | keys = keys } (ServerList.refresh model.list)
                        |> (\( m, c ) -> ( m, c, [ Notify Theme.Success (Copy.reactivated l person.name) ] ))

                ( keys, Err failure ) ->
                    follow ctx key { model | keys = keys } (ServerList.refresh model.list)
                        |> (\( m, c ) ->
                                ( m
                                , c
                                , if KlarApi.sessionEnded failure then
                                    [ SessionLost ]

                                  else
                                    [ Notify Theme.Danger (Api.message l failure) ]
                                )
                           )


opener : Person -> Model -> String
opener person model =
    Table.rowActionsId Ids.string person.email (ServerList.table model.list)



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.usersTitle l)
            , PageHeader.subtitle (Copy.usersSubtitle l)
            , PageHeader.actions [ Button.view [ Button.primary, Button.id "users-new", Button.icon Icon.plus, Button.onClick New, Button.settings ctx.settings ] (Copy.newPerson l) ]
            ]
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fieldsOf ctx model), FilterBar.ariaLabel (Copy.People.filters l), FilterBar.settings ctx.settings, FilterBar.onRetry Refresh ]
            model.list
        , ServerList.viewTable ListMsg (tableAttributes ctx) model.list
        , Card.view [ Card.title (Copy.access l), Card.subtitle (Copy.accessHelp l), Card.headingLevel 2 ]
            [ PermissionMatrix.viewRemote MatrixMsg
                [ PermissionMatrix.ariaLabel (Copy.access l), PermissionMatrix.onRetry ReadAccess, PermissionMatrix.settings ctx.settings ]
                model.matrix
                (Remote.map (matrixOf ctx) model.access)
            ]
        ]


{-| Read-only: the table is the server's code, so there is no `onChange`.
-}
matrixOf : Context -> Access -> PermissionMatrix.Matrix String String
matrixOf ctx access =
    let
        l =
            Context.locale ctx
    in
    PermissionMatrix.matrix
        { roles = List.map (\role -> PermissionMatrix.role role (Copy.People.roleName l role)) access.roles
        , roleKey = identity
        , permissions = List.map (\name -> PermissionMatrix.permission name (Copy.permission l name)) (Dict.keys access.table)
        , permissionKey = identity
        , cell =
            \role name ->
                Dict.get name access.table
                    |> Maybe.withDefault []
                    |> List.member role
                    |> PermissionMatrix.fromBool
                    |> PermissionMatrix.direct
        }


tableAttributes : Context -> List (Table.Attribute String Person Msg)
tableAttributes ctx =
    let
        l =
            Context.locale ctx

        text name label get =
            Table.text (Table.columnId name) label get []
    in
    [ Table.columns
        [ Table.link (Table.columnId "name") (Copy.People.name l) { text = .name, target = .email >> Links.person >> Link.internal } []
        , Table.text (Table.columnId "email") (Copy.People.email l) .email [ Table.minWidth 200 ]
        , text "role" (Copy.People.role l) (.role >> Copy.People.roleName l)
        , text "department" (Copy.People.department l) .department
        , text "manager" (Copy.People.manager l) .manager
        , text "account" (Copy.People.account l) (.hasAccount >> Copy.People.yesNo l)
        , text "active" (Copy.People.active l) (.active >> Copy.People.yesNo l)
        ]
    , Table.rowId Ids.string .email
    , Table.rowLabel .name
    , Table.rowActions (actions ctx)
    , Table.ariaLabel (Copy.listLabel l)
    , Table.searchable
    , Table.searchPlaceholder (Copy.People.search l)
    , Table.sortableColumns (List.map Table.columnId [ "name", "department", "manager" ])
    , Table.onRetry Refresh
    , Table.emptyState [ EmptyState.icon Icon.users, EmptyState.title (Copy.People.noPeople l) ]
    , Table.noMatchState
        [ EmptyState.icon Icon.users
        , EmptyState.title (Copy.People.noMatch l)
        , EmptyState.description (Copy.People.noMatchHelp l)
        ]
    , Table.settings ctx.settings
    ]


{-| Nobody changes their own role or account, so the own row has no menu.
-}
actions : Context -> Person -> List (Menu.Item Msg)
actions ctx person =
    let
        l =
            Context.locale ctx
    in
    if person.email == ctx.user.email then
        []

    else if person.active then
        [ Menu.item (Copy.change l) (Change person) |> Menu.withIcon Icon.edit
        , Menu.item (Copy.deactivate l) (Leave person) |> Menu.withIcon Icon.ban |> Menu.danger
        ]

    else
        [ Menu.item (Copy.change l) (Change person) |> Menu.withIcon Icon.edit
        , Menu.item (Copy.reactivate l) (Reactivate person) |> Menu.withIcon Icon.refresh
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    Dialogs.overlays ctx { departments = model.departments, sites = model.sites } model.dialogs
        |> List.map (Overlay.map DialogMsg)
