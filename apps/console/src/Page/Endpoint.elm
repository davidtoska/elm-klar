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
import Copy.Deliveries as DeliveryTexts
import Copy.Endpoint as Texts
import Copy.Webhooks as HookTexts
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Checkbox as Checkbox
import Klar.ConfirmDialog as ConfirmDialog
import Klar.CopyField as CopyField
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.JsonViewer as JsonViewer
import Klar.Layout as Layout
import Klar.Link as Link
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
import Ports
import Route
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
    , secret : Maybe String
    , secretModal : Modal.State
    , secretField : CopyField.State
    , keys : Api.Keys
    , busy : Bool
    }


type Msg
    = GotEndpoint Int (Result Api.Failure Endpoint)
    | GotHealth Int (Result Api.Failure (List Day))
    | GotExamples (Result Api.Failure (List ( String, Decode.Value )))
    | Retry
    | TabsMsg (Tabs.Msg Tab)
    | LogMsg Log.Msg
    | OpenTest
    | TestModalMsg Modal.Msg
    | TypeMsg (Select.Msg String)
    | PayloadMsg JsonViewer.Msg
    | SendTest
    | Tested (Result Api.Failure Deliveries.Tested)
    | CloseTest
    | Toggle
    | Toggled (Result Api.Failure Endpoint)
    | AskRoll
    | RollDialogMsg ConfirmDialog.Msg
    | KeepOld Bool
    | ConfirmRoll
    | CancelRoll
    | Rolled (Result Api.Failure Hooks.Made)
    | SecretMsg Modal.Msg
    | CloseSecret
    | CopyMsg CopyField.Msg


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
    , secret = Nothing
    , secretModal = Modal.init "endpoint-secret-dialog"
    , secretField = CopyField.init "endpoint-secret"
    , keys = Api.initKeys "endpoint"
    , busy = False
    }


{-| A secret that is still shown.
-}
isDirty : Model -> Bool
isDirty model =
    model.secret /= Nothing


path : Int -> Int -> String
path tenantId endpointId =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/webhooks/" ++ String.fromInt endpointId


get : Context -> String -> Decode.Decoder a -> (Result Api.Failure a -> Msg) -> Cmd Msg
get context url decoder toMsg =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = url
        , key = ""
        , body = Nothing
        , decoder = decoder
        , toMsg = toMsg
        }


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
                    , keys = Api.initKeys (context.keySeed ++ "-endpoint-" ++ String.fromInt endpointId)
                }

        ( log, logCmd, logOut ) =
            Log.enter context (Log.OfEndpoint tenantId endpointId) "" base.log
    in
    ( { base | log = log }
    , Cmd.batch
        [ if same then
            Cmd.none

          else
            Cmd.batch [ fetch context tenantId endpointId, get context "/api/event-types" Deliveries.examplesDecoder GotExamples ]
        , Cmd.map LogMsg logCmd
        ]
    , logOut
    )


failed : Api.Failure -> List Out
failed failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger failure.message ]


write : Context -> Model -> String -> Maybe Encode.Value -> Decode.Decoder a -> (Result Api.Failure a -> Msg) -> ( Model, Cmd Msg )
write context model suffix payload decoder toMsg =
    let
        ( taken, keys ) =
            Api.takeKey model.keys
    in
    ( { model | keys = keys }
    , Api.request
        { locale = Settings.locale context.settings
        , method = "POST"
        , path = path model.tenantId model.endpointId ++ suffix
        , key = taken
        , body = payload
        , decoder = decoder
        , toMsg = toMsg
        }
    )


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
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | detail = Remote.settle model.detail (Err (Api.toProblem failure)) }, Cmd.none, [] )

        GotHealth id result ->
            if id /= model.endpointId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok days ->
                        ( { model | health = Remote.Loaded days }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | health = Remote.settle model.health (Err (Api.toProblem failure)) }, Cmd.none, [] )

        GotExamples (Ok examples) ->
            ( { model | examples = examples }, Cmd.none, [] )

        GotExamples (Err _) ->
            ( model, Cmd.none, [] )

        Retry ->
            ( { model | detail = Remote.Loading, health = Remote.Loading }, fetch context model.tenantId model.endpointId, [] )

        TabsMsg inner ->
            Tabs.update inner model.tabs
                |> (\( tabs, cmd ) -> ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, [] ))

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

                        -- klar-lint: verified opened from the Send test event button; the dialog returns the focus to it
                        ( modal, cmd ) =
                            Modal.open "" model.testModal
                    in
                    ( { model | testModal = modal, typeSelect = select, tested = Nothing, testBusy = False }, Cmd.map TestModalMsg cmd, [] )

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

        Tested result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, testBusy = False }
            in
            case result of
                Err failure ->
                    ( settled, Cmd.none, failed failure )

                Ok tested ->
                    ( { settled | tested = Just tested }
                    , Cmd.batch [ fetch context model.tenantId model.endpointId ]
                    , []
                    )

        CloseTest ->
            Modal.close model.testModal
                |> (\( modal, cmd ) -> ( { model | testModal = modal }, Cmd.map TestModalMsg cmd, [] ))

        Toggle ->
            case model.detail of
                Remote.Loaded endpoint ->
                    write context
                        model
                        (if endpoint.status == "enabled" then
                            "/disable"

                         else
                            "/enable"
                        )
                        Nothing
                        Hooks.endpointDecoder
                        Toggled
                        |> (\( next, cmd ) -> ( { next | busy = True }, cmd, [] ))

                _ ->
                    ( model, Cmd.none, [] )

        Toggled result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, busy = False }
            in
            case result of
                Err failure ->
                    ( settled, Cmd.none, failed failure )

                Ok endpoint ->
                    ( { settled | detail = Remote.Loaded endpoint }
                    , Cmd.none
                    , [ Notify Theme.Success (HookTexts.statusChanged locale endpoint.host endpoint.status) ]
                    )

        AskRoll ->
            -- klar-lint: verified opened from the Roll secret button; the dialog returns the focus to it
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

        Rolled result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, busy = False }
            in
            case result of
                Err failure ->
                    ( settled, Cmd.none, failed failure )

                Ok made ->
                    let
                        -- klar-lint: verified opened by the confirmed roll; the secret is shown once
                        ( modal, cmd ) =
                            Modal.open "" settled.secretModal
                    in
                    ( { settled | detail = Remote.Loaded made.endpoint, secret = Just made.secret, secretModal = modal }
                    , Cmd.map SecretMsg cmd
                    , [ Notify Theme.Success (Texts.rollDone locale) ]
                    )

        SecretMsg inner ->
            Modal.update inner model.secretModal
                |> (\( modal, cmd ) -> ( { model | secretModal = modal }, Cmd.map SecretMsg cmd, [] ))

        CloseSecret ->
            Modal.close model.secretModal
                |> (\( modal, cmd ) -> ( { model | secretModal = modal, secret = Nothing }, Cmd.map SecretMsg cmd, [] ))

        CopyMsg inner ->
            CopyField.update Ports.copyToClipboard inner model.secretField
                |> (\( field, cmd ) -> ( { model | secretField = field }, Cmd.map CopyMsg cmd, [] ))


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
                    [ Tabs.view TabsMsg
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
                , Button.disabled (not (Context.canInTenant context "webhook.secret") || model.busy)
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
                (Remote.map chartData model.health)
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


chartData : List Day -> Chart.Data
chartData days =
    Chart.byCategory (List.map (\d -> String.right 5 d.day) days)
        [ Chart.series "delivered" (List.map (.delivered >> toFloat) days) |> Chart.withTone Theme.Success
        , Chart.series "failed" (List.map (.failed >> toFloat) days) |> Chart.withTone Theme.Danger
        , Chart.series "waiting" (List.map (.waiting >> toFloat) days) |> Chart.withTone Theme.Warning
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
    case model.secret of
        Just secret ->
            [ Modal.view SecretMsg
                [ Modal.small
                , Modal.onRequestClose CloseSecret
                , Modal.footer [ Button.view [ Button.primary, Button.id "endpoint-secret-close", Button.onClick CloseSecret, Button.settings context.settings ] (HookTexts.doneLabel locale) ]
                , Modal.settings context.settings
                ]
                model.secretModal
                (HookTexts.secretTitle locale)
                [ Layout.stack [ Layout.gap 3 ]
                    [ Text.caption (HookTexts.secretIntro locale)
                    , CopyField.view CopyMsg [ CopyField.label (HookTexts.secretLabel locale), CopyField.settings context.settings ] secret model.secretField
                    ]
                ]
            ]

        Nothing ->
            []
