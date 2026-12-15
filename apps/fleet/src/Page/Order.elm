module Page.Order exposing (Model, Msg, failure, init, loaded, overlays, reload, update, view)

{-| One order (plan screen 5): facts on the Overview tab, then Tracking, Attempts, Proof,
Messages, Exceptions and History. The header holds the actions the person may make: hold,
release, cancel, new attempt and the delivery note. Hold and release answer with a toast that
undoes them; cancel and a new attempt ask first.

The page owns its dialog and toasts; Main gives them to the shell with `overlays`.

-}

import Api exposing (Failure)
import Api.Orders as Orders exposing (Detail)
import Context exposing (Context)
import Copy
import Copy.OrderPage as Words
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as E
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Klar.Toast as Toast
import Ui
import Ui.Detail as Detail
import Ui.OrderStates as OrderStates


type Tab
    = Overview
    | Tracking
    | Attempts
    | Proof
    | Messages
    | Exceptions
    | History


type Action
    = Hold
    | Release
    | Cancel
    | Reattempt


type alias Model =
    { id : Int
    , detail : Remote Detail
    , tabs : Tabs.State Tab
    , attempts : Table.State Int
    , dialog : ConfirmDialog.State
    , pending : Maybe Action
    , toasts : Toast.State Msg
    , seed : String
    , counter : Int
    , attempt : Ui.Attempt
    }


type Msg
    = Got Int (Result Failure Detail)
    | Reload
    | TabsMsg (Tabs.Msg Tab)
    | AttemptsMsg Table.Msg
    | Ask Action
    | Run Action
    | Done Action (Result Failure Detail)
    | CancelDialog
    | DialogMsg ConfirmDialog.Msg
    | ToastMsg Toast.Msg


init : String -> Int -> ( Model, Cmd Msg )
init seed id =
    ( { id = id
      , detail = Remote.Loading
      , tabs = Tabs.init "order-tabs" Overview
      , attempts = Table.init "order-attempts"
      , dialog = ConfirmDialog.init "order-dialog"
      , pending = Nothing
      , toasts = Toast.init "order-toasts"
      , seed = seed
      , counter = 0
      , attempt = Nothing
      }
    , load id
    )


{-| The message of the page's Refresh button, for Main's own Reload.
-}
reload : Msg
reload =
    Reload


{-| What the page has loaded, for the delivery note that prints it.
-}
loaded : Model -> Remote Detail
loaded model =
    model.detail


load : Int -> Cmd Msg
load id =
    Api.get ("/api/orders/" ++ String.fromInt id) Orders.decoder (Got id)


{-| The failure of a reply, so that Main can end the session on a 401.
-}
failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got _ (Err f) ->
            Just f

        Done _ (Err f) ->
            Just f

        _ ->
            Nothing



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        Got id result ->
            if id /= model.id then
                ( model, Cmd.none )

            else
                ( { model | detail = Remote.settle model.detail (Result.mapError Api.failureProblem result) }, Cmd.none )

        Reload ->
            ( { model | detail = Remote.refresh model.detail }, load model.id )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs
            in
            ( { model | tabs = tabs }, Cmd.map TabsMsg cmd )

        AttemptsMsg inner ->
            let
                ( attempts, cmd ) =
                    Table.update inner model.attempts
            in
            ( { model | attempts = attempts }, Cmd.map AttemptsMsg cmd )

        Ask action ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open (openerId action) model.dialog
            in
            ( { model | dialog = dialog, pending = Just action }, Cmd.map DialogMsg cmd )

        Run action ->
            send ctx action model

        Done action result ->
            let
                answered =
                    { model | attempt = Ui.attemptAnswered (Result.toMaybe (swap result)) model.attempt }
            in
            case result of
                Ok detail ->
                    let
                        ( closed, closeCmd ) =
                            closeDialog answered

                        ( toasts, toastCmd ) =
                            Toast.push (toastFor ctx action detail) closed.toasts
                    in
                    ( { closed | detail = Remote.Loaded detail, toasts = toasts }
                    , Cmd.batch [ closeCmd, Cmd.map ToastMsg toastCmd ]
                    )

                Err problem ->
                    if ConfirmDialog.isBusy answered.dialog then
                        ( { answered | dialog = ConfirmDialog.setFailed (Api.failureProblem problem) answered.dialog }, Cmd.none )

                    else
                        let
                            ( toasts, toastCmd ) =
                                Toast.push [ Toast.tone Theme.Danger, Toast.title (Words.failed ctx.locale), Toast.message problem.message ] answered.toasts
                        in
                        ( { answered | toasts = toasts }, Cmd.map ToastMsg toastCmd )

        CancelDialog ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none )

            else
                closeDialog model

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )


swap : Result a b -> Result b a
swap result =
    case result of
        Ok a ->
            Err a

        Err b ->
            Ok b


closeDialog : Model -> ( Model, Cmd Msg )
closeDialog model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, pending = Nothing }, Cmd.map DialogMsg cmd )


openerId : Action -> String
openerId action =
    case action of
        Cancel ->
            "order-cancel"

        Reattempt ->
            "order-reattempt"

        Hold ->
            "order-hold"

        Release ->
            "order-release"


toastFor : Context -> Action -> Detail -> List (Toast.Attribute Msg)
toastFor ctx action detail =
    case action of
        Hold ->
            [ Toast.tone Theme.Warning, Toast.message (Words.orderHeld ctx.locale detail.number), Toast.action (Words.undo ctx.locale) (Run Release), Toast.settings ctx.settings ]

        Release ->
            [ Toast.tone Theme.Success, Toast.message (Words.orderReleased ctx.locale detail.number), Toast.action (Words.undo ctx.locale) (Run Hold), Toast.settings ctx.settings ]

        Cancel ->
            [ Toast.tone Theme.Neutral, Toast.message (Words.cancelled ctx.locale), Toast.settings ctx.settings ]

        Reattempt ->
            [ Toast.tone Theme.Success, Toast.message (Words.newAttempt ctx.locale ++ ": " ++ detail.number), Toast.settings ctx.settings ]


{-| The date a new attempt gets: the day after today, in the zone of the settings. The window
is the one the order has.
-}
reattemptDay : Context -> String
reattemptDay ctx =
    Date.fromPosix (Settings.zone ctx.settings) ctx.now |> Date.addDays 1 |> Date.toIso


send : Context -> Action -> Model -> ( Model, Cmd Msg )
send ctx action model =
    case Remote.toMaybe model.detail of
        Nothing ->
            ( model, Cmd.none )

        Just detail ->
            let
                verb =
                    case action of
                        Hold ->
                            "hold"

                        Release ->
                            "release"

                        Cancel ->
                            "cancel"

                        Reattempt ->
                            "reattempt"

                body =
                    E.object
                        (( "version", E.int detail.version )
                            :: (if action == Reattempt then
                                    [ ( "dueOn", E.string (reattemptDay ctx) )
                                    , ( "windowFromMin", E.int detail.windowFromMin )
                                    , ( "windowToMin", E.int detail.windowToMin )
                                    ]

                                else
                                    []
                               )
                        )

                fresh =
                    model.seed ++ "-order-" ++ String.fromInt model.counter

                ( key, attempt ) =
                    Ui.attemptKey fresh model.attempt (E.encode 0 body)
            in
            ( { model
                | counter = model.counter + 1
                , attempt = attempt
                , dialog =
                    if ConfirmDialog.isOpen model.dialog then
                        ConfirmDialog.setBusy model.dialog

                    else
                        model.dialog
              }
            , Api.send "POST" ("/api/orders/" ++ String.fromInt detail.id ++ "/" ++ verb) (Just key) (Just body) Orders.decoder (Done action)
            )



-- VIEW


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        number =
            Remote.toMaybe model.detail |> Maybe.map .number |> Maybe.withDefault ""

        common =
            [ ConfirmDialog.onCancel CancelDialog, ConfirmDialog.settings ctx.settings ]

        dialog =
            case model.pending of
                Just Reattempt ->
                    [ ConfirmDialog.message
                        (Words.reattemptMessage ctx.locale
                            number
                            (Ui.dateText ctx.settings (reattemptDay ctx))
                            (Remote.toMaybe model.detail |> Maybe.map (\d -> Ui.windowMinutes d.windowFromMin d.windowToMin) |> Maybe.withDefault "")
                        )
                    , ConfirmDialog.consequences (Words.reattemptConsequences ctx.locale (Remote.toMaybe model.detail |> Maybe.map .attempts |> Maybe.withDefault 0) 3)
                    , ConfirmDialog.confirmLabel (Words.reattemptLabel ctx.locale)
                    , ConfirmDialog.onConfirm (Run Reattempt)
                    ]
                        ++ common

                _ ->
                    [ ConfirmDialog.tone Theme.Danger
                    , ConfirmDialog.message (Words.cancelMessage ctx.locale number)
                    , ConfirmDialog.consequences (Words.cancelConsequences ctx.locale (Remote.toMaybe model.detail |> Maybe.andThen .routeId |> (/=) Nothing))
                    , ConfirmDialog.confirmLabel (Words.cancelLabel ctx.locale)
                    , ConfirmDialog.onConfirm (Run Cancel)
                    ]
                        ++ common
    in
    [ ConfirmDialog.view DialogMsg dialog model.dialog (Words.cancelTitle ctx.locale |> titleFor ctx model.pending)
    , Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts
    ]


titleFor : Context -> Maybe Action -> String -> String
titleFor ctx pending cancelTitle =
    if pending == Just Reattempt then
        Words.newAttempt ctx.locale

    else
        cancelTitle


view : Context -> List String -> Model -> Html Msg
view ctx permissions model =
    let
        can permission =
            List.member permission permissions
    in
    case Remote.toMaybe model.detail of
        Just detail ->
            Detail.frame
                { back = { href = "/orders", label = Words.back ctx.locale }
                , title = detail.number
                , badges =
                    [ Badge.status (Ui.orderTone detail.status) (Copy.status ctx.locale detail.status)
                    , Badge.status (Ui.priorityTone detail.priority) (Copy.priority ctx.locale detail.priority)
                    ]
                , actions = actions ctx can detail
                }
                (tabsView ctx model detail)

        Nothing ->
            Detail.frame
                { back = { href = "/orders", label = Words.back ctx.locale }, title = Copy.orders ctx.locale, badges = [], actions = [] }
                (RemoteView.view [ RemoteView.id "order-detail", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ] model.detail (\_ -> []))


actions : Context -> (String -> Bool) -> Detail -> List (Html Msg)
actions ctx can detail =
    let
        settings =
            ctx.settings

        button attrs label =
            Button.view (Button.settings settings :: attrs) label

        write =
            can "order.write"

        when condition item =
            if condition then
                [ item ]

            else
                []
    in
    List.concat
        [ when (write && (detail.status == "new" || detail.status == "planned"))
            (button [ Button.secondary, Button.id "order-hold", Button.icon Icon.pause, Button.onClick (Run Hold) ] (Words.hold ctx.locale))
        , when (write && detail.status == "on_hold")
            (button [ Button.secondary, Button.id "order-release", Button.icon Icon.play, Button.onClick (Run Release) ] (Words.release ctx.locale))
        , when (write && detail.status == "failed")
            (button [ Button.secondary, Button.id "order-reattempt", Button.icon Icon.refresh, Button.onClick (Ask Reattempt) ] (Words.newAttempt ctx.locale))
        , when (can "order.cancel" && List.member detail.status [ "new", "planned", "on_hold", "failed" ])
            (button [ Button.danger, Button.id "order-cancel", Button.icon Icon.close, Button.onClick (Ask Cancel) ] (Words.cancelTitle ctx.locale))
        , [ button
                [ Button.secondary
                , Button.id "order-print"
                , Button.icon Icon.print
                , Button.href (Link.internal ("/print/delivery-note/" ++ String.fromInt detail.id))
                , Button.newTab
                ]
                (Words.print ctx.locale)
          , button [ Button.ghost, Button.id "order-reload", Button.icon Icon.refresh, Button.onClick Reload ] (Copy.refresh ctx.locale)
          ]
        ]


tabsView : Context -> Model -> Detail -> List (Html Msg)
tabsView ctx model detail =
    let
        locale =
            ctx.locale

        panel name content =
            Tabs.tab name (Words.tab locale (tabName name))
                |> Tabs.withPanel (\() -> content)

        count n tab =
            if n > 0 then
                Tabs.withCount n tab

            else
                tab
    in
    [ OrderStates.view ctx detail.status
    , Tabs.view TabsMsg
        [ Tabs.ariaLabel (Copy.orders locale ++ " " ++ detail.number)
        , Tabs.settings ctx.settings
        , Tabs.tabs
            [ panel Overview (overview ctx detail)
            , panel Tracking (tracking ctx detail) |> count (List.length detail.tracking)
            , panel Attempts (attemptsTab ctx model detail) |> count (List.length detail.attemptList)
            , panel Proof (proof ctx detail) |> count (List.length detail.files)
            , panel Messages (messages ctx detail) |> count (List.length detail.messages)
            , panel Exceptions (exceptions ctx detail) |> count (List.length detail.exceptions)
            , panel History (history ctx detail)
            ]
        ]
        model.tabs
    ]


tabName : Tab -> String
tabName tab =
    case tab of
        Overview ->
            "overview"

        Tracking ->
            "tracking"

        Attempts ->
            "attempts"

        Proof ->
            "proof"

        Messages ->
            "messages"

        Exceptions ->
            "exceptions"

        History ->
            "history"



-- TABS


overview : Context -> Detail -> Html Msg
overview ctx detail =
    let
        fact name =
            Words.fact ctx.locale name

        settings =
            ctx.settings

        list items =
            DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ] items

        kgText grams =
            Format.decimal ctx.locale 1 (toFloat grams / 1000) ++ " kg"

        requirements =
            List.concat
                [ flag detail.cooled (fact "cooled")
                , flag detail.needsTailLift (fact "tailLift")
                , flag detail.podRequired (fact "pod")
                ]

        flag on label =
            if on then
                [ Badge.status Theme.Info label ]

            else
                []
    in
    Layout.stack [ Layout.gap 4 ]
        [ Detail.card ctx
            (Copy.orders ctx.locale)
            [ list
                [ DescriptionList.text (fact "customer") detail.customer
                , DescriptionList.text (fact "recipient") detail.recipientName
                , DescriptionList.text (fact "phone") detail.recipientPhone
                , DescriptionList.text (fact "address") (detail.address.street ++ ", " ++ detail.address.postalCode ++ " " ++ detail.address.city)
                , DescriptionList.maybe (fact "access") (nonEmpty detail.address.accessNote)
                , DescriptionList.text (fact "service") (Words.service ctx.locale detail.service)
                , DescriptionList.text (fact "due") (Ui.dateText settings detail.dueOn)
                , DescriptionList.text (fact "window") (Ui.windowMinutes detail.windowFromMin detail.windowToMin)
                , DescriptionList.text (fact "depot") detail.depotName
                , DescriptionList.text (fact "attempts") (String.fromInt detail.attempts)
                ]
            ]
        , Detail.card ctx
            (fact "weight" ++ " / " ++ fact "volume")
            [ list
                [ DescriptionList.text (fact "weight") (kgText detail.weightG)
                , DescriptionList.text (fact "volume") (Format.int ctx.locale detail.volumeL ++ " l")
                , DescriptionList.text (fact "parcels") (String.fromInt detail.parcels)
                , DescriptionList.html (fact "requirements")
                    (if List.isEmpty requirements then
                        Text.muted (Detail.none ctx)

                     else
                        Layout.row [ Layout.gap 2, Layout.wrap ] requirements
                    )
                , DescriptionList.text (fact "price") (Detail.money ctx detail.priceMinor)
                , DescriptionList.text (fact "cod")
                    (if detail.codMinor > 0 then
                        Detail.money ctx detail.codMinor

                     else
                        Detail.none ctx
                    )
                , DescriptionList.maybe (fact "reference") (nonEmpty detail.reference)
                , DescriptionList.maybe (fact "instructions") (nonEmpty detail.instructions)
                ]
            , deliveryCodeLine ctx detail
            ]
        , Detail.card ctx
            (fact "route")
            [ list
                [ DescriptionList.html (fact "route")
                    (case ( detail.routeId, detail.routeCode ) of
                        ( Just id, Just code ) ->
                            Ui.link settings ("/routes/" ++ String.fromInt id) code

                        _ ->
                            Text.muted (Words.notOnRoute ctx.locale)
                    )
                , DescriptionList.maybe (fact "planned") (Maybe.map (Settings.dateTime settings << .plannedArrivalAt) detail.stop)
                , DescriptionList.maybe (fact "eta") (Maybe.map (Settings.dateTime settings << .etaAt) detail.stop)
                , DescriptionList.maybe (fact "delivered") (Maybe.map (Settings.dateTime settings) detail.deliveredAt)
                ]
            ]
        ]


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.isEmpty (String.trim text) then
        Nothing

    else
        Just text


{-| The code is read to the recipient on the phone by a person who may write orders; everyone
else sees only that the order needs one.
-}
deliveryCodeLine : Context -> Detail -> Html Msg
deliveryCodeLine ctx detail =
    case ( detail.deliveryCode, detail.codeRequired ) of
        ( Just digits, _ ) ->
            Text.strong (Words.deliveryCode ctx.locale digits)

        ( Nothing, True ) ->
            Text.strong (Words.deliveryCodeRequired ctx.locale)

        _ ->
            Layout.stack [] []


tracking : Context -> Detail -> Html Msg
tracking ctx detail =
    Timeline.view
        [ Timeline.settings ctx.settings
        , Timeline.ariaLabel (Words.trackingTitle ctx.locale)
        , Timeline.headingLevel 3
        , Timeline.ungrouped
        , Timeline.id "order-tracking"
        ]
        (List.indexedMap
            (\i e ->
                Timeline.event (String.fromInt i) e.at (Words.trackingKind ctx.locale e.kind)
                    |> Timeline.withAuthor e.actor
                    |> Timeline.withDescription e.detail
                    |> Timeline.withTone (trackingTone e.kind)
            )
            detail.tracking
        )


trackingTone : String -> Theme.Tone
trackingTone kind =
    case kind of
        "delivered" ->
            Theme.Success

        "failed" ->
            Theme.Danger

        "held" ->
            Theme.Warning

        "cancelled" ->
            Theme.Danger

        _ ->
            Theme.Neutral


attemptsTab : Context -> Model -> Detail -> Html Msg
attemptsTab ctx model detail =
    let
        fact name =
            Words.fact ctx.locale name
    in
    Table.view AttemptsMsg
        [ Table.remote (Remote.Loaded detail.attemptList)
        , Table.rowId Ids.int .stopId
        , Table.rowLabel (\a -> fact "attempt" ++ " " ++ String.fromInt a.attempt)
        , Table.columns
            [ Table.int (Table.columnId "attempt") (fact "attempt") .attempt []
            , Table.link (Table.columnId "route")
                (fact "route")
                { text = .routeCode, target = \a -> Link.internal ("/routes/" ++ String.fromInt a.routeId) }
                []
            , Table.status (Table.columnId "outcome") (fact "outcome") (\a -> ( Ui.stopTone a.status, Copy.status ctx.locale a.status )) []
            , Table.text (Table.columnId "reason") (fact "reason") .failureReason []
            , Table.int (Table.columnId "late") (fact "late") .lateMin [ Table.alignRight ]
            , Table.text (Table.columnId "recipient") (fact "recipient") .recipient []
            , Table.text (Table.columnId "completed") (fact "completed") (\a -> a.completedAt |> Maybe.map (Settings.dateTime ctx.settings) |> Maybe.withDefault "") []
            ]
        , Table.ariaLabel (Words.attemptsTitle ctx.locale)
        , Table.emptyState [ EmptyState.title (Words.noAttempts ctx.locale) ]
        , Table.settings ctx.settings
        ]
        model.attempts


proof : Context -> Detail -> Html Msg
proof ctx detail =
    if List.isEmpty detail.files then
        EmptyState.view [ EmptyState.title (Words.noProof ctx.locale), EmptyState.settings ctx.settings ]

    else
        Layout.stack [ Layout.gap 3 ]
            (List.map (proofFile ctx) detail.files)


proofFile : Context -> Orders.File -> Html Msg
proofFile ctx file =
    Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
        [ if String.startsWith "image/" file.contentType then
            -- KLAR GAP: no image viewer; the picture is a plain img on the file's address.
            Html.img [ Attr.src file.url, Attr.alt file.filename, Attr.width 160, Attr.class "proof-picture" ] []

          else
            Icon.view Icon.file
        , Layout.stack [ Layout.gap 1 ]
            [ Text.strong file.filename
            , Text.muted (Format.bytes ctx.locale file.size ++ " · " ++ file.uploadedBy ++ " · " ++ Settings.dateTime ctx.settings file.at)
            , Link.view [ Link.settings ctx.settings ] (Link.serverFile { url = file.url, fileName = file.filename }) (Words.fact ctx.locale "download")
            ]
        ]


messages : Context -> Detail -> Html Msg
messages ctx detail =
    Layout.stack [ Layout.gap 3 ]
        [ Text.heading (Words.messagesTitle ctx.locale)
        , if List.isEmpty detail.messages then
            EmptyState.view [ EmptyState.title (Words.noMessages ctx.locale), EmptyState.settings ctx.settings ]

          else
            Layout.stack [ Layout.gap 2 ]
                (List.map
                    (\m ->
                        Layout.stack [ Layout.gap 1 ]
                            [ Text.caption (Settings.dateTime ctx.settings m.at ++ " · " ++ String.toUpper m.channel ++ " · " ++ m.recipient)
                            , Text.text m.body
                            ]
                    )
                    detail.messages
                )
        ]


exceptions : Context -> Detail -> Html Msg
exceptions ctx detail =
    if List.isEmpty detail.exceptions then
        EmptyState.view [ EmptyState.title (Words.noExceptions ctx.locale), EmptyState.settings ctx.settings ]

    else
        Timeline.view [ Timeline.settings ctx.settings, Timeline.ariaLabel (Words.exceptionsTitle ctx.locale), Timeline.headingLevel 3, Timeline.ungrouped ]
            (List.map
                (\e ->
                    Timeline.event (String.fromInt e.id) e.openedAt (e.number ++ " · " ++ Words.exceptionKind ctx.locale e.kind ++ " · " ++ Copy.status ctx.locale e.status)
                        |> Timeline.withTone (Ui.exceptionTone e.status)
                        |> Timeline.withDescription e.resolution
                )
                detail.exceptions
            )


history : Context -> Detail -> Html Msg
history ctx detail =
    if List.isEmpty detail.trail then
        EmptyState.view [ EmptyState.title (Words.noHistory ctx.locale), EmptyState.settings ctx.settings ]

    else
        Timeline.view [ Timeline.settings ctx.settings, Timeline.ariaLabel (Words.historyTitle ctx.locale), Timeline.headingLevel 3, Timeline.ungrouped ]
            (List.indexedMap
                (\i t -> Timeline.event (String.fromInt i) t.at t.summary |> Timeline.withAuthor t.userName)
                detail.trail
            )
