module Page.Member exposing (Model, Msg, enter, init, overlays, undoRole, update, view)

{-| One member of a tenant: the facts, a role `Select` that saves at once (the toast's Undo
sends the previous role with the version then current), the sessions with "Revoke sessions",
the member's trail, and the Deactivate / Reactivate dialogs. A refusal of the server, such as
`lastOwner`, is shown in the dialog (PATTERNS.md, a dialog action).
-}

import Api
import Api.Member as MemberApi exposing (Detail)
import Context exposing (Context, Out(..), RoleUndo)
import Copy
import Copy.Members as Texts
import Copy.Overview as Overview
import Copy.Roles as RoleTexts
import Copy.Support as SupportTexts
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Accordion as Accordion
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui
import ViewAs


type alias Model =
    { tenantId : Int
    , id : Int
    , detail : Remote Detail
    , role : Select.State Int
    , roleBusy : Bool
    , dialog : ConfirmDialog.State
    , action : Maybe String
    , keys : Api.Keys
    , sections : Accordion.State String
    , viewAs : ViewAs.Model
    }


type Msg
    = Got Int Int (Result Api.Failure Detail)
    | Retry
    | SectionsMsg (Accordion.Msg String)
    | RoleMsg (Select.Msg Int)
    | RoleSaved Int (Result Api.Failure Detail)
    | UndoRole RoleUndo
    | UndoFetched RoleUndo (Result Api.Failure Detail)
    | UndoSaved (Result Api.Failure Detail)
    | Ask String String
    | DialogMsg ConfirmDialog.Msg
    | Confirm
    | CancelDialog
    | Done String (Result Api.Failure ())
    | OpenViewAs
    | ViewAsMsg ViewAs.Msg


init : Model
init =
    { tenantId = 0
    , id = 0
    , detail = Remote.NotAsked
    , role = Select.init "member-role"
    , roleBusy = False
    , dialog = ConfirmDialog.init "member-action-dialog"
    , action = Nothing
    , keys = Api.initKeys
    , sections = Accordion.init "member-sections"
    , viewAs = ViewAs.init "member-view-as-dialog"
    }


{-| The message of an Undo toast: Main hands it back to this page.
-}
undoRole : RoleUndo -> Msg
undoRole =
    UndoRole


path : Int -> Int -> String
path tenantId id =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/members/" ++ String.fromInt id


fetch : Context -> Int -> Int -> (Result Api.Failure Detail -> Msg) -> Cmd Msg
fetch context tenantId id toMsg =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = path tenantId id
        , key = ""
        , body = Nothing
        , decoder = MemberApi.decoder
        , toMsg = toMsg
        }


enter : Context -> Int -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId id model =
    let
        base =
            if model.tenantId == tenantId && model.id == id then
                model

            else
                { init | tenantId = tenantId, id = id, keys = Api.initKeys }
    in
    ( { base | detail = Remote.refresh base.detail }, fetch context tenantId id (Got tenantId id), [] )


{-| The detail is in: the role select shows the member's role.
-}
withDetail : Detail -> Model -> Model
withDetail detail model =
    { model
        | detail = Remote.Loaded detail
        , role =
            model.role
                |> Select.setOption (Select.option detail.roleId detail.member.roleName)
                |> Select.setValue (Just detail.roleId)
        , roleBusy = False
    }


put : Context -> Model -> { version : Int, name : String, roleId : Int } -> (Result Api.Failure Detail -> Msg) -> ( Model, Cmd Msg )
put context model change toMsg =
    let
        ( key, keys ) =
            Api.takeKey context.keySeed model.keys
    in
    ( { model | keys = keys }
    , Api.request
        { locale = Settings.locale context.settings
        , method = "PUT"
        , path = path model.tenantId model.id
        , key = key
        , body = Just (MemberApi.encodeUpdate change)
        , decoder = MemberApi.decoder
        , toMsg = toMsg
        }
    )


failed : Api.Failure -> List Out
failed failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger failure.message ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        Got tenantId id result ->
            if tenantId /= model.tenantId || id /= model.id then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        ( withDetail detail model, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | detail = Remote.settle model.detail (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            ( { model | detail = Remote.refresh model.detail }, fetch context model.tenantId model.id (Got model.tenantId model.id), [] )

        SectionsMsg inner ->
            let
                ( sections, cmd ) =
                    Accordion.update inner model.sections
            in
            ( { model | sections = sections }, Cmd.map SectionsMsg cmd, [] )

        RoleMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.role

                chosen =
                    Select.value select
            in
            case ( Remote.toMaybe model.detail, chosen ) of
                ( Just detail, Just roleId ) ->
                    if roleId /= detail.roleId && not model.roleBusy then
                        let
                            ( next, request ) =
                                put context
                                    { model | role = select, roleBusy = True }
                                    { version = detail.version, name = detail.member.name, roleId = roleId }
                                    (RoleSaved detail.roleId)
                        in
                        ( next, Cmd.batch [ Cmd.map RoleMsg cmd, request ], [] )

                    else
                        ( { model | role = select }, Cmd.map RoleMsg cmd, [] )

                _ ->
                    ( { model | role = select }, Cmd.map RoleMsg cmd, [] )

        RoleSaved previous result ->
            case result of
                Ok detail ->
                    ( withDetail detail { model | keys = Api.settleKey result model.keys }
                    , Cmd.none
                    , [ NotifyUndoRole (Texts.roleChanged locale detail.member.name (Copy.tenantRoleName locale detail.member.roleName))
                            { tenantId = model.tenantId, memberId = model.id, roleId = previous }
                      ]
                    )

                Err failure ->
                    let
                        settled =
                            { model | keys = Api.settleKey result model.keys, roleBusy = False }

                        back =
                            case Remote.toMaybe model.detail of
                                Just detail ->
                                    { settled | role = Select.setValue (Just detail.roleId) settled.role }

                                Nothing ->
                                    settled
                    in
                    ( back
                    , if failure.status == 409 && failure.code == "conflict" then
                        fetch context model.tenantId model.id (Got model.tenantId model.id)

                      else
                        Cmd.none
                    , failed failure
                    )

        UndoRole undo ->
            ( model, fetch context undo.tenantId undo.memberId (UndoFetched undo), [] )

        UndoFetched undo result ->
            case result of
                Ok detail ->
                    let
                        ( key, keys ) =
                            Api.takeKey context.keySeed model.keys
                    in
                    ( { model | keys = keys }
                    , Api.request
                        { locale = locale
                        , method = "PUT"
                        , path = path undo.tenantId undo.memberId
                        , key = key
                        , body = Just (MemberApi.encodeUpdate { version = detail.version, name = detail.member.name, roleId = undo.roleId })
                        , decoder = MemberApi.decoder
                        , toMsg = UndoSaved
                        }
                    , []
                    )

                Err failure ->
                    ( model, Cmd.none, failed failure )

        UndoSaved result ->
            case result of
                Ok detail ->
                    let
                        settled =
                            { model | keys = Api.settleKey result model.keys }
                    in
                    ( if detail.member.id == model.id then
                        withDetail detail settled

                      else
                        settled
                    , Cmd.none
                    , [ Notify Theme.Success (Texts.roleRestored locale) ]
                    )

                Err failure ->
                    ( { model | keys = Api.settleKey result model.keys }, Cmd.none, failed failure )

        Ask opener action ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open opener model.dialog
            in
            ( { model | dialog = dialog, action = Just action }, Cmd.map DialogMsg cmd, [] )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        Confirm ->
            case model.action of
                Just action ->
                    if ConfirmDialog.isBusy model.dialog then
                        ( model, Cmd.none, [] )

                    else
                        let
                            ( key, keys ) =
                                Api.takeKey context.keySeed model.keys

                            ( method, suffix ) =
                                case action of
                                    "revoke" ->
                                        ( "DELETE", "/sessions" )

                                    _ ->
                                        ( "POST", "/" ++ action )
                        in
                        ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }
                        , Api.request
                            { locale = locale
                            , method = method
                            , path = path model.tenantId model.id ++ suffix
                            , key = key
                            , body = Just (Encode.object [])
                            , decoder = Decode.succeed ()
                            , toMsg = Done action
                            }
                        , []
                        )

                Nothing ->
                    ( model, Cmd.none, [] )

        OpenViewAs ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        ( viewAs, cmd ) =
                            ViewAs.open context "member-view-as" { tenantId = model.tenantId, memberId = model.id, memberName = detail.member.name } model.viewAs
                    in
                    ( { model | viewAs = viewAs }, Cmd.map ViewAsMsg cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        ViewAsMsg inner ->
            let
                ( viewAs, cmd, started ) =
                    ViewAs.update context inner model.viewAs
            in
            ( { model | viewAs = viewAs }
            , Cmd.map ViewAsMsg cmd
            , case started of
                Just tenantId ->
                    [ ViewAsStarted tenantId ]

                Nothing ->
                    []
            )

        CancelDialog ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, [] )

            else
                closeDialog model

        Done action result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Err failure ->
                    ( { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) settled.dialog }
                    , Cmd.none
                    , if failure.status == 401 then
                        [ SessionEnded ]

                      else
                        []
                    )

                Ok () ->
                    let
                        ( closed, cmd, _ ) =
                            closeDialog settled
                    in
                    ( { closed | detail = Remote.refresh closed.detail }
                    , Cmd.batch [ cmd, fetch context model.tenantId model.id (Got model.tenantId model.id) ]
                    , [ Notify Theme.Success (Texts.memberDone locale action) ]
                    )


closeDialog : Model -> ( Model, Cmd Msg, List Out )
closeDialog model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, action = Nothing }, Cmd.map DialogMsg cmd, [] )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    actionOverlays context model ++ List.map (Overlay.map ViewAsMsg) (ViewAs.overlays context model.viewAs)


actionOverlays : Context -> Model -> List (Overlay Msg)
actionOverlays context model =
    case ( model.action, Remote.toMaybe model.detail ) of
        ( Just action, Just detail ) ->
            let
                locale =
                    Settings.locale context.settings
            in
            [ ConfirmDialog.view DialogMsg
                [ ConfirmDialog.message (Texts.actionMessage locale action)
                , ConfirmDialog.confirmLabel (Texts.actionLabel locale action)
                , ConfirmDialog.tone
                    (if action == "reactivate" then
                        Theme.Info

                     else
                        Theme.Warning
                    )
                , ConfirmDialog.onConfirm Confirm
                , ConfirmDialog.onCancel CancelDialog
                , ConfirmDialog.settings context.settings
                ]
                model.dialog
                (Texts.actionQuestion locale action detail.member.name)
            ]

        _ ->
            []


actions : Context -> Model -> Detail -> List (Html Msg)
actions context model detail =
    let
        locale =
            Settings.locale context.settings

        isSelf =
            context.user.id == detail.member.id

        button id label action disabled =
            Button.view
                [ Button.secondary
                , Button.id id
                , Button.ariaDisabled disabled
                , Button.onClick (Ask id action)
                , Button.settings context.settings
                ]
                label
    in
    [ Button.view
        [ Button.secondary
        , Button.id "member-back"
        , Button.href (Link.internal (Route.href (Route.TenantMembers model.tenantId)))
        , Button.settings context.settings
        ]
        (Copy.members locale)
    ]
        ++ (if Context.canInTenant context "session.revoke" && not isSelf then
                [ button "member-revoke" (Texts.revokeSessions locale) "revoke" (List.isEmpty detail.sessions) ]

            else
                []
           )
        ++ (if detail.member.active && context.user.kind == "staff" && Context.can context "impersonate.start" then
                [ Button.view
                    [ Button.secondary
                    , Button.id "member-view-as"
                    , Button.icon Icon.eye
                    , Button.onClick OpenViewAs
                    , Button.disabled (not detail.supportOpen)
                    , Button.settings context.settings
                    ]
                    (SupportTexts.viewAs locale)
                ]

            else
                []
           )
        ++ (if detail.member.active && Context.canInTenant context "member.deactivate" then
                [ button "member-deactivate" (Texts.deactivate locale) "deactivate" isSelf ]

            else if not detail.member.active && Context.canInTenant context "member.update" then
                [ button "member-reactivate" (Texts.reactivate locale) "reactivate" False ]

            else
                []
           )


body : Context -> Model -> Detail -> List (Html Msg)
body context model detail =
    let
        locale =
            Settings.locale context.settings

        member =
            detail.member

        isSelf =
            context.user.id == member.id
    in
    [ Card.view [ Card.title (Texts.factRole locale) ]
        [ Select.view RoleMsg
            ([ Select.options (List.map (\r -> Select.option r.id (Copy.tenantRoleName locale r.name)) detail.roles)
             , Select.label (Texts.factRole locale)
             , Select.disabled (isSelf || not (Context.canInTenant context "member.update") || not member.active)

             -- not `disabled` while it saves: that would take the focus from the field
             , Select.readOnly model.roleBusy
             , Select.settings context.settings
             ]
                ++ (if isSelf then
                        [ Select.hint (Texts.ownRole locale) ]

                    else
                        []
                   )
            )
            model.role
        ]
    , Card.view [ Card.title (Copy.member locale) ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings context.settings ]
            [ DescriptionList.text (Texts.factName locale) member.name
            , DescriptionList.text (Texts.factEmail locale) member.email
            , DescriptionList.html (Overview.colStatus locale)
                (Badge.status
                    (if member.active then
                        Theme.Success

                     else
                        Theme.Neutral
                    )
                    (Overview.memberStatus locale
                        (if member.active then
                            "active"

                         else
                            "inactive"
                        )
                    )
                )
            , DescriptionList.text (Overview.colMfa locale) (Overview.mfaName locale member.mfa)
            , DescriptionList.text (Overview.colLastSeen locale) (Maybe.map (Settings.dateTime context.settings) member.lastSeenAt |> Maybe.withDefault (Overview.neverSeen locale))
            , DescriptionList.text (Overview.colJoined locale) (Settings.dateTime context.settings member.createdAt)
            ]
        ]
    , Card.view [ Card.title (RoleTexts.effectiveTitle locale) ]
        [ Accordion.view SectionsMsg
            [ Accordion.settings context.settings ]
            model.sections
            [ Accordion.section sectionIds "effective" (RoleTexts.effectiveTitle locale) (effectiveRows context detail)
                |> Accordion.withCount (List.length detail.effective)
            ]
        ]
    , Card.view [ Card.title (Texts.sessions locale) ]
        [ if List.isEmpty detail.sessions then
            Text.paragraph (Texts.noSessions locale)

          else
            Layout.stack [ Layout.gap 2 ]
                (List.map
                    (\s ->
                        Layout.stack [ Layout.gap 0 ]
                            [ Text.strong s.userAgent
                            , Text.caption (s.ip ++ " - " ++ Settings.dateTime context.settings s.lastSeenAt)
                            ]
                    )
                    detail.sessions
                )
        ]
    , Ui.trail context.settings { id = "member-activity", title = Texts.trail locale, empty = Overview.noActivity locale, rows = detail.trail }
    ]


sectionIds : Ids String
sectionIds =
    Ids.list identity [ "effective" ]


effectiveRows : Context -> Detail -> List (Html Msg)
effectiveRows context detail =
    let
        locale =
            Settings.locale context.settings
    in
    [ Layout.stack [ Layout.gap 1 ]
        (List.map
            (\e ->
                Text.paragraph
                    (RoleTexts.permissionLabel locale e.permission
                        ++ " - "
                        ++ (if e.own then
                                RoleTexts.fromOwn locale

                            else
                                RoleTexts.fromRole locale (Copy.tenantRoleName locale e.from)
                           )
                    )
            )
            detail.effective
        )
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        ( heading, subtitle, buttons ) =
            case Remote.toMaybe model.detail of
                Just detail ->
                    ( detail.member.name, detail.member.email, actions context model detail )

                Nothing ->
                    ( Copy.member locale, "", [] )
    in
    { header = Ui.pageHeader { title = heading, subtitle = subtitle, actions = buttons }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ]
                model.detail
                (\detail ->
                    (if detail.member.active then
                        ViewAs.closedNote context detail.supportOpen

                     else
                        []
                    )
                        ++ body context model detail
                )
            )
    }
