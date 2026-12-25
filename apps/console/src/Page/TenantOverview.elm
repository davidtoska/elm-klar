module Page.TenantOverview exposing (Model, Msg, enter, init, overlays, update, view)

{-| One tenant at a glance: the facts, the stats for members and MRR, "Recent activity" from
the audit trail, and for staff the lifecycle with its actions. The actions are the model of a
dialog action (PATTERNS.md): a `SplitButton` with the next step and the others behind the
arrow; each opens a `ConfirmDialog` (a reason for suspend and cancel, the slug typed for
cancel), the request runs inside the dialog and a failure is shown there. A member sees the
same page for the own organisation, without the lifecycle.
-}

import Api
import Api.Tenants as Tenants exposing (Overview)
import Billing.TenantScope as TenantScope
import Context exposing (Context, Out(..))
import Copy
import Copy.Admin as AdminTexts
import Copy.Overview as Texts
import Copy.Requests as RequestTexts
import Copy.Support as SupportTexts
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.SplitButton as SplitButton
import Klar.Stat as Stat
import Klar.StateMachine as Machine
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Route
import Ui
import ViewAs


type alias Model =
    { id : Int
    , tenant : Remote Overview
    , split : SplitButton.State
    , dialog : ConfirmDialog.State
    , event : Maybe String
    , reason : String
    , keys : Api.Keys
    , viewAs : ViewAs.Model
    }


type Msg
    = Got Int (Result Api.Failure Overview)
    | Retry
    | SplitMsg SplitButton.Msg
    | Ask String String
    | DialogMsg ConfirmDialog.Msg
    | ReasonChanged String
    | Confirm
    | CancelDialog
    | Transitioned String (Result Api.Failure ())
    | OpenViewAs
    | ViewAsMsg ViewAs.Msg


init : Model
init =
    { id = 0
    , tenant = Remote.NotAsked
    , split = SplitButton.init "tenant-lifecycle-action"
    , dialog = ConfirmDialog.init "tenant-transition-dialog"
    , event = Nothing
    , reason = ""
    , keys = Api.initKeys
    , viewAs = ViewAs.init "tenant-view-as-dialog"
    }


fetch : Context -> Int -> Cmd Msg
fetch context id =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/tenants/" ++ String.fromInt id
        , key = ""
        , body = Nothing
        , decoder = Tenants.overviewDecoder
        , toMsg = Got id
        }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context id model =
    let
        base =
            if model.id == id then
                model.tenant

            else
                Remote.NotAsked
    in
    ( { model | id = id, tenant = Remote.refresh base, keys = Api.initKeys }
    , fetch context id
    , []
    )


{-| The steps the server allows from a status (section 3 of the plan), the next one first.
-}
eventsFrom : String -> List String
eventsFrom status =
    case status of
        "trial" ->
            [ "activate", "suspend" ]

        "active" ->
            [ "suspend", "cancel" ]

        "suspended" ->
            [ "reactivate" ]

        "cancelled" ->
            [ "restore" ]

        "pendingDeletion" ->
            [ "restore" ]

        _ ->
            []


needsReason : String -> Bool
needsReason event =
    event == "suspend" || event == "cancel"


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        Got id result ->
            if id /= model.id then
                ( model, Cmd.none, [] )

            else
                case result of
                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | tenant = Remote.settle model.tenant (Err (Api.toProblem failure)) }, Cmd.none, [] )

                    Ok overview ->
                        ( { model | tenant = Remote.settle model.tenant (Ok overview) }, Cmd.none, [] )

        Retry ->
            ( { model | tenant = Remote.refresh model.tenant }, fetch context model.id, [] )

        OpenViewAs ->
            case Maybe.andThen .owner (Remote.toMaybe model.tenant) of
                Just owner ->
                    let
                        ( viewAs, cmd ) =
                            ViewAs.open context "tenant-view-as" { tenantId = model.id, memberId = owner.id, memberName = owner.name } model.viewAs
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

        SplitMsg inner ->
            let
                ( split, cmd ) =
                    SplitButton.update inner model.split
            in
            ( { model | split = split }, Cmd.map SplitMsg cmd, [] )

        Ask opener event ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open opener model.dialog
            in
            ( { model | dialog = dialog, event = Just event, reason = "" }, Cmd.map DialogMsg cmd, [] )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        ReasonChanged text ->
            ( { model | reason = text, dialog = ConfirmDialog.clearFailure model.dialog }, Cmd.none, [] )

        Confirm ->
            case ( model.event, Remote.toMaybe model.tenant ) of
                ( Just event, Just tenant ) ->
                    let
                        ( key, keys ) =
                            Api.takeKey context.keySeed model.keys
                    in
                    ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }
                    , Api.request
                        { locale = locale
                        , method = "POST"
                        , path = "/api/tenants/" ++ String.fromInt model.id ++ "/transition"
                        , key = key
                        , body =
                            Just
                                (Encode.object
                                    [ ( "event", Encode.string event )
                                    , ( "reason", Encode.string model.reason )
                                    , ( "confirm", Encode.string tenant.slug )
                                    ]
                                )
                        , decoder = Decode.field "status" Decode.string |> Decode.map (\_ -> ())
                        , toMsg = Transitioned event
                        }
                    , []
                    )

                _ ->
                    ( model, Cmd.none, [] )

        CancelDialog ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, [] )

            else
                closeDialog model

        Transitioned _ result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) model.dialog }, Cmd.none, [ SessionEnded ] )

                    else
                        ( { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) model.dialog }, Cmd.none, [] )

                Ok () ->
                    let
                        ( closed, cmd, _ ) =
                            closeDialog settled
                    in
                    ( { closed | tenant = Remote.refresh closed.tenant }
                    , Cmd.batch [ cmd, fetch context model.id ]
                    , [ Notify Theme.Success (Texts.transitionDone locale (Copy.statusName locale (statusAfter model.event))) ]
                    )


statusAfter : Maybe String -> String
statusAfter event =
    case event of
        Just "suspend" ->
            "suspended"

        Just "cancel" ->
            "cancelled"

        _ ->
            "active"


closeDialog : Model -> ( Model, Cmd Msg, List Out )
closeDialog model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, event = Nothing, reason = "" }, Cmd.map DialogMsg cmd, [] )


lifecycleOf : Locale -> String -> Machine.Machine String String
lifecycleOf locale current =
    let
        name =
            Copy.statusName locale

        move from to event =
            { from = from, to = to, event = event, label = Texts.actionName locale event }
    in
    { states =
        [ { id = "trial", label = name "trial", terminal = False }
        , { id = "active", label = name "active", terminal = False }
        , { id = "suspended", label = name "suspended", terminal = False }
        , { id = "cancelled", label = name "cancelled", terminal = False }
        , { id = "pendingDeletion", label = name "pendingDeletion", terminal = False }
        ]
    , transitions =
        [ move "trial" "active" "activate"
        , move "trial" "suspended" "suspend"
        , move "active" "suspended" "suspend"
        , move "suspended" "active" "reactivate"
        , move "active" "cancelled" "cancel"
        , move "cancelled" "active" "restore"
        , move "cancelled" "pendingDeletion" "delete"
        , move "pendingDeletion" "active" "restore"
        ]
    , current = current
    }


canTransition : Context -> Bool
canTransition context =
    context.user.kind == "staff" && Context.can context "tenant.transition"


{-| The next step as the main button, the others behind the arrow; one step is a plain button.
-}
actionsView : Context -> Model -> Overview -> List (Html Msg)
actionsView context model tenant =
    let
        locale =
            Settings.locale context.settings
    in
    case ( canTransition context, eventsFrom tenant.status ) of
        ( True, [ only ] ) ->
            [ Button.view [ Button.secondary, Button.id "tenant-transition", Button.onClick (Ask "tenant-transition" only), Button.settings context.settings ] (Texts.actionName locale only) ]

        ( True, first :: others ) ->
            [ SplitButton.view SplitMsg
                [ SplitButton.secondary, SplitButton.menuLabel (Texts.moreActions locale), SplitButton.settings context.settings ]
                { label = Texts.actionName locale first
                , onClick = Ask (SplitButton.mainId model.split) first
                , items =
                    List.map
                        (\event ->
                            Menu.item (Texts.actionName locale event) (Ask (SplitButton.triggerId model.split) event)
                                |> (if event == "cancel" then
                                        Menu.danger

                                    else
                                        identity
                                   )
                        )
                        others
                }
                model.split
            ]

        _ ->
            []


activityView : Context -> Overview -> Html Msg
activityView context tenant =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.stack [ Layout.gap 2 ]
        (Ui.trail context.settings { id = "tenant-activity", title = Texts.recentActivity locale, empty = Texts.noActivity locale, rows = tenant.trail }
            :: (if Context.canInTenant context "org.audit" then
                    [ Link.view [ Link.id "tenant-audit-link", Link.settings context.settings ] (Link.internal (Route.href (Route.TenantAudit tenant.id))) (Copy.auditLog locale)
                    , Link.view [ Link.id "tenant-outbox-link", Link.settings context.settings ] (Link.internal (Route.href (Route.TenantOutbox tenant.id))) (AdminTexts.outboxTitle locale)
                    ]

                else
                    []
               )
            ++ (if context.user.kind == "staff" && Context.can context "tenant.read" then
                    [ Link.view [ Link.id "tenant-notes-link", Link.settings context.settings ] (Link.internal (Route.href (Route.TenantNotes tenant.id))) (AdminTexts.notesTitle locale) ]

                else
                    []
               )
        )


body : Context -> Model -> Overview -> List (Html Msg)
body context model tenant =
    let
        locale =
            Settings.locale context.settings

        statuses =
            if context.user.kind == "staff" then
                [ Card.view [ Card.title (Texts.lifecycle locale) ]
                    [ Layout.stack [ Layout.gap 3 ]
                        (Machine.view [ Machine.settings context.settings, Machine.id "tenant-lifecycle" ] (lifecycleOf locale tenant.status)
                            :: [ Layout.row [ Layout.gap 2 ] (actionsView context model tenant) ]
                        )
                    ]
                ]

            else
                []

        suspended =
            if tenant.status == "suspended" then
                [ Alert.view [ Alert.tone Theme.Warning, Alert.settings context.settings ] (Texts.suspendedBy locale tenant.suspendedReason tenant.suspendedByName) ]

            else
                []
    in
    suspended
        ++ [ Stat.row
                ([ Stat.view [ Stat.label (Texts.statActiveMembers locale), Stat.int tenant.activeMembers, Stat.caption (Format.int locale tenant.members ++ " " ++ String.toLower (Copy.members locale)), Stat.settings context.settings ]
                 , Stat.view [ Stat.label (Texts.statMrr locale), Stat.money tenant.mrr, Stat.settings context.settings ]
                 , Stat.view [ Stat.label (Texts.statPending locale), Stat.int tenant.pendingInvitations, Stat.settings context.settings ]
                 ]
                    ++ openInvoicesStat context tenant
                    ++ (if Context.can context "apikey.read" then
                            [ Stat.view [ Stat.label (RequestTexts.lastSevenDays locale), Stat.int tenant.requests7d, Stat.settings context.settings ] ]

                        else
                            []
                       )
                )
           , Card.view [ Card.title (Texts.facts locale) ]
                [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings context.settings ]
                    [ DescriptionList.text (Texts.factSlug locale) tenant.slug
                    , DescriptionList.html (Texts.colStatus locale) (Badge.status (Ui.statusTone tenant.status) (Copy.statusName locale tenant.status))
                    , DescriptionList.text (Texts.factPlan locale) (Copy.planName locale tenant.planKey)
                    , DescriptionList.text (Texts.factCountry locale) (Copy.country locale tenant.country)
                    , DescriptionList.text (Texts.factSeats locale) (Format.int locale tenant.seats)
                    , DescriptionList.text (Texts.factOrgNumber locale) tenant.orgNumber
                    , DescriptionList.text (Texts.factVatId locale) tenant.vatId
                    , DescriptionList.text (Texts.factBillingEmail locale) tenant.billingEmail
                    , DescriptionList.text (Texts.factCreated locale) (Settings.dateTime context.settings tenant.createdAt)
                    ]
                ]
           ]
        ++ statuses
        ++ [ activityView context tenant ]


{-| The confirmation of a lifecycle step, for Main's overlays.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    transitionOverlays context model ++ List.map (Overlay.map ViewAsMsg) (ViewAs.overlays context model.viewAs)


transitionOverlays : Context -> Model -> List (Overlay Msg)
transitionOverlays context model =
    case ( model.event, Remote.toMaybe model.tenant ) of
        ( Just event, Just tenant ) ->
            let
                locale =
                    Settings.locale context.settings

                reasonField =
                    if needsReason event then
                        [ ConfirmDialog.body
                            [ TextArea.view
                                [ TextArea.label (Texts.reasonLabel locale)
                                , TextArea.hint (Texts.reasonHint locale)
                                , TextArea.required
                                , TextArea.id "transition-reason"
                                , TextArea.rows 3
                                , TextArea.value model.reason
                                , TextArea.onInput ReasonChanged
                                , TextArea.settings context.settings
                                ]
                            ]
                        , ConfirmDialog.confirmDisabled (String.length (String.trim model.reason) < 10)
                        ]

                    else
                        []

                typed =
                    if event == "cancel" then
                        [ ConfirmDialog.typeToConfirm tenant.slug, ConfirmDialog.tone Theme.Danger ]

                    else if event == "suspend" then
                        [ ConfirmDialog.tone Theme.Warning ]

                    else
                        []
            in
            [ ConfirmDialog.view DialogMsg
                ([ ConfirmDialog.message (Texts.transitionMessage locale event)
                 , ConfirmDialog.confirmLabel (Texts.confirmLabel locale event)
                 , ConfirmDialog.onConfirm Confirm
                 , ConfirmDialog.onCancel CancelDialog
                 , ConfirmDialog.settings context.settings
                 ]
                    ++ reasonField
                    ++ typed
                )
                model.dialog
                (Texts.transitionQuestion locale event tenant.name)
            ]

        _ ->
            []


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        ( heading, subtitle ) =
            case Remote.toMaybe model.tenant of
                Just tenant ->
                    ( tenant.name, Texts.overviewIntro locale )

                Nothing ->
                    ( Copy.overview locale, Texts.overviewIntro locale )

        owner =
            Maybe.andThen .owner (Remote.toMaybe model.tenant)

        actions =
            (if isFound model.tenant && Context.canInTenant context "org.update" then
                [ Button.view [ Button.secondary, Button.id "tenant-edit-link", Button.href (Link.internal (Route.href (Route.TenantEdit model.id))), Button.settings context.settings ] (Copy.editTenant locale) ]

             else
                []
            )
                ++ (if isFound model.tenant && Context.canInTenant context "security.read" then
                        [ Button.view [ Button.secondary, Button.id "tenant-support-link", Button.href (Link.internal (Route.href (Route.TenantSupport model.id))), Button.settings context.settings ] (Copy.supportAccess locale) ]

                    else
                        []
                   )
                ++ (case owner of
                        Just _ ->
                            if context.user.kind == "staff" && Context.can context "impersonate.start" then
                                [ Button.view [ Button.secondary, Button.id "tenant-view-as", Button.icon Icon.eye, Button.onClick OpenViewAs, Button.disabled (Maybe.map .supportOpen (Remote.toMaybe model.tenant) /= Just True), Button.settings context.settings ] (SupportTexts.viewAsOwner locale) ]

                            else
                                []

                        Nothing ->
                            []
                   )
    in
    { header = Ui.pageHeader { title = heading, subtitle = subtitle, actions = actions }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ]
                model.tenant
                (\tenant ->
                    (if tenant.owner == Nothing then
                        []

                     else
                        ViewAs.closedNote context tenant.supportOpen
                    )
                        ++ body context model tenant
                )
            )
    }


{-| Not a record that does not exist or could not be read: nothing can be done with that one.
-}
isFound : Remote Overview -> Bool
isFound tenant =
    case tenant of
        Remote.Failed _ ->
            False

        _ ->
            True


{-| "Open invoices" (open or uncollectible): a tile for those who may read invoices, linking to the invoices of this
organisation (the platform list for staff, the billing screen for a member).
-}
openInvoicesStat : Context -> Overview -> List (Html Msg)
openInvoicesStat context tenant =
    let
        locale =
            Settings.locale context.settings

        target =
            if context.user.kind == "staff" && Context.can context "invoice.read" then
                Just (Route.href Route.Invoices ++ "?" ++ TenantScope.address tenant.id [ "open", "uncollectible" ])

            else if context.user.kind /= "staff" && Context.can context "billing.read" then
                Just (Route.href (Route.TenantBilling tenant.id))

            else
                Nothing
    in
    case target of
        Just url ->
            [ Stat.view [ Stat.label (Texts.statOpenInvoices locale), Stat.int tenant.openInvoices, Stat.href (Link.internal url), Stat.settings context.settings ] ]

        Nothing ->
            []
