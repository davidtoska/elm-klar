module Page.Members exposing (Model, Msg, enter, init, overlays, update, view)

{-| The members of one tenant: a `ServerList` whose query lives in the address, with a filter bar
on status and second factor. A row opens the member page; the bulk bar sets a role or deactivates
the ticked members (across pages, with the unticked rows excepted) and the CSV export carries the
list's own query.
-}

import Api
import Api.Json as Json
import Api.Member as MemberApi
import Api.Members as Members exposing (Member)
import Ask
import Context exposing (Context, Out(..))
import Copy
import Copy.Members as MemberTexts
import Copy.Overview as Texts
import Html exposing (Html)
import Klar.Avatar as Avatar
import Klar.Button as Button
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Rule as Rule
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui


type alias Model =
    { tenantId : Int
    , list : ServerList.State Int Member
    , shown : Maybe String
    , asked : Maybe ServerList.Request
    , roles : List MemberApi.Role
    , role : Select.State Int
    , ending : Ask.State Int
    , busy : Bool
    , bulks : Int
    }


type Msg
    = ListMsg (ServerList.Msg Member)
    | Answered Int ServerList.Request (Result Api.Failure (ServerList.Answer Member))
    | Open Member
    | GotRoles Int (Result Api.Failure (List MemberApi.Role))
    | RoleMsg (Select.Msg Int)
    | Bulk String
    | AskDeactivate Int
    | EndMsg Ask.Msg
    | BulkDone (Result Api.Failure { changed : Int, total : Int, skipped : Int })


fresh : ServerList.State Int Member
fresh =
    (ServerList.init "members" []).state


init : Model
init =
    { tenantId = 0, list = fresh, shown = Nothing, asked = Nothing, roles = [], role = Select.init "members-bulk-role", ending = Ask.init "members-deactivate-dialog", busy = False, bulks = 0 }


{-| The route was entered, or its address changed. A list of another tenant starts again; the
address that says what the list already shows is left alone (see `Page.Tenants.enter`).
-}
enter : Context -> Int -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId query model =
    let
        base =
            if model.tenantId == tenantId then
                model

            else
                { init | tenantId = tenantId }

        step =
            Context.openList context query base.list

        locale =
            Settings.locale context.settings

        loadRoles =
            if Context.canInTenant context "member.update" then
                Api.request
                    { locale = locale
                    , method = "GET"
                    , path = "/api/tenants/" ++ String.fromInt tenantId ++ "/members/roles"
                    , key = ""
                    , body = Nothing
                    , decoder = MemberApi.rolesDecoder
                    , toMsg = GotRoles tenantId
                    }

            else
                Cmd.none
    in
    if not context.opened && base.shown == Just (ServerList.toQueryString step.state) then
        ( base, loadRoles, [] )

    else
        let
            ( next, cmd, out ) =
                follow context base step
        in
        ( next, Cmd.batch [ cmd, loadRoles ], out )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Open member ->
            ( model, Cmd.none, [ Go (Route.href (Route.TenantMember model.tenantId member.id)) ] )

        GotRoles tenantId result ->
            case result of
                Ok roles ->
                    if tenantId == model.tenantId then
                        ( { model | roles = roles }, Cmd.none, [] )

                    else
                        ( model, Cmd.none, [] )

                Err _ ->
                    ( model, Cmd.none, [] )

        RoleMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.role
            in
            ( { model | role = select }, Cmd.map RoleMsg cmd, [] )

        Bulk action ->
            bulk context action model

        AskDeactivate count ->
            Ask.open "members-bulk-deactivate" count model.ending
                |> (\( ending, cmd ) -> ( { model | ending = ending }, Cmd.map EndMsg cmd, [] ))

        EndMsg inner ->
            case Ask.update inner model.ending of
                ( ending, cmd, Just _ ) ->
                    let
                        ( next, sent, out ) =
                            bulk context "deactivate" { model | ending = ending }
                    in
                    ( next, Cmd.batch [ Cmd.map EndMsg cmd, sent ], out )

                ( ending, cmd, Nothing ) ->
                    ( { model | ending = ending }, Cmd.map EndMsg cmd, [] )

        BulkDone (Ok result) ->
            let
                cleared =
                    (ServerList.mapTable Table.clearSelection model.list).state

                ( next, cmd, out ) =
                    follow context { model | busy = False } (ServerList.refresh cleared)
            in
            -- the bulk bar goes, and its button with the focus
            ( next, Cmd.batch [ cmd, Cmd.map ListMsg (ServerList.focus next.list) ], Notify Theme.Success (MemberTexts.bulkDone (Settings.locale context.settings) result) :: out )

        BulkDone (Err failure) ->
            if failure.status == 401 then
                ( { model | busy = False }, Cmd.none, [ SessionEnded ] )

            else
                ( { model | busy = False }, Cmd.none, [ Notify Theme.Danger failure.message ] )

        Answered tenantId request result ->
            if tenantId /= model.tenantId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            follow context model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

                    Ok answer ->
                        follow context model (ServerList.update (ServerList.got request (Ok answer)) model.list)


follow : Context -> Model -> ServerList.Step Int Member -> ( Model, Cmd Msg, List Out )
follow context model step =
    let
        locale =
            Settings.locale context.settings
    in
    ( { model
        | list = step.state
        , asked = List.head (List.reverse step.requests) |> Maybe.map Just |> Maybe.withDefault model.asked
        , shown =
            if List.isEmpty step.requests then
                model.shown

            else
                Just (ServerList.toQueryString step.state)
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map
                (\request ->
                    Api.request
                        { locale = locale
                        , method = "GET"
                        , path = Api.listUrl ("tenants/" ++ String.fromInt model.tenantId ++ "/members") (Members.listParams (fields locale) request) request
                        , key = ""
                        , body = Nothing
                        , decoder = Json.answer Members.memberDecoder
                        , toMsg = Answered model.tenantId request
                        }
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (withQuery model.tenantId (ServerList.toQueryString step.state)) ]
    )


{-| Sets the chosen role or deactivates: the ids ticked, or every member the list's query matches
but the unticked ones.
-}
bulk : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
bulk context action model =
    let
        locale =
            Settings.locale context.settings

        target =
            case ( ServerList.target Ids.int model.list, model.asked ) of
                ( Just (ServerList.Picked ids), _ ) ->
                    Just (Err ids)

                ( Just (ServerList.Matching m), Just request ) ->
                    Just (Ok { matching = matching locale { request | query = m.query, rule = m.rule }, except = m.except })

                _ ->
                    Nothing

        roleId =
            if action == "setRole" then
                Select.value model.role

            else
                Nothing
    in
    case target of
        Just chosen ->
            if model.busy then
                ( model, Cmd.none, [] )

            else if action == "setRole" && roleId == Nothing then
                ( model, Cmd.none, [ Notify Theme.Warning (MemberTexts.bulkRoleLabel locale) ] )

            else
                ( { model | busy = True, bulks = model.bulks + 1 }
                , Api.request
                    { locale = locale
                    , method = "POST"
                    , path = "/api/tenants/" ++ String.fromInt model.tenantId ++ "/members/bulk"
                    , key = "console-" ++ context.keySeed ++ "-members-bulk-" ++ String.fromInt model.bulks
                    , body = Just (MemberApi.bulkBody { action = action, roleId = roleId } chosen)
                    , decoder = MemberApi.bulkDecoder
                    , toMsg = BulkDone
                    }
                , []
                )

        Nothing ->
            ( model, Cmd.none, [] )


matching : Locale -> ServerList.Request -> List ( String, String )
matching locale request =
    Members.listParams (fields locale) request
        ++ (if String.isEmpty (String.trim request.query.search) then
                []

            else
                [ ( "q", String.trim request.query.search ) ]
           )
        |> List.filter (\( _, value ) -> value /= "")


{-| How many members the bulk bar is about.
-}
chosenCount : Model -> Int
chosenCount model =
    case ServerList.target Ids.int model.list of
        Just (ServerList.Picked ids) ->
            List.length ids

        Just (ServerList.Matching { except }) ->
            Maybe.withDefault 0 (ServerList.total model.list) - List.length except

        Nothing ->
            0


{-| The question before the chosen members are deactivated, for `AppShell.overlays`.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    Ask.overlay context.settings EndMsg (MemberTexts.bulkDeactivateQuestion (Settings.locale context.settings)) model.ending


bulkActions : Context -> Model -> List (Html Msg)
bulkActions context model =
    let
        locale =
            Settings.locale context.settings
    in
    (if Context.canInTenant context "member.update" then
        [ Select.view RoleMsg
            [ Select.options (List.map (\r -> Select.option r.id (Copy.tenantRoleName locale r.name)) model.roles)
            , Select.label (MemberTexts.bulkRoleLabel locale)
            , Select.labelHidden
            , Select.placeholder (MemberTexts.bulkRoleLabel locale)
            , Select.size Theme.Small
            , Select.settings context.settings
            ]
            model.role
        , Button.view
            [ Button.small
            , Button.id "members-bulk-role"
            , Button.loading model.busy
            , Button.onClick (Bulk "setRole")
            , Button.settings context.settings
            ]
            (MemberTexts.bulkAction locale "setRole")
        ]

     else
        []
    )
        ++ (if Context.canInTenant context "member.deactivate" then
                [ Button.view
                    [ Button.small
                    , Button.secondary
                    , Button.id "members-bulk-deactivate"
                    , Button.ariaDisabled model.busy
                    , Button.onClick (AskDeactivate (chosenCount model))
                    , Button.settings context.settings
                    ]
                    (MemberTexts.bulkAction locale "deactivate")
                ]

            else
                []
           )


exportLink : Context -> Model -> List (Html Msg)
exportLink context model =
    let
        locale =
            Settings.locale context.settings
    in
    case model.asked of
        Just request ->
            [ Button.view
                [ Button.secondary
                , Button.id "members-export"
                , Button.icon Icon.download
                , Button.href (Link.serverFile { url = Api.listUrl ("tenants/" ++ String.fromInt model.tenantId ++ "/members/export.csv") (Members.listParams (fields locale) request) request, fileName = "members.csv" })
                , Button.settings context.settings
                ]
                (MemberTexts.exportCsv locale)
            ]

        Nothing ->
            []


withQuery : Int -> String -> String
withQuery tenantId query =
    if String.isEmpty query then
        Route.href (Route.TenantMembers tenantId)

    else
        Route.href (Route.TenantMembers tenantId) ++ "?" ++ query


fields : Locale -> List (Rule.Field Member)
fields locale =
    let
        pick id label values name read =
            Rule.choiceField id label (List.map (\value -> { value = value, label = name value }) values) read
                |> Rule.withOperators [ Rule.Is ]
    in
    [ pick "status" (Texts.filterStatus locale) Members.statuses (Texts.memberStatus locale) (\m -> statusOf m)
    , pick "mfa" (Texts.filterMfa locale) Members.mfaKinds (Texts.mfaName locale) .mfa
    ]


statusOf : Member -> String
statusOf member =
    if member.active then
        "active"

    else
        "inactive"


columns : Settings.Settings -> List (Table.Column Member Msg)
columns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "name")
        (Texts.colMember locale)
        .name
        [ Table.minWidth 260
        , Table.cell
            (\m ->
                Layout.row [ Layout.gap 2, Layout.alignCenter ]
                    [ Avatar.view [ Avatar.decorative, Avatar.settings settings ] m.name
                    , Layout.stack [ Layout.gap 0 ]
                        [ Text.strong m.name
                        , Text.caption m.email
                        ]
                    ]
            )
        ]
    , Table.text (Table.columnId "role") (Texts.colRole locale) (.roleName >> Copy.tenantRoleName locale) [ Table.width 160 ]
    , Table.badge (Table.columnId "status")
        (Texts.colStatus locale)
        (\m ->
            if m.active then
                ( Theme.Success, Texts.memberStatus locale "active" )

            else
                ( Theme.Neutral, Texts.memberStatus locale "inactive" )
        )
        [ Table.width 140 ]
    , Table.text (Table.columnId "mfa") (Texts.colMfa locale) (\m -> Texts.mfaName locale m.mfa) [ Table.unsortable, Table.width 170 ]
    , Table.text (Table.columnId "lastSeen") (Texts.colLastSeen locale) (\m -> Maybe.map (Settings.dateTime settings) m.lastSeenAt |> Maybe.withDefault (Texts.neverSeen locale)) [ Table.width 170 ]
    , Table.dateTime (Table.columnId "created") (Texts.colJoined locale) .createdAt [ Table.width 170 ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header =
        Ui.pageHeader
            { title = Texts.membersTableLabel locale
            , subtitle = Texts.membersIntro locale
            , actions =
                Button.view
                    [ Button.secondary
                    , Button.id "members-invitations"
                    , Button.icon Icon.mail
                    , Button.href (Link.internal (Route.href (Route.TenantInvitations model.tenantId)))
                    , Button.settings context.settings
                    ]
                    (Copy.invitations locale)
                    :: Button.view
                        [ Button.secondary
                        , Button.id "members-roles"
                        , Button.icon Icon.shield
                        , Button.href (Link.internal (Route.href (Route.TenantRoles model.tenantId)))
                        , Button.settings context.settings
                        ]
                        (Copy.roles locale)
                    :: (if Context.canInTenant context "member.invite" then
                            [ Button.view
                                [ Button.primary
                                , Button.id "members-invite"
                                , Button.icon Icon.userPlus
                                , Button.href (Link.internal (Route.href (Route.TenantInviteNew model.tenantId)))
                                , Button.settings context.settings
                                ]
                                (Copy.inviteMembers locale)
                            ]

                        else
                            []
                       )
                    ++ exportLink context model
            }
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.ariaLabel (Texts.membersFilterLabel locale)
                , FilterBar.settings context.settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                ([ Table.ariaLabel (Texts.membersTableLabel locale)
                 , Table.settings context.settings
                 , Table.columns (columns context.settings)
                 , Table.rowId Ids.int .id
                 , Table.searchable
                 , Table.onRowClick Open
                 , Table.searchPlaceholder (Texts.searchMembers locale)
                 , Table.pageSizes [ 25, 50, 100 ]
                 ]
                    ++ Ui.bulkActions (bulkActions context model)
                )
                model.list
            ]
    }
