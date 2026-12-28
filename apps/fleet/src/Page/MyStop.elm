module Page.MyStop exposing (Model, Msg, arriveHere, dirty, failure, hold, init, overlays, recorded, stop, subscriptions, sync, unsent, update, view)

{-| One stop on the driver's run sheet (plan screen 27): arrive, then the outcome with what the
order asks for: a photo and the recipient's name, the cash, the four-digit code the recipient
reads out. Built for 390 px, large controls, one stop to a screen. A wrong code is refused on its
own field and the stop stays arrived.
-}

import Api
import Api.Driver as Driver exposing (Outcome(..), Stop)
import Api.Orders as Orders
import Context exposing (Context)
import Copy.Driver as Words
import Copy.Failure as Failure
import Dict exposing (Dict)
import File exposing (File)
import Html exposing (Html)
import Http
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.PinInput as PinInput
import Klar.Radio as Radio
import Klar.Remote as Remote
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.UploadQueue as UploadQueue
import Outbox
import Page.MyRoute as MyRoute
import Page.MyStop.Counted as Counted
import Page.MyStop.Done as Done
import Page.MyStop.Late as Late
import Page.MyStop.Proof as Proof
import Page.MyStop.Refusal as Refusal
import Page.MyStop.Uploads as Uploads exposing (Phase(..), toUpload, tracker)
import Task
import Transport
import Ui
import Ui.Refused as Refused


{-| A recording that was sent and is not accepted: the action, the body and the key it was sent with. The
key belongs to the recording, which may go on in the outbox when this page is gone.
-}
type alias Recording =
    { action : String, key : String, body : String }


type alias Model =
    { stop : Stop
    , keys : KlarApi.Keys
    , outcome : Outcome
    , reason : Maybe String
    , lateReason : Maybe String
    , parcels : NumberInput.State
    , recipient : String
    , note : String
    , cash : MoneyInput.State
    , pin : PinInput.State
    , queue : UploadQueue.State
    , uploads : List Uploads.Entry
    , nextId : Int

    -- the question about files that are not stored when the driver records the stop
    , ask : ConfirmDialog.State
    , busy : Bool
    , problem : Maybe Remote.Problem
    , fields : Dict String String
    , attempt : Maybe Recording
    , done : Bool
    , held : Bool
    }


type Msg
    = NoOp
    | Arrive
    | Arrived (Result Remote.Problem Stop)
    | Pick Outcome
    | PickReason String
    | PickLate String
    | Recipient String
    | Note String
    | ParcelsMsg NumberInput.Msg
    | CashMsg MoneyInput.Msg
    | PinMsg PinInput.Msg
    | QueueMsg UploadQueue.Msg
    | Add (List File)
    | Start Int
    | Progress Int Int Http.Progress
    | Uploaded Int Int (Result Remote.Problem Orders.File)
    | Cancel Int
    | Remove Int
    | DeleteFile Int
    | FileDeleted Int (KlarApi.Reply ())
    | Submit
    | AskMsg ConfirmDialog.Msg
    | WithoutFiles
    | Recorded (Result Remote.Problem Stop)


init : String -> Stop -> Model
init seed s =
    { stop = s
    , keys = KlarApi.keys (seed ++ "-stop")
    , outcome = Delivered
    , reason = Nothing
    , lateReason = Nothing
    , parcels = NumberInput.init "stop-parcels"
    , recipient = s.recipient
    , note = ""
    , cash = MoneyInput.init "stop-cash" Money.nok
    , pin = PinInput.init "stop-code" |> PinInput.setLength 4
    , queue = UploadQueue.init "stop-files"
    , uploads = []
    , nextId = 1
    , ask = ConfirmDialog.init "stop-unstored"
    , busy = False
    , problem = Nothing
    , fields = Dict.empty
    , attempt = Nothing
    , done = False
    , held = False
    }


{-| The arrival of this stop waits for the network, so its outcome must wait behind it.
-}
hold : Model -> Model
hold model =
    { model | held = True }


{-| The stop as the server has it, after a waiting recording was sent.
-}
sync : Stop -> Model -> Model
sync s model =
    if s.id == model.stop.id then
        { model | stop = s, held = False }

    else
        model


{-| What a recording that met no network needs to be sent later: the action and the body with the
key of the first try. `model` is the page as it was when the answer came.
-}
unsent : Msg -> Model -> Maybe Recording
unsent msg model =
    let
        keep f =
            if List.member (Remote.kind f) [ Remote.network, Remote.timeout ] then
                model.attempt

            else
                Nothing
    in
    case msg of
        Arrived (Err f) ->
            keep f

        Recorded (Err f) ->
            keep f

        _ ->
            Nothing


{-| The driver goes on as arrived although the server has not heard of it.
-}
arriveHere : Context -> Model -> ( Model, Cmd Msg )
arriveHere ctx model =
    let
        s =
            model.stop
    in
    update ctx (Arrived (Ok { s | status = "arrived", version = s.version + 1 })) (hold model)


stop : Model -> Stop
stop model =
    model.stop


{-| Something of the result is filled in and not recorded. The files of the stop are already on the
server; one that is still in the queue is not.
-}
dirty : Model -> Bool
dirty model =
    not (List.isEmpty model.uploads)
        || (model.stop.status == "arrived" && not model.done && filledIn model)


filledIn : Model -> Bool
filledIn model =
    (model.outcome /= Delivered)
        || (model.lateReason /= Nothing)
        || (model.recipient /= model.stop.recipient)
        || (model.note /= "")
        || (NumberInput.value model.parcels /= Nothing || NumberInput.text model.parcels /= "")
        || (MoneyInput.text Locale.en model.cash /= "")
        || (PinInput.value model.pin /= Nothing)


{-| The stop the server answered a recording with, for Main to leave the page.
-}
recorded : Msg -> Maybe Stop
recorded msg =
    case msg of
        Recorded (Ok s) ->
            Just s

        _ ->
            Nothing


failure : Msg -> Maybe Remote.Problem
failure msg =
    case msg of
        Arrived (Err f) ->
            Just f

        Recorded (Err f) ->
            Just f

        FileDeleted _ reply ->
            Ui.errorOf (KlarApi.result reply)

        Uploaded _ _ (Err f) ->
            Just f

        _ ->
            Nothing


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch (List.map (\e -> Http.track (tracker e.id) (Progress e.id e.ticket)) model.uploads)



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        Arrive ->
            write model "arrive" (E.object [ ( "version", E.int model.stop.version ) ]) Arrived

        Arrived (Ok s) ->
            ( { model | stop = s, busy = False, problem = Nothing, attempt = Nothing }, Klar.focus "stop-recipient" NoOp )

        Arrived (Err f) ->
            ( answered f model, Klar.focus "stop-problem" NoOp )

        Pick outcome ->
            ( { model | outcome = outcome, reason = Nothing, fields = Dict.empty, problem = Nothing }, Cmd.none )

        PickReason reason ->
            ( { model | reason = Just reason, fields = Dict.remove "reason" model.fields }, Cmd.none )

        PickLate reason ->
            ( { model | lateReason = Just reason }, Cmd.none )

        Recipient text ->
            ( { model | recipient = text }, Cmd.none )

        Note text ->
            ( { model | note = text, fields = Dict.remove "note" model.fields }, Cmd.none )

        ParcelsMsg inner ->
            let
                ( parcels, cmd ) =
                    NumberInput.update inner model.parcels
            in
            ( { model | parcels = parcels, fields = Refused.settled NumberInput.value model.parcels parcels [ "parcelsDone" ] model.fields }, Cmd.map ParcelsMsg cmd )

        CashMsg inner ->
            let
                ( cash, cmd ) =
                    MoneyInput.update inner model.cash
            in
            ( { model | cash = cash, fields = Refused.settled MoneyInput.value model.cash cash [ "codCollectedMinor" ] model.fields }, Cmd.map CashMsg cmd )

        PinMsg inner ->
            let
                ( pin, cmd ) =
                    PinInput.update inner model.pin
            in
            ( { model | pin = pin, fields = Refused.settled PinInput.value model.pin pin [ "deliveryCode" ] model.fields }, Cmd.map PinMsg cmd )

        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    UploadQueue.update inner model.queue
            in
            ( { model | queue = queue }, Cmd.map QueueMsg cmd )

        Add files ->
            let
                ( keys, entries ) =
                    Uploads.fromFiles model.nextId files model.keys

                added =
                    { model | keys = keys, uploads = model.uploads ++ entries, nextId = model.nextId + List.length files, queue = UploadQueue.clear model.queue }
            in
            List.foldl (\entry ( m, cmds ) -> startUpload ctx entry.id m |> Tuple.mapSecond (\c -> c :: cmds)) ( added, [] ) entries
                |> Tuple.mapSecond (\cmds -> Cmd.batch (Klar.focus "stop-files-choose" NoOp :: cmds))

        Start id ->
            startUpload ctx id model

        Progress id ticket (Http.Sending s) ->
            ( mapCurrent id ticket (\e -> { e | phase = Sending s.sent }) model, Cmd.none )

        Progress _ _ _ ->
            ( model, Cmd.none )

        Uploaded id ticket (Ok file) ->
            if List.any (\e -> e.id == id && e.ticket == ticket) model.uploads then
                let
                    s =
                        model.stop

                    stored =
                        { model | uploads = List.filter (\e -> e.id /= id) model.uploads, stop = { s | files = s.files ++ [ file ] } }
                in
                recordWhenStored stored

            else
                ( model, Cmd.none )

        Uploaded id ticket (Err f) ->
            mapCurrent id ticket (\e -> { e | phase = Broken f }) model |> recordWhenStored

        Cancel id ->
            ( mapEntry id Uploads.cancel model
            , Cmd.batch [ Http.cancel (tracker id), Klar.focus "stop-files" NoOp ]
            )

        Remove id ->
            ( { model | uploads = List.filter (\e -> e.id /= id) model.uploads }
            , Cmd.batch [ Http.cancel (tracker id), UploadQueue.focusNext model.queue Ids.int (List.map toUpload model.uploads) id NoOp ]
            )

        DeleteFile id ->
            Api.write ctx.locale { method = "DELETE", url = "/api/files/" ++ String.fromInt id, body = Nothing } (D.succeed ()) (FileDeleted id) model.keys
                |> Tuple.mapFirst (\keys -> { model | keys = keys })

        FileDeleted id reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok () ) ->
                    let
                        s =
                            model.stop
                    in
                    ( { model | keys = keys, stop = { s | files = List.filter (\f -> f.id /= id) s.files } }, Klar.focus "stop-files" NoOp )

                ( keys, Err f ) ->
                    ( { model | keys = keys, problem = Just f }, Cmd.none )

        Submit ->
            if model.busy then
                ( model, Cmd.none )

            else if Counted.asksCount model && NumberInput.value model.parcels == Nothing then
                -- said here and not by the server, which a driver without a network does not reach
                ( { model | problem = Nothing, fields = Dict.singleton "parcelsDone" (Words.word ctx.locale "countMissing") }, Klar.focus "stop-parcels" NoOp )

            else if not (List.isEmpty (unstored model)) then
                ConfirmDialog.open "record-stop" model.ask |> Tuple.mapBoth (\d -> { model | ask = d }) (Cmd.map AskMsg)

            else
                record model

        AskMsg inner ->
            ConfirmDialog.update inner model.ask |> Tuple.mapBoth (\d -> { model | ask = d }) (Cmd.map AskMsg)

        WithoutFiles ->
            let
                ( uploads, stopSending ) =
                    Uploads.dropUnstored model.uploads

                ( next, cmd ) =
                    closeAsk { model | uploads = uploads } |> andRecord
            in
            ( next, Cmd.batch [ stopSending, cmd ] )

        Recorded (Ok s) ->
            ( { model | stop = s, busy = False, done = True, problem = Nothing, attempt = Nothing, fields = Dict.empty }, Cmd.none )

        Recorded (Err f) ->
            let
                fields =
                    KlarApi.fields f

                refused =
                    Dict.member "deliveryCode" fields

                next =
                    answered f model
            in
            ( { next
                | problem =
                    if Dict.isEmpty fields then
                        Just f

                    else
                        Nothing
                , fields = fields
                , pin =
                    if refused then
                        PinInput.clear model.pin

                    else
                        model.pin
              }
            , Klar.focus (Refusal.fieldId f) NoOp
            )


{-| The files the driver chose that the server does not have.
-}
unstored : Model -> List Uploads.Unstored
unstored model =
    List.map (\e -> { phase = e.phase, name = File.name e.file }) model.uploads |> Uploads.unstored


closeAsk : Model -> ( Model, Cmd Msg )
closeAsk model =
    ConfirmDialog.close model.ask |> Tuple.mapBoth (\d -> { model | ask = d }) (Cmd.map AskMsg)


{-| The driver pressed Deliver while a file was on its way, and the question is open: the last one stored is what
the recording waited for.
-}
recordWhenStored : Model -> ( Model, Cmd Msg )
recordWhenStored model =
    if ConfirmDialog.isOpen model.ask && List.isEmpty (unstored model) then
        closeAsk model |> andRecord

    else
        ( model, Cmd.none )


record : Model -> ( Model, Cmd Msg )
record model =
    write model "complete" (Counted.body model) Recorded


andRecord : ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
andRecord ( model, cmd ) =
    record model |> Tuple.mapSecond (\send -> Cmd.batch [ cmd, send ])


{-| A recording that failed keeps its key, as `KlarApi.settle` has it, unless the key can never succeed.
-}
answered : Remote.Problem -> Model -> Model
answered f model =
    { model
        | busy = False
        , problem = Just f
        , attempt =
            if List.member (KlarApi.code f) [ "alreadyDone", "idempotencyKeyReused" ] then
                Nothing

            else
                model.attempt
    }


{-| One recording on the stop with a key of its own; the same one again reuses the key.
-}
write : Model -> String -> E.Value -> (Result Remote.Problem Stop -> Msg) -> ( Model, Cmd Msg )
write model action payload toMsg =
    let
        body =
            E.encode 0 payload

        fresh =
            KlarApi.newKey model.keys |> Tuple.mapSecond (\key -> { action = action, key = key, body = body })

        ( keys, recording ) =
            case model.attempt of
                Just before ->
                    if before.action == action && before.body == body then
                        ( model.keys, before )

                    else
                        fresh

                Nothing ->
                    fresh
    in
    ( { model | busy = True, problem = Nothing, keys = keys, attempt = Just recording }
    , if model.held then
        Task.perform toMsg (Task.succeed (Err (Remote.problem Remote.network)))

      else
        Transport.sendPlain (Outbox.request { stopId = model.stop.id, action = action, key = recording.key, payload = payload }) toMsg
    )


startUpload : Context -> Int -> Model -> ( Model, Cmd Msg )
startUpload ctx id model =
    case List.filter (\e -> e.id == id) model.uploads of
        entry :: _ ->
            let
                ticket =
                    entry.ticket + 1
            in
            ( mapEntry id (\e -> { e | ticket = ticket, phase = Sending 0 }) model
            , Transport.upload ctx.locale { url = "/api/stops/" ++ String.fromInt model.stop.id ++ "/files", key = entry.key, tracker = tracker id, file = entry.file } Orders.fileDecoder (Uploaded id ticket)
            )

        [] ->
            ( model, Cmd.none )


mapEntry : Int -> (Uploads.Entry -> Uploads.Entry) -> Model -> Model
mapEntry id change model =
    { model | uploads = Uploads.map id change model.uploads }


mapCurrent : Int -> Int -> (Uploads.Entry -> Uploads.Entry) -> Model -> Model
mapCurrent id ticket change model =
    { model | uploads = Uploads.mapCurrent id ticket change model.uploads }



-- VIEW


view : Context -> Bool -> Model -> Html Msg
view ctx routeOut model =
    let
        s =
            model.stop
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view
            [ PageHeader.title (Words.stopTitle ctx.locale s.seq)
            , PageHeader.backLink { href = "/my-route", label = Words.word ctx.locale "back" }
            , PageHeader.badges [ Badge.status (MyRoute.stopTone s.status) (statusText ctx s) ]
            ]
            :: Card.view [ Card.headingLevel 2, Card.title s.customer, Card.id "stop-facts" ] (MyRoute.facts ctx s)
            :: List.concat
                [ if routeOut then
                    []

                  else
                    [ Alert.view [ Alert.tone Theme.Info, Alert.settings ctx.settings ] (Words.word ctx.locale "needsRoute") ]
                , problemAlert ctx model
                , case s.status of
                    "pending" ->
                        [ proofCard ctx model
                        , Button.view
                            [ Button.primary, Button.large, Button.block, Button.id "arrive", Button.loading model.busy, Button.disabled (not routeOut), Button.onClick Arrive, Button.settings ctx.settings ]
                            (Words.word ctx.locale "arrive")
                        ]

                    "arrived" ->
                        [ proofCard ctx model, recordCard ctx model ]

                    _ ->
                        [ Done.view ctx s ]
                ]
        )


statusText : Context -> Stop -> String
statusText ctx s =
    case s.status of
        "pending" ->
            Words.word ctx.locale "pending"

        "arrived" ->
            Words.word ctx.locale "arrivedStatus"

        other ->
            Words.outcome ctx.locale s.service other


problemAlert : Context -> Model -> List (Html msg)
problemAlert ctx model =
    case model.problem of
        Just f ->
            [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.id "stop-problem", Alert.settings ctx.settings ] (Failure.text ctx.locale f) ]

        Nothing ->
            [ Html.text "" ]


fieldError : String -> Model -> Maybe String
fieldError name model =
    Dict.get name model.fields


proofCard : Context -> Model -> Html Msg
proofCard ctx model =
    Proof.card ctx
        { toMsg = QueueMsg, onAdd = Add, onStart = Start, onCancel = Cancel, onRemove = Remove, onDelete = DeleteFile }
        { files = model.stop.files, uploads = model.uploads, queue = model.queue }


{-| The question before a recording that would leave a photo behind.
-}
overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    [ Proof.question ctx { toMsg = AskMsg, onRecord = WithoutFiles } (unstored model) model.ask ]


recordCard : Context -> Model -> Html Msg
recordCard ctx model =
    let
        s =
            model.stop

        word =
            Words.serviceWord ctx.locale s.service

        outcomes =
            Radio.view
                [ Radio.options
                    (List.concat
                        [ [ Radio.option Delivered (Words.outcome ctx.locale s.service "delivered") ]
                        , -- at a pickup the driver counts what there is, so a part of it is no result of its own
                          if s.parcels > 1 && s.service /= "pickup" then
                            [ Radio.option Partial (Words.outcome ctx.locale s.service "partial") ]

                          else
                            []
                        , [ Radio.option Failed (Words.outcome ctx.locale s.service "failed") ]
                        ]
                    )
                , Radio.selected (Just model.outcome)
                , Radio.onChange Pick
                , Radio.label (Words.word ctx.locale "result")
                , Radio.id "stop-outcome"
                , Radio.size Theme.Large
                ]

        reasonRadio reasons =
            Radio.view
                [ Radio.options
                    (List.map
                        (\r ->
                            Radio.option r
                                (if r == "refused" then
                                    word r

                                 else
                                    Words.failureReason ctx.locale r
                                )
                        )
                        reasons
                    )
                , Radio.selected model.reason
                , Radio.onChange PickReason
                , Radio.label (Words.word ctx.locale "reason")
                , Radio.id "stop-reason"
                , Radio.required
                , Radio.errorMaybe (fieldError "reason" model)
                ]

        recipient =
            TextInput.view
                [ TextInput.label (word "recipient")
                , TextInput.value model.recipient
                , TextInput.onInput Recipient
                , TextInput.id "stop-recipient"
                , TextInput.size Theme.Large
                , TextInput.settings ctx.settings
                ]

        pin =
            PinInput.view PinMsg
                [ PinInput.label (word "pin")
                , PinInput.hint (word "pinHint")
                , PinInput.errorMaybe (fieldError "deliveryCode" model)
                , PinInput.size Theme.Large
                , PinInput.required
                , PinInput.settings ctx.settings
                ]
                model.pin

        late =
            if model.outcome == Failed then
                []

            else
                Late.view ctx { chosen = model.lateReason, onPick = PickLate, error = fieldError "lateReason" model } s

        cash attributes =
            if s.codMinor > 0 then
                [ MoneyInput.view CashMsg
                    ([ MoneyInput.label (Words.word ctx.locale "cashCollected")
                     , MoneyInput.errorMaybe (fieldError "codCollectedMinor" model)
                     , MoneyInput.size Theme.Large
                     , MoneyInput.settings ctx.settings
                     ]
                        ++ attributes
                    )
                    model.cash
                ]

            else
                []

        parcels most =
            NumberInput.view ParcelsMsg
                [ NumberInput.label (word "parcelsDone")
                , NumberInput.min 1
                , NumberInput.max (toFloat most)
                , NumberInput.decimals 0
                , NumberInput.errorMaybe (fieldError "parcelsDone" model)
                , NumberInput.size Theme.Large
                , NumberInput.required
                , NumberInput.settings ctx.settings
                ]
                model.parcels

        fieldsFor =
            case model.outcome of
                Delivered ->
                    List.concat
                        [ if s.service == "pickup" then
                            [ parcels s.parcels ]

                          else
                            []
                        , [ recipient ]
                        , cash [ MoneyInput.required ]
                        , if s.codeRequired then
                            [ pin ]

                          else
                            []
                        ]

                Partial ->
                    List.concat
                        [ [ parcels (max 1 (s.parcels - 1))
                          , reasonRadio [ "damaged", "refused" ]
                          , recipient
                          ]
                        , cash [ MoneyInput.hint (Words.word ctx.locale "cashPartialHint") ]
                        , if s.codeRequired then
                            [ pin ]

                          else
                            []
                        ]

                Failed ->
                    [ reasonRadio [ "nobodyHome", "refused", "wrongAddress", "damaged", "noAccess", "other" ]
                    , TextArea.view
                        [ TextArea.label (Words.word ctx.locale "note")
                        , TextArea.value model.note
                        , TextArea.onInput Note
                        , TextArea.id "stop-note"
                        , TextArea.rows 3
                        , TextArea.errorMaybe (fieldError "note" model)
                        , TextArea.settings ctx.settings
                        ]
                    ]

        blocked =
            -- a button that is busy says so itself and keeps the focus
            model.outcome /= Failed && s.codeRequired && not (PinInput.isComplete model.pin)
    in
    Card.view [ Card.title (Words.word ctx.locale "result"), Card.headingLevel 2, Card.id "stop-record" ]
        [ Layout.stack [ Layout.gap 4 ]
            (outcomes
                :: fieldsFor
                ++ late
                ++ [ Button.view
                        [ Button.primary
                        , Button.large
                        , Button.block
                        , Button.id "record-stop"
                        , Button.loading model.busy
                        , Button.disabled blocked
                        , Button.onClick Submit
                        , Button.settings ctx.settings
                        ]
                        (if model.outcome == Delivered then
                            word "recordDelivery"

                         else
                            Words.word ctx.locale "record"
                        )
                   ]
            )
        ]
