module Page.Delivery exposing (Model, Msg, enter, init, update, view)

{-| One delivery (screen 31), for both routes: the platform's (`/deliveries/{id}`) and the
organisation's (`/tenants/{id}/deliveries/{did}`). A `Splitter`: left the facts and the attempts as
a `Timeline`; right the request of the chosen attempt (the headers that were signed in a
`CodeBlock` with the `Console-Signature` line highlighted, the body in a `JsonViewer`, a raw
view), the response and the event. Resend adds one more attempt.
-}

import Api
import Api.Deliveries as Deliveries exposing (Attempt, Detail)
import Context exposing (Context, Out(..))
import Copy.Deliveries as Texts
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.CodeBlock as CodeBlock
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.JsonViewer as JsonViewer
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Splitter as Splitter
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Route
import Transport
import Ui


type Tab
    = RequestTab
    | ResponseTab
    | EventTab


type alias Model =
    { tenant : Maybe Int
    , id : String
    , detail : Remote Detail
    , picked : Maybe Int
    , splitter : Splitter.State
    , tabs : Tabs.State Tab
    , bodyViewer : JsonViewer.State
    , eventViewer : JsonViewer.State
    , raw : Bool
    , busy : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = Got String (Result Remote.Problem Detail)
    | Retry
    | Pick Int
    | SplitterMsg Splitter.Msg
    | TabsMsg (Tabs.Msg Tab)
    | BodyMsg JsonViewer.Msg
    | EventMsg JsonViewer.Msg
    | ToggleRaw
    | Resend
    | Resent (KlarApi.Reply Detail)


init : Model
init =
    { tenant = Nothing
    , id = ""
    , detail = Remote.NotAsked
    , picked = Nothing
    , splitter = Splitter.init "delivery-split" [ Splitter.percent 38, Splitter.percent 62 ]
    , tabs = Tabs.init "delivery-tabs" RequestTab
    , bodyViewer = JsonViewer.expandAll (JsonViewer.init "delivery-body")
    , eventViewer = JsonViewer.expandAll (JsonViewer.init "delivery-event")
    , raw = False
    , busy = False
    , keys = KlarApi.keys ""
    }


enter : Context -> Maybe Int -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context tenant id model =
    if model.id == id && model.tenant == tenant && model.detail /= Remote.NotAsked then
        ( model
        , if context.opened then
            fetch context tenant id

          else
            Cmd.none
        , []
        )

    else
        ( { init | tenant = tenant, id = id, detail = Remote.Loading, keys = KlarApi.keys "" }
        , fetch context tenant id
        , []
        )


fetch : Context -> Maybe Int -> String -> Cmd Msg
fetch context tenant id =
    Transport.send (Settings.locale context.settings) (KlarApi.get (Deliveries.detailPath tenant id) Deliveries.detailDecoder) (Got id)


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
        Got id result ->
            if id /= model.id then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        ( { model | detail = Remote.Loaded detail }, Cmd.none, [] )

                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | detail = Remote.settle model.detail (Err failure) }, Cmd.none, [] )

        Retry ->
            ( { model | detail = Remote.Loading }, fetch context model.tenant model.id, [] )

        Pick n ->
            ( { model | picked = Just n }, Cmd.none, [] )

        SplitterMsg inner ->
            let
                ( splitter, cmd ) =
                    Splitter.update inner model.splitter
            in
            ( { model | splitter = splitter }, Cmd.map SplitterMsg cmd, [] )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs
            in
            ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, [] )

        BodyMsg inner ->
            let
                ( viewer, cmd ) =
                    JsonViewer.update inner model.bodyViewer
            in
            ( { model | bodyViewer = viewer }, Cmd.map BodyMsg cmd, [] )

        EventMsg inner ->
            let
                ( viewer, cmd ) =
                    JsonViewer.update inner model.eventViewer
            in
            ( { model | eventViewer = viewer }, Cmd.map EventMsg cmd, [] )

        ToggleRaw ->
            ( { model | raw = not model.raw }, Cmd.none, [] )

        Resend ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    ( keys, request ) =
                        Context.write context
                            { method = "POST"
                            , url = Deliveries.detailPath model.tenant model.id ++ "/resend"
                            , body = Just (Encode.object [])
                            }
                            Deliveries.detailDecoder
                            model.keys
                in
                ( { model | busy = True, keys = keys }
                , Transport.send locale request Resent
                , []
                )

        Resent reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, busy = False }
            in
            case result of
                Err failure ->
                    ( settled, Cmd.none, failed locale failure )

                Ok detail ->
                    let
                        code =
                            List.reverse detail.attempts |> List.head |> Maybe.map .statusCode |> Maybe.withDefault 0
                    in
                    ( { settled | detail = Remote.Loaded detail, picked = Nothing }
                    , Cmd.none
                    , [ Notify Theme.Success (Texts.resendDone locale code) ]
                    )


chosen : Model -> Detail -> Maybe Attempt
chosen model detail =
    case model.picked of
        Just n ->
            List.filter (\a -> a.n == n) detail.attempts |> List.head

        Nothing ->
            List.reverse detail.attempts |> List.head


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "delivered" ->
            Theme.Success

        "failed" ->
            Theme.Danger

        "retrying" ->
            Theme.Warning

        _ ->
            Theme.Neutral


codeTone : Int -> Theme.Tone
codeTone code =
    if code >= 200 && code < 300 then
        Theme.Success

    else
        Theme.Danger


headerText : Attempt -> String
headerText attempt =
    attempt.headers |> List.map (\( name, value ) -> name ++ ": " ++ value) |> String.join "\n"


rawText : Detail -> Attempt -> String
rawText detail attempt =
    "POST " ++ detail.endpointUrl ++ " HTTP/1.1\n" ++ headerText attempt ++ "\n\n" ++ detail.body


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        mayResend =
            case model.tenant of
                Just _ ->
                    Context.canInTenant context "webhook.resend"

                Nothing ->
                    Context.can context "delivery.resend"

        backRoute detail =
            case model.tenant of
                Just tenant ->
                    Route.TenantEndpoint tenant detail.delivery.endpointId

                Nothing ->
                    Route.Deliveries

        actions =
            case model.detail of
                Remote.Loaded detail ->
                    [ Button.view
                        [ Button.secondary
                        , Button.id "delivery-back"
                        , Button.icon Icon.arrowLeft
                        , Button.href (Link.internal (Route.href (backRoute detail)))
                        , Button.settings context.settings
                        ]
                        (Texts.logTitle locale)
                    , Button.view
                        [ Button.primary
                        , Button.id "delivery-resend"
                        , Button.icon Icon.send
                        , Button.loading model.busy
                        , Button.disabled (not mayResend)
                        , Button.onClick Resend
                        , Button.settings context.settings
                        ]
                        (Texts.resend locale)
                    ]

                _ ->
                    []
    in
    { header = Ui.pageHeader { title = Texts.deliveryTitle locale, subtitle = model.id, actions = actions }
    , body =
        Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                model.detail
                (\detail -> [ inspector context model detail ])
            )
    }


inspector : Context -> Model -> Detail -> Html Msg
inspector context model detail =
    Splitter.view SplitterMsg
        [ Splitter.height 720, Splitter.stackBelow 1000, Splitter.stackedAsContent, Splitter.settings context.settings ]
        model.splitter
        [ Splitter.pane "delivery-left" (left context model detail) |> Splitter.minPixels 300
        , Splitter.pane "delivery-right" (right context model detail) |> Splitter.minPixels 360
        ]


left : Context -> Model -> Detail -> Html Msg
left context model detail =
    let
        locale =
            Settings.locale context.settings

        row =
            detail.delivery

        endpointRoute =
            Route.TenantEndpoint row.tenantId row.endpointId

        events =
            List.map
                (\a ->
                    Timeline.event ("attempt-" ++ String.fromInt a.n) a.at (Texts.attemptLine locale { n = a.n, kind = a.kind, code = a.statusCode, ms = a.durationMs, error = a.error })
                        |> Timeline.withTone (codeTone a.statusCode)
                        |> Timeline.withOnClick (Pick a.n)
                        |> (if a.error /= "" then
                                Timeline.withDescription a.error

                            else
                                identity
                           )
                )
                detail.attempts
    in
    Layout.stack [ Layout.gap 4 ]
        [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings context.settings ]
            [ DescriptionList.html (Texts.colStatus locale) (Badge.view [ Badge.tone (statusTone row.status), Badge.settings context.settings ] (Texts.statusName locale row.status))
            , if Context.can context "delivery.read" then
                DescriptionList.html (Texts.eventLabel locale)
                    (Link.view [ Link.id "delivery-event", Link.settings context.settings ]
                        (Link.internal (Route.href Route.Events ++ "?event=" ++ detail.eventId))
                        (detail.eventId ++ " " ++ detail.eventType)
                    )

              else
                DescriptionList.text (Texts.eventLabel locale) (detail.eventId ++ " " ++ detail.eventType)
            , DescriptionList.text (Texts.colTenant locale) row.tenantName
            , DescriptionList.html (Texts.colEndpoint locale)
                (Link.view [ Link.id "delivery-endpoint", Link.settings context.settings ] (Link.internal (Route.href endpointRoute)) row.endpointHost)
            , DescriptionList.text (Texts.colTime locale) (Settings.dateTime context.settings row.createdAt)
            , DescriptionList.text (Texts.colNext locale)
                (row.nextAttemptAt |> Maybe.map (Settings.dateTime context.settings) |> Maybe.withDefault (Texts.noNext locale))
            ]
        , Timeline.view [ Timeline.ariaLabel (Texts.colAttempts locale), Timeline.ungrouped, Timeline.settings context.settings ] events
        ]


right : Context -> Model -> Detail -> Html Msg
right context model detail =
    let
        locale =
            Settings.locale context.settings

        attempt =
            chosen model detail
    in
    Tabs.view TabsMsg
        [ Tabs.ariaLabel (Texts.deliveryTitle locale)
        , Tabs.settings context.settings
        , Tabs.tabs
            [ Tabs.tab RequestTab (Texts.tabRequest locale) |> Tabs.withPanel (\_ -> requestPanel context model detail attempt)
            , Tabs.tab ResponseTab (Texts.tabResponse locale) |> Tabs.withPanel (\_ -> responsePanel context attempt)
            , Tabs.tab EventTab (Texts.eventLabel locale) |> Tabs.withPanel (\_ -> eventPanel context model detail)
            ]
        ]
        model.tabs


requestPanel : Context -> Model -> Detail -> Maybe Attempt -> Html Msg
requestPanel context model detail attempt =
    let
        locale =
            Settings.locale context.settings
    in
    case attempt of
        Nothing ->
            Text.paragraph (Texts.noAttempts locale)

        Just a ->
            Layout.stack [ Layout.gap 3 ]
                [ Layout.row []
                    [ Button.view
                        [ Button.small
                        , Button.secondary
                        , Button.id "delivery-raw"
                        , Button.onClick ToggleRaw
                        , Button.settings context.settings
                        ]
                        (if model.raw then
                            Texts.structuredView locale

                         else
                            Texts.rawView locale
                        )
                    ]
                , if model.raw then
                    CodeBlock.view [ CodeBlock.download ("delivery-" ++ detail.delivery.id ++ ".txt"), CodeBlock.settings context.settings ]
                        { id = "delivery-raw-block", label = Texts.rawView locale, source = rawText detail a }

                  else
                    Layout.stack [ Layout.gap 3 ]
                        [ Text.strong (Texts.requestHeadersLabel locale)
                        , CodeBlock.view
                            [ CodeBlock.highlightLines [ List.length a.headers ]
                            , CodeBlock.lineNumbers True
                            , CodeBlock.settings context.settings
                            ]
                            { id = "delivery-headers", label = Texts.requestHeadersLabel locale, source = headerText a }
                        , Text.caption (Texts.signatureNote locale)
                        , Text.strong (Texts.requestBodyLabel locale)
                        , bodyView context model detail
                        ]
                ]


bodyView : Context -> Model -> Detail -> Html Msg
bodyView context model detail =
    let
        locale =
            Settings.locale context.settings
    in
    case Decode.decodeString Decode.value detail.body of
        Ok value ->
            JsonViewer.view BodyMsg [ JsonViewer.findBox, JsonViewer.ariaLabel (Texts.requestBodyLabel locale), JsonViewer.settings context.settings ] model.bodyViewer value

        Err _ ->
            CodeBlock.view [ CodeBlock.settings context.settings ] { id = "delivery-body-text", label = Texts.requestBodyLabel locale, source = detail.body }


responsePanel : Context -> Maybe Attempt -> Html Msg
responsePanel context attempt =
    let
        locale =
            Settings.locale context.settings
    in
    case attempt of
        Nothing ->
            Text.paragraph (Texts.noAttempts locale)

        Just a ->
            Layout.stack [ Layout.gap 3 ]
                [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings context.settings ]
                    [ DescriptionList.text (Texts.colCode locale)
                        (if a.statusCode == 0 then
                            a.error

                         else
                            String.fromInt a.statusCode
                        )
                    , DescriptionList.text (Texts.colDuration locale) (Format.int locale a.durationMs)
                    , DescriptionList.text (Texts.colTime locale) (Settings.dateTime context.settings a.at)
                    ]
                , if String.isEmpty a.responseBody then
                    Text.paragraph (Texts.noResponse locale)

                  else
                    CodeBlock.view [ CodeBlock.settings context.settings ]
                        { id = "delivery-response", label = Texts.tabResponse locale, source = a.responseBody }
                ]


eventPanel : Context -> Model -> Detail -> Html Msg
eventPanel context model detail =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.stack [ Layout.gap 3 ]
        [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings context.settings ]
            [ DescriptionList.text "ID" detail.eventId
            , DescriptionList.text (Texts.colType locale) detail.eventType
            , DescriptionList.text (Texts.colTime locale) (Settings.dateTime context.settings detail.eventAt)
            ]
        , JsonViewer.view EventMsg [ JsonViewer.findBox, JsonViewer.ariaLabel (Texts.eventLabel locale), JsonViewer.settings context.settings ] model.eventViewer detail.payload
        ]
