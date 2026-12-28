module Page.Endpoint exposing (Model, Msg, enter, init, isDirty, overlays, update, view)

{-| One webhook endpoint (screen 29). Tabs: Overview (deliveries by outcome for 14 days as a
stacked bar chart, the facts, the signing secret with Roll, Enable or Disable, and the Send test
event dialog) and Deliveries (the delivery log scoped to this endpoint, with bulk resend). A rolled
secret is shown once, in a dialog, and is kept nowhere.
-}

import Api
import Api.Deliveries as Deliveries exposing (Day)
import Api.Webhooks as Hooks exposing (Endpoint)
import Context exposing (Context, Out(..))
import Copy
import Copy.Dashboard as Dashboard
import Copy.Deliveries as DeliveryTexts
import Copy.Endpoint as Texts
import Copy.Webhooks as HookTexts
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Checkbox as Checkbox
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.JsonViewer as JsonViewer
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Deliveries as Log
import Route
import SecretDialog
import Transport
import Ui


type Tab
    = OverviewTab
    | DeliveriesTab


type alias Model =
    { tenantId : Int
    , endpointId : Int
    , detail : Remote Endpoint
    , health : Remote (List Day)
    , examples : List ( String, Decode.Value )
    , tabs : Tabs.State Tab
    , log : Log.Model
    , testModal : Modal.State
    , typeSelect : Select.State String
    , payload : JsonViewer.State
    , tested : Maybe Deliveries.Tested
    , testBusy : Bool
    , rollDialog : ConfirmDialog.State
    , keepOld : Bool
    , secret : SecretDialog.State
    , keys : KlarApi.Keys
    , busy : Bool
    }


type Msg
    = GotEndpoint Int (Result Remote.Problem Endpoint)
    | GotHealth Int (Result Remote.Problem (List Day))
    | GotExamples (Result Remote.Problem (List ( String, Decode.Value )))
    | Retry
    | TabsMsg (Tabs.Msg Tab)
    | LogMsg Log.Msg
    | OpenTest
    | TestModalMsg Modal.Msg
    | TypeMsg (Select.Msg String)
    | PayloadMsg JsonViewer.Msg
    | SendTest
    | Tested (KlarApi.Reply Deliveries.Tested)
    | CloseTest
    | Toggle
    | Toggled (KlarApi.Reply Endpoint)
    | AskRoll
    | RollDialogMsg ConfirmDialog.Msg
    | KeepOld Bool
    | ConfirmRoll
    | CancelRoll
    | Rolled (KlarApi.Reply Hooks.Made)
    | SecretMsg SecretDialog.Msg


init : Model
init =
    { tenantId = 0
    , endpointId = 0
    , detail = Remote.NotAsked
    , health = Remote.NotAsked
    , examples = []
    , tabs = Tabs.init "endpoint-tabs" OverviewTab
    , log = Log.init
    , testModal = Modal.init "endpoint-test-dialog"
    , typeSelect = Select.init "endpoint-test-type"
    , payload = JsonViewer.expandAll (JsonViewer.init "endpoint-test-payload")
    , tested = Nothing
    , testBusy = False
    , rollDialog = ConfirmDialog.init "endpoint-roll-dialog"
    , keepOld = False
    , secret = SecretDialog.init "endpoint"
    , keys = KlarApi.keys ""
    , busy = False
    }


{-| A secret that is still shown.
-}
isDirty : Model -> Bool
isDirty model =
    SecretDialog.isOpen model.secret


path : Int -> Int -> String
path tenantId endpointId =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/webhooks/" ++ String.fromInt endpointId


get : Context -> String -> Decode.Decoder a -> (Result Remote.Problem a -> Msg) -> Cmd Msg
get context url decoder =
    Transport.send (Settings.locale context.settings) (KlarApi.get url decoder)


fetch : Context -> Int -> Int -> Cmd Msg
fetch context tenantId endpointId =
    Cmd.batch
        [ get context (path tenantId endpointId) (Decode.field "endpoint" Hooks.endpointDecoder) (GotEndpoint endpointId)
        , get context (path tenantId endpointId ++ "/health") Deliveries.dayListDecoder (GotHealth endpointId)
        ]


enter : Context -> Int -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId endpointId model =
    let
        same =
            model.tenantId == tenantId && model.endpointId == endpointId

        base =
            if same then
                model

            else
                { init
                    | tenantId = tenantId
                    , endpointId = endpointId
                    , detail = Remote.Loading
                    , health = Remote.Loading
                    , keys = KlarApi.keys ""
                }

        ( log, logCmd, logOut ) =
            Log.enter context (Log.OfEndpoint tenantId endpointId) "" base.log
    in
    ( { base | log = log }
    , Cmd.batch
        [ if same then
            if context.opened then
                fetch context tenantId endpointId

            else
                Cmd.none

          else
            Cmd.batch [ fetch context tenantId endpointId, get context "/api/event-types" Deliveries.examplesDecoder GotExamples ]
        , Cmd.map LogMsg logCmd
        ]
    , logOut
    )


failed : Locale -> Remote.Problem -> List Out
failed locale failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger (Api.message locale failure) ]


write : Context -> Model -> String -> Maybe Encode.Value -> Decode.Decoder a -> (KlarApi.Reply a -> Msg) -> ( Model, Cmd Msg )
write context model suffix payload decoder toMsg =
    let
        ( keys, request ) =
            Context.write context { method = "POST", url = path model.tenantId model.endpointId ++ suffix, body = payload } decoder model.keys
    in
    ( { model | keys = keys }, Transport.send (Settings.locale context.settings) request toMsg )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        GotEndpoint id result ->
            if id /= model.endpointId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok endpoint ->
                        ( { model | detail = Remote.Loaded endpoint }, Cmd.none, [] )

                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | detail = Remote.settle model.detail (Err failure) }, Cmd.none, [] )

        GotHealth id result ->
            if id /= model.endpointId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok days ->
                        ( { model | health = Remote.Loaded days }, Cmd.none, [] )

                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | health = Remote.settle model.health (Err failure) }, Cmd.none, [] )

        GotExamples (Ok examples) ->
            ( { model | examples = examples }, Cmd.none, [] )

        GotExamples (Err _) ->
            ( model, Cmd.none, [] )

        Retry ->
            ( { model | detail = Remote.Loading, health = Remote.Loading }, fetch context model.tenantId model.endpointId, [] )

        TabsMsg inner ->
            Tabs.update inner model.tabs
                |> (\( tabs, cmd ) ->
                        if Tabs.active tabs == DeliveriesTab && Tabs.active model.tabs /= DeliveriesTab then
                            withLog context { model | tabs = tabs } (Cmd.map TabsMsg cmd)

                        else
                            ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, [] )
                   )

        LogMsg inner ->
            let
                ( log, cmd, out ) =
                    Log.update context inner model.log
            in
            ( { model | log = log }, Cmd.map LogMsg cmd, out )

        OpenTest ->
            case model.detail of
                Remote.Loaded endpoint ->
                    let
                        types =
                            subscribed model endpoint

                        select =
                            model.typeSelect |> Select.setValue (List.head types)

                        ( modal, cmd ) =
                            Modal.open "" model.testModal
                    in
                    ( { model | testModal = modal, typeSelect = select, tested = Nothing, testBusy = False, keys = KlarApi.keys "" }, Cmd.map TestModalMsg cmd, [] )

                _ ->
                    ( model, Cmd.none, [] )

        TestModalMsg inner ->
            Modal.update inner model.testModal
                |> (\( modal, cmd ) -> ( { model | testModal = modal }, Cmd.map TestModalMsg cmd, [] ))

        TypeMsg inner ->
            Select.update inner model.typeSelect
                |> (\( select, cmd ) -> ( { model | typeSelect = select, tested = Nothing }, Cmd.map TypeMsg cmd, [] ))

        PayloadMsg inner ->
            JsonViewer.update inner model.payload
                |> (\( viewer, cmd ) -> ( { model | payload = viewer }, Cmd.map PayloadMsg cmd, [] ))

        SendTest ->
            case ( Select.value model.typeSelect, model.testBusy ) of
                ( Just type_, False ) ->
                    write context { model | testBusy = True, tested = Nothing } "/test" (Just (Encode.object [ ( "type", Encode.string type_ ) ])) Deliveries.testedDecoder Tested
                        |> (\( next, cmd ) -> ( next, cmd, [] ))

                _ ->
                    ( model, Cmd.none, [] )

        Tested reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, testBusy = False }
            in
            case result of
                Err failure ->
                    ( settled, Cmd.none, failed locale failure )

                Ok tested ->
                    withLog context { settled | tested = Just tested } (fetch context model.tenantId model.endpointId)

        CloseTest ->
            Modal.close model.testModal
                |> (\( modal, cmd ) -> ( { model | testModal = modal }, Cmd.map TestModalMsg cmd, [] ))

        Toggle ->
            case model.detail of
                Remote.Loaded endpoint ->
                    let
                        verb =
                            if endpoint.status == "enabled" then
                                "/disable"

                            else
                                "/enable"

                        ( keys, request ) =
                            Context.writeAnew context { method = "POST", url = path model.tenantId model.endpointId ++ verb, body = Just (Encode.object []) } Hooks.endpointDecoder model.keys
                    in
                    ( { model | keys = keys, busy = True }, Transport.send locale request Toggled, [] )

                _ ->
                    ( model, Cmd.none, [] )

        Toggled reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, busy = False }
            in
            case result of
                Err failure ->
                    ( settled, Cmd.none, failed locale failure )

                Ok endpoint ->
                    ( { settled | detail = Remote.Loaded endpoint }
                    , Cmd.none
                    , [ Notify Theme.Success (HookTexts.statusChanged locale endpoint.host endpoint.status) ]
                    )

        AskRoll ->
            ConfirmDialog.open "" model.rollDialog
                |> (\( dialog, cmd ) -> ( { model | rollDialog = dialog, keepOld = False }, Cmd.map RollDialogMsg cmd, [] ))

        RollDialogMsg inner ->
            ConfirmDialog.update inner model.rollDialog
                |> (\( dialog, cmd ) -> ( { model | rollDialog = dialog }, Cmd.map RollDialogMsg cmd, [] ))

        KeepOld on ->
            ( { model | keepOld = on }, Cmd.none, [] )

        CancelRoll ->
            ConfirmDialog.close model.rollDialog
                |> (\( dialog, cmd ) -> ( { model | rollDialog = dialog }, Cmd.map RollDialogMsg cmd, [] ))

        ConfirmRoll ->
            let
                ( dialog, closeCmd ) =
                    ConfirmDialog.close model.rollDialog

                ( next, cmd ) =
                    write context
                        { model | rollDialog = dialog, busy = True }
                        "/roll-secret"
                        (Just
                            (Encode.object
                                [ ( "overlapHours"
                                  , Encode.int
                                        (if model.keepOld then
                                            24

                                         else
                                            0
                                        )
                                  )
                                ]
                            )
                        )
                        Hooks.madeDecoder
                        Rolled
            in
            ( next, Cmd.batch [ Cmd.map RollDialogMsg closeCmd, cmd ], [] )

        Rolled reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, busy = False }
            in
            case Api.secretLost (HookTexts.secretLost locale) result of
                Err failure ->
                    ( settled, Cmd.none, failed locale failure )

                Ok made ->
                    let
                        ( secret, cmd ) =
                            SecretDialog.open made.secret settled.secret
                    in
                    ( { settled | detail = Remote.Loaded made.endpoint, secret = secret }
                    , Cmd.map SecretMsg cmd
                    , [ Notify Theme.Success (Texts.rollDone locale) ]
                    )

        SecretMsg inner ->
            SecretDialog.update inner model.secret
                |> (\( secret, cmd ) -> ( { model | secret = secret }, Cmd.map SecretMsg cmd, [] ))


{-| The delivery log is read again: it was read when the page opened, and a delivery may have come since.
-}
withLog : Context -> Model -> Cmd Msg -> ( Model, Cmd Msg, List Out )
withLog context model cmd =
    let
        ( log, logCmd, out ) =
            Log.refresh context model.log
    in
    ( { model | log = log }, Cmd.batch [ cmd, Cmd.map LogMsg logCmd ], out )


{-| The types a test may send: the endpoint's own, in the catalogue's order.
-}
subscribed : Model -> Endpoint -> List String
subscribed model endpoint =
    let
        all =
            List.map Tuple.first model.examples
    in
    if List.member "*" endpoint.eventTypes then
        all

    else
        List.filter (\t -> List.member t endpoint.eventTypes) all


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        manage =
            Context.canInTenant context "webhook.manage"

        actions =
            case model.detail of
                Remote.Loaded endpoint ->
                    [ Button.view
                        [ Button.secondary
                        , Button.id "endpoint-back"
                        , Button.icon Icon.arrowLeft
                        , Button.href (Link.internal (Route.href (Route.TenantWebhooks model.tenantId)))
                        , Button.settings context.settings
                        ]
                        (Texts.backLabel locale)
                    , Button.view
                        [ Button.secondary
                        , Button.id "endpoint-test"
                        , Button.icon Icon.send
                        , Button.disabled (not manage || List.isEmpty model.examples)
                        , Button.onClick OpenTest
                        , Button.settings context.settings
                        ]
                        (Texts.sendTest locale)
                    , Button.view
                        [ Button.secondary
                        , Button.id "endpoint-toggle"
                        , Button.loading model.busy
                        , Button.disabled (not manage)
                        , Button.onClick Toggle
                        , Button.settings context.settings
                        ]
                        (if endpoint.status == "enabled" then
                            HookTexts.disableLabel locale

                         else
                            HookTexts.enableLabel locale
                        )
                    ]

                _ ->
                    []

        title =
            case model.detail of
                Remote.Loaded endpoint ->
                    endpoint.host

                _ ->
                    DeliveryTexts.endpointTitle locale
    in
    { header = Ui.pageHeader { title = title, subtitle = Texts.intro locale, actions = actions }
    , body =
        Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                model.detail
                (\endpoint ->
                    (if manage && Context.canInTenant context "webhook.secret" then
                        []

                     else
                        [ Layout.stack [ Layout.id "endpoint-readonly" ] [ Text.caption (Copy.readOnlyPage locale) ] ]
                    )
                        ++ [ Tabs.view TabsMsg
                                [ Tabs.ariaLabel (Texts.tabsLabel locale)
                                , Tabs.settings context.settings
                                , Tabs.tabs
                                    [ Tabs.tab OverviewTab (Texts.tabOverview locale) |> Tabs.withPanel (\_ -> overview context model endpoint)
                                    , Tabs.tab DeliveriesTab (Texts.tabDeliveries locale)
                                        |> Tabs.withPanel (\_ -> Html.map LogMsg (Log.viewTable context model.log))
                                    ]
                                ]
                                model.tabs
                           ]
                )
            )
    }


overview : Context -> Model -> Endpoint -> Html Msg
overview context model endpoint =
    let
        locale =
            Settings.locale context.settings

        roll =
            Button.view
                [ Button.small
                , Button.secondary
                , Button.id "endpoint-roll"
                , Button.icon Icon.refresh
                , Button.disabled (not (Context.canInTenant context "webhook.secret"))
                , Button.ariaDisabled model.busy
                , Button.onClick AskRoll
                , Button.settings context.settings
                ]
                (Texts.rollLabel locale)

        events =
            if List.member "*" endpoint.eventTypes then
                HookTexts.allEvents locale

            else
                HookTexts.eventsCount locale (List.length endpoint.eventTypes)
    in
    Layout.stack [ Layout.gap 4 ]
        [ Card.view [ Card.title (DeliveryTexts.chartTitle locale) ]
            [ Chart.barRemote
                [ Chart.stacked, Chart.showTable, Chart.settings context.settings, Chart.ariaLabel (DeliveryTexts.chartTitle locale) ]
                (Remote.map (chartData locale) model.health)
            ]
        , Card.view [ Card.title (DeliveryTexts.endpointTitle locale) ]
            [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings context.settings ]
                [ DescriptionList.text (Texts.factUrl locale) endpoint.url
                , DescriptionList.maybe (Texts.factDescription locale)
                    (if String.isEmpty endpoint.description then
                        Nothing

                     else
                        Just endpoint.description
                    )
                , DescriptionList.text (Texts.factEvents locale) events
                , DescriptionList.html (Texts.factStatus locale)
                    (Layout.stack [ Layout.gap 1 ]
                        [ Badge.view
                            [ Badge.tone
                                (if endpoint.status == "enabled" then
                                    Theme.Success

                                 else
                                    Theme.Warning
                                )
                            , Badge.settings context.settings
                            ]
                            (HookTexts.statusName locale endpoint.status)
                        , if endpoint.status == "disabled" then
                            Text.caption (HookTexts.disabledReason locale endpoint.disabledReason)

                          else
                            Html.text ""
                        ]
                    )
                , DescriptionList.text (Texts.factBehaviour locale) (HookTexts.behaviourName locale endpoint.simBehaviour)
                , DescriptionList.text (Texts.factCreated locale) (Settings.dateTime context.settings endpoint.createdAt)
                , DescriptionList.text (Texts.factLastDelivery locale)
                    (endpoint.lastDeliveryAt |> Maybe.map (Settings.dateTime context.settings) |> Maybe.withDefault (HookTexts.neverDelivered locale))
                , DescriptionList.html (Texts.factSecret locale)
                    (Layout.row [ Layout.gap 2 ] [ Text.code ("whsec_..." ++ endpoint.secretLast4), roll ])
                ]
            ]
        ]


chartData : Locale -> List Day -> Chart.Data
chartData locale days =
    Chart.byCategory (List.map (\d -> Date.fromIso d.day |> Maybe.map (Format.dateShort locale) |> Maybe.withDefault d.day) days)
        [ Chart.series (Dashboard.outcomeName locale "delivered") (List.map (.delivered >> toFloat) days) |> Chart.withTone Theme.Success
        , Chart.series (Dashboard.outcomeName locale "failed") (List.map (.failed >> toFloat) days) |> Chart.withTone Theme.Danger
        , Chart.series (Dashboard.outcomeName locale "waiting") (List.map (.waiting >> toFloat) days) |> Chart.withTone Theme.Warning
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    List.map (Overlay.map LogMsg) (Log.overlays context model.log)
        ++ [ ConfirmDialog.view RollDialogMsg
                [ ConfirmDialog.message (Texts.rollMessage locale)
                , ConfirmDialog.body
                    [ Checkbox.view
                        [ Checkbox.id "endpoint-keep-old"
                        , Checkbox.label (Texts.keepOld locale)
                        , Checkbox.checked model.keepOld
                        , Checkbox.onCheck KeepOld
                        ]
                    ]
                , ConfirmDialog.confirmLabel (Texts.rollConfirm locale)
                , ConfirmDialog.tone Theme.Danger
                , ConfirmDialog.onConfirm ConfirmRoll
                , ConfirmDialog.onCancel CancelRoll
                , ConfirmDialog.settings context.settings
                ]
                model.rollDialog
                (Texts.rollQuestion locale)
           , testDialog context model
           ]
        ++ secretDialog context model


testDialog : Context -> Model -> Overlay Msg
testDialog context model =
    let
        locale =
            Settings.locale context.settings

        types =
            case model.detail of
                Remote.Loaded endpoint ->
                    subscribed model endpoint

                _ ->
                    []

        example =
            Select.value model.typeSelect
                |> Maybe.andThen (\t -> List.filter (\( key, _ ) -> key == t) model.examples |> List.head)
                |> Maybe.map Tuple.second
    in
    Modal.view TestModalMsg
        [ Modal.medium
        , Modal.onRequestClose CloseTest
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "endpoint-test-close", Button.onClick CloseTest, Button.settings context.settings ] (DeliveryTexts.close locale)
            , Button.view
                [ Button.primary
                , Button.id "endpoint-test-send"
                , Button.loading model.testBusy
                , Button.onClick SendTest
                , Button.settings context.settings
                ]
                (Texts.sendTest locale)
            ]
        , Modal.settings context.settings
        ]
        model.testModal
        (Texts.testTitle locale)
        [ Layout.stack [ Layout.gap 3 ]
            ([ Text.caption (Texts.testIntro locale)
             , Select.view TypeMsg
                [ Select.options (List.map (\t -> Select.option t t) types)
                , Select.label (Texts.testType locale)
                , Select.settings context.settings
                ]
                model.typeSelect
             ]
                ++ (case example of
                        Just value ->
                            [ Text.strong (Texts.testPayload locale)
                            , JsonViewer.view PayloadMsg [ JsonViewer.ariaLabel (Texts.testPayload locale), JsonViewer.settings context.settings ] model.payload value
                            ]

                        Nothing ->
                            []
                   )
                ++ (case model.tested of
                        Just tested ->
                            [ Text.paragraph (Texts.testResult locale { code = tested.statusCode, ms = tested.durationMs, error = tested.error })
                            , Link.view [ Link.id "endpoint-test-open", Link.settings context.settings ]
                                (Link.internal (Route.href (Route.TenantDelivery model.tenantId tested.deliveryId)))
                                (DeliveryTexts.openDelivery locale)
                            ]

                        Nothing ->
                            []
                   )
            )
        ]


secretDialog : Context -> Model -> List (Overlay Msg)
secretDialog context model =
    let
        locale =
            Settings.locale context.settings
    in
    SecretDialog.overlay context.settings SecretMsg { title = HookTexts.secretTitle locale, intro = HookTexts.secretIntro locale, label = HookTexts.secretLabel locale } model.secret
