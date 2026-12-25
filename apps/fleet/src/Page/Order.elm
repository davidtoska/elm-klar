module Page.Order exposing (Model, Msg, failure, loaded, open, overlays, reload, update, view)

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
import Copy.Driver as DriverWords
import Copy.Failure as Failure
import Copy.OrderForm as FormWords
import Copy.OrderPage as Words
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Klar.TimePicker as TimePicker
import Klar.Toast as Toast
import Notes
import Page.Order.Panels as Panels
import Ui
import Ui.Detail as Detail
import Ui.OrderStates as OrderStates
import Ui.Refused as Refused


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
    , dueOn : DatePicker.State
    , windowFrom : TimePicker.State
    , windowTo : TimePicker.State
    , fields : Dict String String
    , notes : Notes.Model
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
    | DueOnMsg DatePicker.Msg
    | FromMsg TimePicker.Msg
    | ToMsg TimePicker.Msg
    | NotesMsg Notes.Msg
    | Focused


init : String -> Int -> ( Model, Cmd Msg )
init seed id =
    let
        ( notes, ask ) =
            Notes.open id (Notes.init "order" seed)
    in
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
      , dueOn = DatePicker.init "reattempt-day"
      , windowFrom = TimePicker.init "reattempt-from"
      , windowTo = TimePicker.init "reattempt-to"
      , fields = Dict.empty
      , notes = notes
      }
    , Cmd.batch [ load id, Cmd.map NotesMsg ask ]
    )


{-| The message of the page's Refresh button, for Main's own Reload.
-}
reload : Msg
reload =
    Reload


{-| Every visit starts the page afresh, and shows the toast that was waiting for it, if any.
-}
open : Context -> String -> Maybe String -> Int -> ( Model, Cmd Msg )
open ctx seed flash id =
    let
        ( page, cmd ) =
            init seed id
    in
    case flash of
        Just text ->
            announce ctx text page |> Tuple.mapSecond (\toast -> Cmd.batch [ cmd, toast ])

        Nothing ->
            ( page, cmd )


{-| A toast the page shows on arrival: the order form was saved and sent the person here.
-}
announce : Context -> String -> Model -> ( Model, Cmd Msg )
announce ctx text model =
    let
        ( toasts, cmd ) =
            Toast.push [ Toast.tone Theme.Success, Toast.message text, Toast.settings ctx.settings ] model.toasts
    in
    ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )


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

        NotesMsg inner ->
            Notes.failure inner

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
            let
                ( notes, ask ) =
                    Notes.reload model.notes
            in
            ( { model | detail = Remote.refresh model.detail, notes = notes }, Cmd.batch [ load model.id, Cmd.map NotesMsg ask ] )

        NotesMsg inner ->
            Notes.update inner model.notes |> Tuple.mapBoth (\n -> { model | notes = n }) (Cmd.map NotesMsg)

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

                window detail =
                    { model
                        | dueOn = DatePicker.setValue (Date.fromIso (reattemptDay ctx)) model.dueOn
                        , windowFrom = TimePicker.setValue (Just (TimePicker.fromMinutes detail.windowFromMin)) model.windowFrom
                        , windowTo = TimePicker.setValue (Just (TimePicker.fromMinutes detail.windowToMin)) model.windowTo
                    }

                suggested =
                    -- A new attempt opens on the next day with the window the order has.
                    case ( action, Remote.toMaybe model.detail ) of
                        ( Reattempt, Just detail ) ->
                            window detail

                        _ ->
                            model
            in
            ( { suggested | dialog = dialog, pending = Just action, fields = Dict.empty }, Cmd.map DialogMsg cmd )

        Focused ->
            ( model, Cmd.none )

        DueOnMsg inner ->
            DatePicker.update inner model.dueOn |> Tuple.mapBoth (\s -> { model | dueOn = s, fields = Refused.settled DatePicker.value model.dueOn s [ "dueOn" ] model.fields }) (Cmd.map DueOnMsg)

        FromMsg inner ->
            TimePicker.update inner model.windowFrom |> Tuple.mapBoth (\s -> { model | windowFrom = s, fields = Refused.settled TimePicker.value model.windowFrom s [ "windowFromMin", "windowToMin" ] model.fields }) (Cmd.map FromMsg)

        ToMsg inner ->
            TimePicker.update inner model.windowTo |> Tuple.mapBoth (\s -> { model | windowTo = s, fields = Refused.settled TimePicker.value model.windowTo s [ "windowFromMin", "windowToMin" ] model.fields }) (Cmd.map ToMsg)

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
                        -- A refused day or window lands on its picker too (422 with fields).
                        ( { answered | dialog = ConfirmDialog.setFailed (Api.failureProblem problem) answered.dialog, fields = problem.fields }
                        , Refused.focus [ ( "dueOn", "reattempt-day" ), ( "windowFromMin", "reattempt-from" ), ( "windowToMin", "reattempt-to" ) ] Focused problem
                        )

                    else
                        let
                            ( toasts, toastCmd ) =
                                Toast.push [ Toast.tone Theme.Danger, Toast.title (Words.failed ctx.locale), Toast.message (Failure.text ctx.locale problem) ] answered.toasts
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


minutesOf : TimePicker.State -> Int
minutesOf picker =
    TimePicker.value picker |> Maybe.map TimePicker.toMinutes |> Maybe.withDefault 0


{-| The client's own check of the new attempt's window; the depot's hours are the server's.
-}
windowProblem : Context -> Model -> Maybe String
windowProblem ctx model =
    case ( TimePicker.value model.windowFrom, TimePicker.value model.windowTo ) of
        ( Just _, Just _ ) ->
            if minutesOf model.windowTo - minutesOf model.windowFrom < 30 then
                Just (Words.windowTooShort ctx.locale)

            else
                Nothing

        _ ->
            Nothing


reattemptReady : Context -> Model -> Bool
reattemptReady ctx model =
    DatePicker.value model.dueOn /= Nothing && TimePicker.value model.windowFrom /= Nothing && TimePicker.value model.windowTo /= Nothing && windowProblem ctx model == Nothing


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
                                    [ ( "dueOn", E.string (DatePicker.value model.dueOn |> Maybe.map Date.toIso |> Maybe.withDefault "") )
                                    , ( "windowFromMin", E.int (minutesOf model.windowFrom) )
                                    , ( "windowToMin", E.int (minutesOf model.windowTo) )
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
                    [ ConfirmDialog.message (Words.reattemptMessage ctx.locale number)
                    , ConfirmDialog.body [ reattemptFields ctx model ]
                    , ConfirmDialog.consequences (Remote.toMaybe model.detail |> Maybe.map (\d -> Words.reattemptConsequences ctx.locale { made = d.attemptsMade, max = d.maxAttempts, partial = restLeft d }) |> Maybe.withDefault [])
                    , ConfirmDialog.confirmLabel (Words.reattemptLabel ctx.locale)
                    , ConfirmDialog.confirmDisabled (not (reattemptReady ctx model))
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


{-| The day and window of a new attempt, suggested from the order and changeable. A field the
server refused carries its message.
-}
reattemptFields : Context -> Model -> Html Msg
reattemptFields ctx model =
    let
        serverError field =
            Dict.get field model.fields

        today =
            Date.fromPosix (Settings.zone ctx.settings) ctx.now

        timeAttrs field label extra =
            [ TimePicker.label label
            , TimePicker.required
            , TimePicker.step 15
            , TimePicker.settings ctx.settings
            , TimePicker.errorMaybe (serverError field |> orElse extra)
            ]
    in
    Layout.stack [ Layout.gap 3 ]
        [ DatePicker.view DueOnMsg
            [ DatePicker.label (Words.reattemptDate ctx.locale)
            , DatePicker.required
            , DatePicker.min today
            , DatePicker.settings ctx.settings
            , DatePicker.errorMaybe (serverError "dueOn")
            ]
            model.dueOn
        , Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignStart ]
            [ TimePicker.view FromMsg (timeAttrs "windowFromMin" (Words.windowFrom ctx.locale) Nothing) model.windowFrom
            , TimePicker.view ToMsg (timeAttrs "windowToMin" (Words.windowTo ctx.locale) (windowProblem ctx model)) model.windowTo
            ]
        ]


orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback first =
    case first of
        Just _ ->
            first

        Nothing ->
            fallback


{-| Part of the order was delivered and nothing is decided about the rest.
-}
restLeft : Detail -> Bool
restLeft detail =
    detail.status == "out" && Maybe.map .status detail.stop == Just "partial"


{-| Where the page was opened from: a driver has a route and no list of orders.
-}
backOf : Context -> { href : String, label : String }
backOf ctx =
    if ctx.role == "driver" then
        { href = "/my-route", label = DriverWords.myRoute ctx.locale }

    else
        { href = "/orders", label = Words.back ctx.locale }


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
                { back = backOf ctx
                , title = detail.number
                , badges =
                    [ Badge.status (Ui.orderTone detail.status) (Copy.status ctx.locale detail.status)
                    , Badge.status (Ui.priorityTone detail.priority) (Copy.priority ctx.locale detail.priority)
                    ]
                , actions = actions ctx can detail
                }
                ((if can "order.write" && not (Context.mayChange detail.depotId ctx) then
                    [ Ui.otherDepot ctx detail.depotName ]

                  else
                    []
                 )
                    ++ tabsView ctx (can "note.write" && Context.mayChange detail.depotId ctx) model detail
                )

        Nothing ->
            Detail.frame
                { back = backOf ctx, title = Copy.orders ctx.locale, badges = [], actions = [] }
                (RemoteView.view [ RemoteView.id "order-detail", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ] model.detail (\_ -> []))


actions : Context -> (String -> Bool) -> Detail -> List (Html Msg)
actions ctx can detail =
    let
        settings =
            ctx.settings

        button attrs label =
            Button.view (Button.settings settings :: attrs) label

        mine =
            Context.mayChange detail.depotId ctx

        write =
            mine && can "order.write"

        when condition item =
            if condition then
                [ item ]

            else
                []
    in
    List.concat
        [ when (write && List.member detail.status [ "new", "on_hold", "planned" ])
            (button
                [ Button.secondary
                , Button.id "order-edit"
                , Button.icon Icon.edit
                , Button.href (Link.internal ("/orders/" ++ String.fromInt detail.id ++ "/edit"))
                ]
                (FormWords.edit ctx.locale)
            )
        , when write
            (button
                [ Button.secondary
                , Button.id "order-duplicate"
                , Button.icon Icon.copy
                , Button.href (Link.internal ("/orders/" ++ String.fromInt detail.id ++ "/duplicate"))
                ]
                (FormWords.duplicate ctx.locale)
            )
        , when (write && (detail.status == "new" || detail.status == "planned"))
            (button [ Button.secondary, Button.id "order-hold", Button.icon Icon.pause, Button.onClick (Run Hold) ] (Words.hold ctx.locale))
        , when (write && detail.status == "on_hold")
            (button [ Button.secondary, Button.id "order-release", Button.icon Icon.play, Button.onClick (Run Release) ] (Words.release ctx.locale))
        , when (write && (detail.status == "failed" || restLeft detail))
            (button [ Button.secondary, Button.id "order-reattempt", Button.icon Icon.refresh, Button.onClick (Ask Reattempt) ] (Words.newAttempt ctx.locale))
        , when (mine && can "order.cancel" && List.member detail.status [ "new", "planned", "on_hold", "failed" ])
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


tabsView : Context -> Bool -> Model -> Detail -> List (Html Msg)
tabsView ctx canNote model detail =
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
    [ Tabs.view TabsMsg
        [ Tabs.ariaLabel (Copy.orders locale ++ " " ++ detail.number)
        , Tabs.settings ctx.settings
        , Tabs.tabs
            [ panel Overview (Layout.stack [ Layout.gap 6 ] [ Panels.overview ctx detail, OrderStates.view ctx detail.status, Notes.view ctx canNote model.notes |> Html.map NotesMsg ])
            , panel Tracking (Panels.tracking ctx detail) |> count (List.length detail.tracking)
            , panel Attempts (Panels.attempts ctx AttemptsMsg model.attempts detail) |> count (List.length detail.attemptList)
            , panel Proof (Panels.proof ctx detail) |> count (List.length detail.files)
            , panel Messages (Panels.messages ctx detail) |> count (List.length detail.messages)
            , panel Exceptions (Panels.exceptions ctx detail) |> count (List.length detail.exceptions)
            , panel History (Panels.history ctx detail)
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
