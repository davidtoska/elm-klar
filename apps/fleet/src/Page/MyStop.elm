module Page.MyStop exposing (Model, Msg, arriveHere, dirty, failure, hold, init, recorded, stop, subscriptions, sync, unsent, update, view)

{-| One stop on the driver's run sheet (plan screen 27): arrive, then the outcome with what the
order asks for: a photo and the recipient's name, the cash, the four-digit code the recipient
reads out. Built for 390 px, large controls, one stop to a screen. A wrong code is refused on its
own field and the stop stays arrived.
-}

import Api exposing (Failure)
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
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.PinInput as PinInput
import Klar.Radio as Radio
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.UploadQueue as UploadQueue
import Page.MyRoute as MyRoute
import Page.MyStop.Done as Done
import Page.MyStop.Uploads as Uploads exposing (toUpload, tracker)
import Task
import Time
import Ui


type alias Model =
    { stop : Stop
    , seed : String
    , counter : Int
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
    , busy : Bool
    , problem : Maybe Failure
    , fields : Dict String String
    , attempt : Ui.Attempt
    , done : Bool
    , held : Bool
    }


type Msg
    = NoOp
    | Arrive
    | Arrived (Result Failure Stop)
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
    | Uploaded Int Int (Result Failure Orders.File)
    | Cancel Int
    | Remove Int
    | DeleteFile Int
    | FileDeleted Int (Result Failure ())
    | Submit
    | Recorded (Result Failure Stop)


init : String -> Stop -> Model
init seed s =
    { stop = s
    , seed = seed
    , counter = 0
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
unsent : Msg -> Model -> Maybe { action : String, key : String, body : String }
unsent msg model =
    let
        keep action f =
            if f.status == 0 then
                Maybe.map (\a -> { action = action, key = a.key, body = a.body }) model.attempt

            else
                Nothing
    in
    case msg of
        Arrived (Err f) ->
            keep "arrive" f

        Recorded (Err f) ->
            keep "complete" f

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


{-| Where a refusal is put right: the first field it names, or the message above the form.
-}
refusedAt : Failure -> String
refusedAt f =
    [ ( "parcelsDone", "stop-parcels" ), ( "reason", "stop-reason" ), ( "note", "stop-note" ), ( "codCollectedMinor", "stop-cash" ), ( "lateReason", "stop-late" ), ( "deliveryCode", "stop-code" ) ]
        |> List.filter (\( name, _ ) -> Dict.member name f.fields)
        |> List.head
        |> Maybe.map Tuple.second
        |> Maybe.withDefault "stop-problem"


{-| The stop the server answered a recording with, for Main to leave the page.
-}
recorded : Msg -> Maybe Stop
recorded msg =
    case msg of
        Recorded (Ok s) ->
            Just s

        _ ->
            Nothing


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Arrived (Err f) ->
            Just f

        Recorded (Err f) ->
            Just f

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
            ( { model | parcels = parcels, fields = Dict.remove "parcelsDone" model.fields }, Cmd.map ParcelsMsg cmd )

        CashMsg inner ->
            let
                ( cash, cmd ) =
                    MoneyInput.update inner model.cash
            in
            ( { model | cash = cash, fields = Dict.remove "codCollectedMinor" model.fields }, Cmd.map CashMsg cmd )

        PinMsg inner ->
            let
                ( pin, cmd ) =
                    PinInput.update inner model.pin
            in
            ( { model | pin = pin, fields = Dict.remove "deliveryCode" model.fields }, Cmd.map PinMsg cmd )

        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    UploadQueue.update inner model.queue
            in
            ( { model | queue = queue }, Cmd.map QueueMsg cmd )

        Add files ->
            let
                entries =
                    Uploads.fromFiles model.nextId files

                added =
                    { model | uploads = model.uploads ++ entries, nextId = model.nextId + List.length files, queue = UploadQueue.clear model.queue }
            in
            List.foldl (\entry ( m, cmds ) -> startUpload entry.id m |> Tuple.mapSecond (\c -> c :: cmds)) ( added, [] ) entries
                |> Tuple.mapSecond (\cmds -> Cmd.batch (Klar.focus "stop-files-choose" NoOp :: cmds))

        Start id ->
            startUpload id model

        Progress id ticket (Http.Sending s) ->
            ( mapCurrent id ticket (\e -> { e | status = UploadQueue.transferring { sent = s.sent, total = Just s.size } }) model, Cmd.none )

        Progress _ _ _ ->
            ( model, Cmd.none )

        Uploaded id ticket (Ok file) ->
            if List.any (\e -> e.id == id && e.ticket == ticket) model.uploads then
                let
                    s =
                        model.stop
                in
                ( { model | uploads = List.filter (\e -> e.id /= id) model.uploads, stop = { s | files = s.files ++ [ file ] } }, Cmd.none )

            else
                ( model, Cmd.none )

        Uploaded id ticket (Err f) ->
            ( mapCurrent id ticket (\e -> { e | status = UploadQueue.failed (Api.failureProblem f) }) model, Cmd.none )

        Cancel id ->
            ( mapEntry id (\e -> { e | status = UploadQueue.cancelled, ticket = e.ticket + 1 }) model
            , Cmd.batch [ Http.cancel (tracker id), Klar.focus "stop-files" NoOp ]
            )

        Remove id ->
            ( { model | uploads = List.filter (\e -> e.id /= id) model.uploads }
            , Cmd.batch [ Http.cancel (tracker id), UploadQueue.focusNext model.queue Ids.int (List.map toUpload model.uploads) id NoOp ]
            )

        DeleteFile id ->
            ( model, Api.send "DELETE" ("/api/files/" ++ String.fromInt id) (Just (model.seed ++ "-del-" ++ String.fromInt id)) Nothing (D.succeed ()) (FileDeleted id) )

        FileDeleted id (Ok _) ->
            let
                s =
                    model.stop
            in
            ( { model | stop = { s | files = List.filter (\f -> f.id /= id) s.files } }, Klar.focus "stop-files" NoOp )

        FileDeleted _ (Err f) ->
            ( { model | problem = Just f }, Cmd.none )

        Submit ->
            if model.busy then
                ( model, Cmd.none )

            else
                write model "complete" (body ctx model) Recorded

        Recorded (Ok s) ->
            ( { model | stop = s, busy = False, done = True, problem = Nothing, attempt = Nothing, fields = Dict.empty }, Cmd.none )

        Recorded (Err f) ->
            let
                refused =
                    Dict.member "deliveryCode" f.fields
            in
            ( { model
                | busy = False
                , attempt = Ui.attemptAnswered (Just f) model.attempt
                , problem =
                    if f.status == 422 && not (Dict.isEmpty f.fields) then
                        Nothing

                    else
                        Just f
                , fields = f.fields
                , pin =
                    if refused then
                        PinInput.clear model.pin

                    else
                        model.pin
              }
            , Klar.focus (refusedAt f) NoOp
            )


answered : Failure -> Model -> Model
answered f model =
    { model | busy = False, problem = Just f, attempt = Ui.attemptAnswered (Just f) model.attempt }


{-| One write on the stop with its Idempotency-Key; the same body again reuses the key.
-}
write : Model -> String -> E.Value -> (Result Failure Stop -> Msg) -> ( Model, Cmd Msg )
write model action payload toMsg =
    let
        ( key, attempt ) =
            Ui.attemptKey (model.seed ++ "-" ++ action ++ "-" ++ String.fromInt model.counter) model.attempt (E.encode 0 payload)
    in
    ( { model | busy = True, problem = Nothing, counter = model.counter + 1, attempt = attempt }
    , if model.held then
        Task.perform toMsg (Task.succeed (Err { status = 0, code = "network", message = "", fields = Dict.empty }))

      else
        Api.send "POST" ("/api/stops/" ++ String.fromInt model.stop.id ++ "/" ++ action) (Just key) (Just payload) Driver.stopDecoder toMsg
    )


body : Context -> Model -> E.Value
body ctx model =
    let
        maybe name encode value =
            case value of
                Just v ->
                    [ ( name, encode v ) ]

                Nothing ->
                    []

        delivering =
            model.outcome /= Failed
    in
    E.object
        (List.concat
            [ [ ( "version", E.int model.stop.version ), ( "outcome", E.string (Driver.outcomeName model.outcome) ) ]
            , maybe "reason" E.string model.reason
            , maybe "lateReason" E.string model.lateReason
            , if model.outcome == Partial then
                maybe "parcelsDone" E.int (NumberInput.value model.parcels |> Maybe.map round)

              else
                []
            , if delivering then
                [ ( "recipient", E.string (String.trim model.recipient) ) ]

              else
                []
            , if delivering && model.stop.codMinor > 0 then
                maybe "codCollectedMinor" E.int (MoneyInput.value model.cash |> Maybe.map Money.toMinor)

              else
                []
            , if delivering && model.stop.codeRequired then
                maybe "deliveryCode" E.string (PinInput.value model.pin)

              else
                []
            , if String.isEmpty (String.trim model.note) then
                []

              else
                [ ( "note", E.string (String.trim model.note) ) ]
            ]
        )


startUpload : Int -> Model -> ( Model, Cmd Msg )
startUpload id model =
    case List.filter (\e -> e.id == id) model.uploads of
        entry :: _ ->
            let
                ticket =
                    entry.ticket + 1
            in
            ( mapEntry id (\e -> { e | ticket = ticket, status = UploadQueue.transferring { sent = 0, total = Just (File.size e.file) } }) model
            , Api.upload ("/api/stops/" ++ String.fromInt model.stop.id ++ "/files") (model.seed ++ "-file-" ++ String.fromInt id) (tracker id) entry.file Orders.fileDecoder (Uploaded id ticket)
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
            , PageHeader.badges [ Badge.status (MyRoute.stopTone s.status) (statusText ctx s.status) ]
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


statusText : Context -> String -> String
statusText ctx status =
    case status of
        "pending" ->
            Words.word ctx.locale "pending"

        "arrived" ->
            Words.word ctx.locale "arrivedStatus"

        other ->
            Words.outcome ctx.locale other


problemAlert : Context -> Model -> List (Html msg)
problemAlert ctx model =
    case model.problem of
        Just f ->
            [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.id "stop-problem", Alert.settings ctx.settings ] (Failure.text ctx.locale f) ]

        Nothing ->
            []


fieldError : String -> Model -> Maybe String
fieldError name model =
    Dict.get name model.fields


{-| The files on the stop and the queue that adds more.
-}
proofCard : Context -> Model -> Html Msg
proofCard ctx model =
    let
        files =
            if List.isEmpty model.stop.files then
                []

            else
                [ ListItem.list [ ListItem.ariaLabel (Words.word ctx.locale "added"), ListItem.settings ctx.settings ] (List.map (fileRow ctx) model.stop.files) ]
    in
    Card.view [ Card.title (Words.uploadLabel ctx.locale), Card.headingLevel 2, Card.id "stop-proof" ]
        (files
            ++ [ UploadQueue.view QueueMsg
                    [ UploadQueue.accept [ ".jpg", ".jpeg", ".png", ".pdf" ]
                    , UploadQueue.maxSize 5242880
                    , UploadQueue.maxFiles 4
                    , UploadQueue.addImmediately
                    , UploadQueue.onStart Start
                    , UploadQueue.onRetry Start
                    , UploadQueue.onCancel Cancel
                    , UploadQueue.onRemove Remove
                    , UploadQueue.settings ctx.settings
                    ]
                    { label = Words.uploadLabel ctx.locale, ids = Ids.int, uploads = List.map toUpload model.uploads, onAdd = Add }
                    model.queue
               ]
        )


fileRow : Context -> Orders.File -> Html Msg
fileRow ctx file =
    ListItem.view
        [ ListItem.secondary (Words.word ctx.locale "added")
        , ListItem.trailing
            [ Button.view
                [ Button.ghost, Button.small, Button.id ("remove-file-" ++ String.fromInt file.id), Button.onClick (DeleteFile file.id), Button.settings ctx.settings ]
                (Words.word ctx.locale "remove")
            ]
        ]
        file.filename


recordCard : Context -> Model -> Html Msg
recordCard ctx model =
    let
        s =
            model.stop

        outcomes =
            Radio.view
                [ Radio.options
                    (List.concat
                        [ [ Radio.option Delivered (Words.outcome ctx.locale "delivered") ]
                        , if s.parcels > 1 then
                            [ Radio.option Partial (Words.outcome ctx.locale "partial") ]

                          else
                            []
                        , [ Radio.option Failed (Words.outcome ctx.locale "failed") ]
                        ]
                    )
                , Radio.selected (Just model.outcome)
                , Radio.onChange Pick
                , Radio.label (Words.word ctx.locale "result")
                , Radio.id "stop-outcome"
                , Radio.size Theme.Large
                ]

        reasonRadio reasons labelOf =
            Radio.view
                [ Radio.options (List.map (\r -> Radio.option r (labelOf ctx.locale r)) reasons)
                , Radio.selected model.reason
                , Radio.onChange PickReason
                , Radio.label (Words.word ctx.locale "reason")
                , Radio.id "stop-reason"
                , Radio.required
                , Radio.errorMaybe (fieldError "reason" model)
                ]

        recipient =
            TextInput.view
                [ TextInput.label (Words.word ctx.locale "recipient")
                , TextInput.value model.recipient
                , TextInput.onInput Recipient
                , TextInput.id "stop-recipient"
                , TextInput.size Theme.Large
                , TextInput.settings ctx.settings
                ]

        pin =
            PinInput.view PinMsg
                [ PinInput.label (Words.word ctx.locale "pin")
                , PinInput.hint (Words.word ctx.locale "pinHint")
                , PinInput.errorMaybe (fieldError "deliveryCode" model)
                , PinInput.size Theme.Large
                , PinInput.required
                , PinInput.settings ctx.settings
                ]
                model.pin

        late =
            if model.outcome /= Failed && lateBy ctx s > 15 then
                [ Radio.view
                    [ Radio.options (List.map (\r -> Radio.option r (Words.lateReason ctx.locale r)) [ "traffic", "previousStop", "loading", "weather", "other" ])
                    , Radio.selected model.lateReason
                    , Radio.onChange PickLate
                    , Radio.label (Words.word ctx.locale "lateReason")
                    , Radio.id "stop-late"
                    , Radio.errorMaybe (fieldError "lateReason" model)
                    ]
                ]

            else
                []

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

        fieldsFor =
            case model.outcome of
                Delivered ->
                    List.concat
                        [ [ recipient ]
                        , cash [ MoneyInput.required ]
                        , if s.codeRequired then
                            [ pin ]

                          else
                            []
                        ]

                Partial ->
                    List.concat
                        [ [ NumberInput.view ParcelsMsg
                                [ NumberInput.label (Words.word ctx.locale "parcelsDone")
                                , NumberInput.min 1
                                , NumberInput.max (toFloat (max 1 (s.parcels - 1)))
                                , NumberInput.decimals 0
                                , NumberInput.errorMaybe (fieldError "parcelsDone" model)
                                , NumberInput.size Theme.Large
                                , NumberInput.required
                                , NumberInput.settings ctx.settings
                                ]
                                model.parcels
                          , reasonRadio [ "damaged", "refused" ] Words.failureReason
                          , recipient
                          ]
                        , cash [ MoneyInput.hint (Words.word ctx.locale "cashPartialHint") ]
                        , if s.codeRequired then
                            [ pin ]

                          else
                            []
                        ]

                Failed ->
                    [ reasonRadio [ "nobodyHome", "refused", "wrongAddress", "damaged", "noAccess", "other" ] Words.failureReason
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
                            Words.word ctx.locale "recordDelivery"

                         else
                            Words.word ctx.locale "record"
                        )
                   ]
            )
        ]


{-| Minutes after the window closed when the driver arrived (negative when early), in the zone of the page.
-}
lateBy : Context -> Stop -> Int
lateBy ctx s =
    case s.arrivedAt of
        Just at ->
            let
                zone =
                    Settings.zone ctx.settings
            in
            Time.toHour zone at * 60 + Time.toMinute zone at - s.windowToMin

        Nothing ->
            0
