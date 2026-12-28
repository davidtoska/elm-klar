module Page.Invitations exposing (Model, Msg, enter, init, overlays, undoInvitation, update, view)

{-| The invitations of one tenant: a `ServerList` whose query lives in the address, with status
pills in a filter bar. A row's menu has Copy link (only while this page knows the link: right
after a Resend; the server keeps a hash), Resend (disabled with the reason after five sends)
and Revoke (sent at once, the toast's Undo calls restore).
-}

import Api
import Api.Invitations as Invitations exposing (Invitation)
import Context exposing (Context, InvitationUndo, Out(..))
import Copy
import Copy.Invitations as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.CopyField as CopyField
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Ports
import Route
import Transport
import Ui


type alias Model =
    { tenantId : Int
    , list : ServerList.State Int Invitation
    , shown : Maybe String
    , links : Dict Int String
    , dialog : Modal.State
    , linkFor : Maybe Invitation
    , linkField : CopyField.State
    , keys : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Invitation)
    | Answered Int ServerList.Request (Result Remote.Problem (ServerList.Answer Invitation))
    | ShowLink Invitation
    | LinkMsg CopyField.Msg
    | DialogMsg Modal.Msg
    | CloseDialog
    | Resend Invitation
    | Resent (KlarApi.Reply Invitation)
    | Revoke Invitation
    | Revoked (KlarApi.Reply Invitation)
    | Undo InvitationUndo
    | Restored (KlarApi.Reply Invitation)
    | Ignored


fresh : ServerList.State Int Invitation
fresh =
    (ServerList.init "invitations" []).state


init : Model
init =
    { tenantId = 0
    , list = fresh
    , shown = Nothing
    , links = Dict.empty
    , dialog = Modal.init "invitation-link-dialog"
    , linkFor = Nothing
    , linkField = CopyField.init "invitation-link"
    , keys = KlarApi.keys ""
    }


{-| The message of an Undo toast: Main hands it back to this page.
-}
undoInvitation : InvitationUndo -> Msg
undoInvitation =
    Undo


enter : Context -> Int -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId query model =
    let
        base =
            if model.tenantId == tenantId then
                model

            else
                { init | tenantId = tenantId, keys = KlarApi.keys "" }

        step =
            Context.openList context query base.list
    in
    if not context.opened && base.shown == Just (ServerList.toQueryString step.state) then
        ( base, Cmd.none, [] )

    else
        follow context base step


path : Int -> String
path tenantId =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/invitations"


failed : Locale -> Remote.Problem -> List Out
failed locale failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger (Api.message locale failure) ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered tenantId request result ->
            if tenantId /= model.tenantId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            follow context model (ServerList.update (ServerList.got request (Err failure)) model.list)

                    Ok answer ->
                        follow context model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        ShowLink invitation ->
            let
                ( dialog, cmd ) =
                    Modal.open (rowOpener invitation model) model.dialog
            in
            ( { model | dialog = dialog, linkFor = Just invitation }, Cmd.map DialogMsg cmd, [] )

        LinkMsg inner ->
            let
                ( linkField, cmd ) =
                    CopyField.update Ports.copyToClipboard inner model.linkField
            in
            ( { model | linkField = linkField }, Cmd.map LinkMsg cmd, [] )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        CloseDialog ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model | dialog = dialog, linkFor = Nothing }, Cmd.map DialogMsg cmd, [] )

        Resend invitation ->
            let
                ( keys, request ) =
                    -- a mail goes out each time: the number of them tells one press from the one before
                    Context.write context
                        { method = "POST"
                        , url = path model.tenantId ++ "/" ++ String.fromInt invitation.id ++ "/resend"
                        , body = Just (Encode.object [ ( "sentCount", Encode.int invitation.sentCount ) ])
                        }
                        Invitations.decoder
                        model.keys
            in
            ( { model | keys = keys }
            , Transport.send locale request Resent
            , []
            )

        Resent reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case Api.secretLost (Texts.linkLost locale) result of
                Ok invitation ->
                    let
                        withLink =
                            { settled | links = Maybe.map (\link -> Dict.insert invitation.id link settled.links) invitation.acceptLink |> Maybe.withDefault settled.links }

                        ( opened, cmd ) =
                            Modal.open (rowOpener invitation withLink) withLink.dialog

                        ( refreshed, listCmd, out ) =
                            follow context { withLink | dialog = opened, linkFor = Just invitation } (ServerList.refresh withLink.list)
                    in
                    ( refreshed, Cmd.batch [ Cmd.map DialogMsg cmd, listCmd ], Notify Theme.Success (Texts.resendDone locale invitation.email) :: out )

                Err failure ->
                    if KlarApi.code failure == "alreadyDone" then
                        -- the row says how many mails have gone out, so that the next press is another
                        let
                            ( next, cmd, out ) =
                                follow context settled (ServerList.refresh settled.list)
                        in
                        ( next, cmd, failed locale failure ++ out )

                    else
                        ( settled, Cmd.none, failed locale failure )

        Revoke invitation ->
            let
                ( keys, request ) =
                    anew context "DELETE" (path model.tenantId ++ "/" ++ String.fromInt invitation.id) model.keys
            in
            ( { model | keys = keys }
            , Transport.send locale request Revoked
            , []
            )

        Revoked reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok invitation ->
                    let
                        ( next, cmd, out ) =
                            follow context settled (ServerList.refresh settled.list)
                    in
                    ( next
                    , -- a revoked invitation has no menu: its button goes, with the focus
                      Cmd.batch [ cmd, Cmd.map ListMsg (ServerList.focus next.list) ]
                    , NotifyUndoInvitation (Texts.revoked locale invitation.email) { tenantId = model.tenantId, invitationId = invitation.id } :: out
                    )

                Err failure ->
                    ( settled, Cmd.none, failed locale failure )

        Undo undo ->
            let
                ( keys, request ) =
                    anew context "POST" (path undo.tenantId ++ "/" ++ String.fromInt undo.invitationId ++ "/restore") model.keys
            in
            ( { model | keys = keys }
            , Transport.send locale request Restored
            , []
            )

        Restored reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok _ ->
                    let
                        ( next, cmd, out ) =
                            follow context settled (ServerList.refresh settled.list)
                    in
                    ( next, cmd, Notify Theme.Success (Texts.restored locale) :: out )

                Err failure ->
                    ( settled, Cmd.none, failed locale failure )

        Ignored ->
            ( model, Cmd.none, [] )


{-| Revoking and restoring an invitation undo each other, and either may be done twice.
-}
anew : Context -> String -> String -> KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply Invitation) )
anew context method url =
    Context.writeAnew context { method = method, url = url, body = Just (Encode.object []) } Invitations.decoder


follow : Context -> Model -> ServerList.Step Int Invitation -> ( Model, Cmd Msg, List Out )
follow context model step =
    let
        locale =
            Settings.locale context.settings
    in
    ( { model
        | list = step.state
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
                    Transport.send locale
                        (KlarApi.get (Api.listUrl ("tenants/" ++ String.fromInt model.tenantId ++ "/invitations") (Invitations.listParams (fields locale) request) request) (KlarApi.pageDecoder Invitations.decoder))
                        (Answered model.tenantId request)
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (withQuery model.tenantId (ServerList.toQueryString step.state)) ]
    )


withQuery : Int -> String -> String
withQuery tenantId query =
    if String.isEmpty query then
        Route.href (Route.TenantInvitations tenantId)

    else
        Route.href (Route.TenantInvitations tenantId) ++ "?" ++ query


fields : Locale -> List (Rule.Field Invitation)
fields locale =
    [ Rule.choiceField "status"
        (Texts.filterStatus locale)
        (List.map (\value -> { value = value, label = Texts.statusName locale value }) Invitations.statuses)
        .status
        |> Rule.withOperators [ Rule.Is ]
    ]


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "pending" ->
            Theme.Info

        "accepted" ->
            Theme.Success

        "expired" ->
            Theme.Warning

        _ ->
            Theme.Neutral


expiresText : Settings -> Invitation -> String
expiresText settings invitation =
    if invitation.status /= "pending" then
        "-"

    else
        case Settings.now settings of
            Just now ->
                Format.relative (Settings.locale settings) now invitation.expiresAt

            Nothing ->
                Settings.dateTime settings invitation.expiresAt


columns : Settings -> List (Table.Column Invitation Msg)
columns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "email") (Texts.colEmail locale) .email [ Table.minWidth 240 ]
    , Table.text (Table.columnId "role") (Texts.colRole locale) (.roleName >> Copy.tenantRoleName locale) [ Table.width 160 ]
    , Table.text (Table.columnId "invitedBy") (Texts.colInvitedBy locale) .invitedByName [ Table.width 170 ]
    , Table.dateTime (Table.columnId "sent") (Texts.colSent locale) .createdAt [ Table.width 170 ]
    , Table.text (Table.columnId "expires") (Texts.colExpires locale) (expiresText settings) [ Table.width 150 ]
    , Table.badge (Table.columnId "status") (Texts.colStatus locale) (\i -> ( statusTone i.status, Texts.statusName locale i.status )) [ Table.width 150 ]
    ]


{-| The actions button of the invitation's row: focus goes back to it when the link dialog closes.
-}
rowOpener : Invitation -> Model -> String
rowOpener invitation model =
    Table.rowActionsId Ids.int invitation.id (ServerList.table model.list)


rowMenu : Context -> Model -> Invitation -> List (Menu.Item Msg)
rowMenu context model invitation =
    let
        locale =
            Settings.locale context.settings

        live =
            invitation.status == "pending"

        canResend =
            Context.canInTenant context "invitation.resend" && (live || invitation.status == "expired")

        resendItem =
            if invitation.sentCount >= 5 then
                Menu.item (Texts.resend locale ++ " (" ++ Texts.resendLimit locale ++ ")") Ignored |> Menu.disabledItem

            else
                Menu.item (Texts.resend locale) (Resend invitation) |> Menu.withIcon Icon.refresh
    in
    (if live && Dict.member invitation.id model.links then
        [ Menu.item (Texts.copyLink locale) (ShowLink invitation) |> Menu.withIcon Icon.link ]

     else
        []
    )
        ++ (if canResend then
                [ resendItem ]

            else
                []
           )
        ++ (if live && Context.canInTenant context "invitation.revoke" then
                [ Menu.item (Texts.revoke locale) (Revoke invitation) |> Menu.danger |> Menu.withIcon Icon.trash ]

            else
                []
           )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    case model.linkFor of
        Just invitation ->
            [ Modal.view DialogMsg
                [ Modal.small
                , Modal.onRequestClose CloseDialog
                , Modal.footer [ Button.view [ Button.primary, Button.id "invitation-link-close", Button.onClick CloseDialog, Button.settings context.settings ] (Texts.back locale) ]
                , Modal.settings context.settings
                ]
                model.dialog
                (Texts.copyLinkTitle locale invitation.email)
                [ Layout.stack [ Layout.gap 3 ]
                    [ CopyField.view LinkMsg
                        [ CopyField.label (Texts.linkLabel locale), CopyField.settings context.settings ]
                        (context.origin ++ Maybe.withDefault "" (Dict.get invitation.id model.links))
                        model.linkField
                    , Text.caption (Texts.copyLinkHint locale)
                    ]
                ]
            ]

        Nothing ->
            []


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        invite =
            if Context.canInTenant context "member.invite" then
                [ Button.view
                    [ Button.primary
                    , Button.id "invitations-new"
                    , Button.icon Icon.plus
                    , Button.href (Link.internal (Route.href (Route.TenantInviteNew model.tenantId)))
                    , Button.settings context.settings
                    ]
                    (Texts.emptyAction locale)
                ]

            else
                []
    in
    { header = Ui.pageHeader { title = Texts.tableLabel locale, subtitle = Texts.listIntro locale, actions = invite }
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.ariaLabel (Texts.filterLabel locale)
                , FilterBar.settings context.settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (Texts.tableLabel locale)
                , Table.settings context.settings
                , Table.columns (columns context.settings)
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (Texts.searchPlaceholder locale)
                , Table.rowActions (rowMenu context model)
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.emptyState
                    ([ EmptyState.title (Texts.emptyTitle locale), EmptyState.description (Texts.emptyText locale) ]
                        ++ (if List.isEmpty invite then
                                []

                            else
                                [ EmptyState.actions invite ]
                           )
                    )
                ]
                model.list
            ]
    }
