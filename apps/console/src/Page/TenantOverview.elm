module Page.TenantOverview exposing (Model, Msg, enter, init, update, view)

{-| One tenant at a glance: the facts, the stats for members and MRR, and for staff the
lifecycle as a read-only state machine (the events arrive with S4). A member sees the same
page for the own organisation, without the lifecycle.
-}

import Api
import Api.Tenants as Tenants exposing (Overview)
import Context exposing (Context, Out(..))
import Copy
import Copy.Overview as Texts
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.StateMachine as Machine
import Klar.Theme as Theme
import Route
import Ui


type alias Model =
    { id : Int
    , tenant : Remote Overview
    }


type Msg
    = Got Int (Result Api.Failure Overview)
    | Retry


init : Model
init =
    { id = 0, tenant = Remote.NotAsked }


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
    ( { id = id, tenant = Remote.refresh base }, fetch context id, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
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


lifecycleOf : (String -> String) -> String -> Machine.Machine String
lifecycleOf name current =
    { states =
        [ { id = "trial", label = name "trial", terminal = False }
        , { id = "active", label = name "active", terminal = False }
        , { id = "suspended", label = name "suspended", terminal = False }
        , { id = "cancelled", label = name "cancelled", terminal = False }
        , { id = "pendingDeletion", label = name "pendingDeletion", terminal = True }
        ]
    , transitions =
        [ { from = "trial", to = "active", event = "activate" }
        , { from = "trial", to = "suspended", event = "suspend" }
        , { from = "active", to = "suspended", event = "suspend" }
        , { from = "suspended", to = "active", event = "reactivate" }
        , { from = "active", to = "cancelled", event = "cancel" }
        , { from = "cancelled", to = "active", event = "restore" }
        , { from = "cancelled", to = "pendingDeletion", event = "delete" }
        ]
    , current = current
    }


body : Context -> Overview -> List (Html Msg)
body context tenant =
    let
        locale =
            Settings.locale context.settings

        statuses =
            if context.user.kind == "staff" then
                [ Card.view [ Card.title (Texts.lifecycle locale) ]
                    [ Machine.view [ Machine.settings context.settings, Machine.id "tenant-lifecycle" ] (lifecycleOf (Copy.statusName locale) tenant.status) ]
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
                [ Stat.view [ Stat.label (Texts.statActiveMembers locale), Stat.int tenant.activeMembers, Stat.caption (String.fromInt tenant.members ++ " " ++ String.toLower (Copy.members locale)), Stat.settings context.settings ]
                , Stat.view [ Stat.label (Texts.statMrr locale), Stat.money tenant.mrr, Stat.settings context.settings ]
                , Stat.view [ Stat.label (Texts.statPending locale), Stat.int tenant.pendingInvitations, Stat.settings context.settings ]
                ]
           , Card.view [ Card.title (Texts.facts locale) ]
                [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings context.settings ]
                    [ DescriptionList.text (Texts.factSlug locale) tenant.slug
                    , DescriptionList.html (Texts.colStatus locale) (Badge.status (Ui.statusTone tenant.status) (Copy.statusName locale tenant.status))
                    , DescriptionList.text (Texts.factPlan locale) (Copy.planName locale tenant.planKey)
                    , DescriptionList.text (Texts.factCountry locale) (Copy.country locale tenant.country)
                    , DescriptionList.text (Texts.factSeats locale) (String.fromInt tenant.seats)
                    , DescriptionList.text (Texts.factOrgNumber locale) tenant.orgNumber
                    , DescriptionList.text (Texts.factVatId locale) tenant.vatId
                    , DescriptionList.text (Texts.factBillingEmail locale) tenant.billingEmail
                    , DescriptionList.text (Texts.factCreated locale) (Settings.dateTime context.settings tenant.createdAt)
                    ]
                ]
           ]
        ++ statuses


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

        actions =
            if Context.can context "org.update" || Context.can context "tenant.update" then
                [ Button.view [ Button.secondary, Button.id "tenant-edit-link", Button.href (Link.internal (Route.href (Route.TenantEdit model.id))), Button.settings context.settings ] (Copy.editTenant locale) ]

            else
                []
    in
    { header = Ui.pageHeader { title = heading, subtitle = subtitle, actions = actions }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ] model.tenant (body context))
    }
