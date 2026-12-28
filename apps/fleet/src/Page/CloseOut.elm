module Page.CloseOut exposing (Model, Msg, dirty, enter, failure, finished, load, reload, summary, update, view)

{-| The close-out of a route (plan screen 31, D1): the odometer, the cash against what the stops
collected, and a tick for each failed parcel brought back. The driver opens it at
`/my-route/close-out`, a dispatcher at `/routes/:id/close-out` when the driver could not. Saving
closes out and then completes the route. `summary` is the same facts on the route page.
-}

import Api
import Api.CloseOut as CloseOut exposing (Closed, Return, Sheet)
import Api.Routes as Routes
import Context exposing (Context)
import Copy.CloseOut as Words
import Copy.Driver as DriverWords
import Copy.Failure as Failure
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.CheckboxGroup as CheckboxGroup
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Ui
import Ui.Refused as Refused


type alias Model =
    { id : Int
    , sheet : Remote Sheet
    , odometer : NumberInput.State
    , cash : MoneyInput.State
    , returned : List Int
    , note : String
    , busy : Bool
    , problem : Maybe Remote.Problem
    , fields : Dict String String
    , keys : KlarApi.Keys
    }


type Msg
    = Focused
    | Got (Result Remote.Problem Sheet)
    | Reload
    | OdometerMsg NumberInput.Msg
    | CashMsg MoneyInput.Msg
    | Returned (List Int)
    | Note String
    | Submit
    | Saved (KlarApi.Reply Sheet)
    | Complete
    | Completed (KlarApi.Reply ())


enter : String -> Int -> ( Model, Cmd Msg )
enter seed id =
    ( { id = id
      , sheet = Remote.Loading
      , odometer = NumberInput.init "close-odometer"
      , cash = MoneyInput.init "close-cash" Money.nok
      , returned = []
      , note = ""
      , busy = False
      , problem = Nothing
      , fields = Dict.empty
      , keys = KlarApi.keys (seed ++ "-close")
      }
    , load id Got
    )


load : Int -> (Result Remote.Problem Sheet -> msg) -> Cmd msg
load id =
    Api.get ("/api/routes/" ++ String.fromInt id ++ "/closeout") CloseOut.sheetDecoder


{-| Something is filled in and not sent. A route that is closed out holds nothing more to type.
-}
dirty : Model -> Bool
dirty model =
    (Remote.toMaybe model.sheet |> Maybe.andThen .closed)
        == Nothing
        && (not (List.isEmpty model.returned)
                || NumberInput.value model.odometer
                /= Nothing
                || NumberInput.text model.odometer
                /= ""
                || MoneyInput.text Locale.en model.cash
                /= ""
                || model.note
                /= ""
           )


reload : Msg
reload =
    Reload


failure : Msg -> Maybe Remote.Problem
failure msg =
    case msg of
        Got (Err f) ->
            Just f

        Saved reply ->
            Ui.errorOf (KlarApi.result reply)

        Completed reply ->
            Ui.errorOf (KlarApi.result reply)

        _ ->
            Nothing


{-| The route was closed out and completed: the page may be left.
-}
finished : Msg -> Bool
finished msg =
    case msg of
        Completed reply ->
            Ui.errorOf (KlarApi.result reply) == Nothing

        _ ->
            False


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        Focused ->
            ( model, Cmd.none )

        Got result ->
            ( { model | sheet = Remote.settle model.sheet result }, Cmd.none )

        Reload ->
            ( { model | sheet = Remote.refresh model.sheet }, load model.id Got )

        OdometerMsg inner ->
            NumberInput.update inner model.odometer
                |> Tuple.mapBoth (\odometer -> { model | odometer = odometer, fields = Refused.settled NumberInput.value model.odometer odometer [ "odometerKm" ] model.fields }) (Cmd.map OdometerMsg)

        CashMsg inner ->
            MoneyInput.update inner model.cash
                |> Tuple.mapBoth (\cash -> { model | cash = cash, fields = Refused.settled MoneyInput.value model.cash cash [ "codHandedMinor" ] model.fields }) (Cmd.map CashMsg)

        Returned orders ->
            ( { model | returned = orders, fields = model.fields |> Dict.remove "returnedOrderIds" |> Dict.remove "note" }, Cmd.none )

        Note text ->
            ( { model | note = text, fields = Dict.remove "note" model.fields }, Cmd.none )

        Submit ->
            if model.busy then
                ( model, Cmd.none )

            else
                post ctx "closeout" (body model) CloseOut.sheetDecoder Saved model

        Saved reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok sheet ) ->
                    complete ctx sheet { model | sheet = Remote.Loaded sheet, busy = False, keys = keys }

                ( keys, Err f ) ->
                    ( refused f { model | keys = keys }, Refused.focus [ ( "odometerKm", "close-odometer" ), ( "codHandedMinor", "close-cash" ), ( "returnedOrderIds", "close-returns" ), ( "note", "close-note" ) ] Focused f )

        Complete ->
            case ( model.busy, Remote.toMaybe model.sheet ) of
                ( False, Just sheet ) ->
                    complete ctx sheet model

                _ ->
                    ( model, Cmd.none )

        Completed reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok () ) ->
                    ( { model | busy = False, keys = keys }, Cmd.none )

                ( keys, Err f ) ->
                    ( refused f { model | keys = keys, sheet = Remote.refresh model.sheet }, load model.id Got )


refused : Remote.Problem -> Model -> Model
refused f model =
    { model
        | busy = False
        , fields = KlarApi.fields f
        , problem =
            if Dict.isEmpty (KlarApi.fields f) then
                Just f

            else
                Nothing
    }


complete : Context -> Sheet -> Model -> ( Model, Cmd Msg )
complete ctx sheet =
    post ctx "status" (Routes.statusBody "completed" sheet.version) (D.succeed ()) Completed


post : Context -> String -> E.Value -> D.Decoder a -> (KlarApi.Reply a -> Msg) -> Model -> ( Model, Cmd Msg )
post ctx action payload decoder toMsg model =
    let
        ( keys, cmd ) =
            Api.write ctx.locale { method = "POST", url = "/api/routes/" ++ String.fromInt model.id ++ "/" ++ action, body = Just payload } decoder toMsg model.keys
    in
    ( { model | busy = True, problem = Nothing, fields = Dict.empty, keys = keys }, cmd )


body : Model -> E.Value
body model =
    let
        orNull encode =
            Maybe.map encode >> Maybe.withDefault E.null
    in
    E.object
        [ ( "odometerKm", orNull (round >> E.int) (NumberInput.value model.odometer) )
        , ( "codHandedMinor", orNull (Money.toMinor >> E.int) (MoneyInput.value model.cash) )
        , ( "returnedOrderIds", E.list E.int model.returned )
        , ( "note", E.string (String.trim model.note) )
        ]


{-| `back` is where the page was opened from.
-}
view : Context -> { href : String, label : String } -> Model -> Html Msg
view ctx back model =
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view [ PageHeader.title (Words.word ctx.locale "closeOut"), PageHeader.backLink back ]
            :: RemoteView.view [ RemoteView.id "close-out", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ] model.sheet (content ctx model)
        )


content : Context -> Model -> Sheet -> List (Html Msg)
content ctx model sheet =
    let
        info name =
            [ Alert.view [ Alert.tone Theme.Info, Alert.settings ctx.settings ] (Words.word ctx.locale name) ]
    in
    case sheet.closed of
        Just closed ->
            List.concat
                [ [ Card.view [ Card.title (sheet.code ++ " · " ++ sheet.plate), Card.headingLevel 2, Card.id "closed-out" ] [ closedFacts ctx sheet closed ] ]
                , problemAlert ctx model
                , if sheet.status == "out" then
                    [ Button.view [ Button.primary, Button.large, Button.id "complete-route", Button.loading model.busy, Button.onClick Complete, Button.settings ctx.settings ] (Words.word ctx.locale "complete") ]

                  else
                    []
                ]

        Nothing ->
            if sheet.status /= "out" then
                info "notOut"

            else if sheet.openStops > 0 then
                info "openStops"

            else
                [ form ctx model sheet ]


problemAlert : Context -> Model -> List (Html msg)
problemAlert ctx model =
    case model.problem of
        Just f ->
            [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.id "close-problem", Alert.settings ctx.settings ] (Failure.text ctx.locale f) ]

        Nothing ->
            [ Html.text "" ]


form : Context -> Model -> Sheet -> Html Msg
form ctx model sheet =
    let
        word =
            Words.word ctx.locale

        fieldError name =
            Dict.get name model.fields

        km =
            Format.int ctx.locale

        driven =
            NumberInput.value model.odometer |> Maybe.map (\value -> round value - sheet.startKm) |> Maybe.withDefault 0
    in
    Card.view [ Card.title (sheet.code ++ " · " ++ sheet.plate), Card.headingLevel 2, Card.id "close-form" ]
        [ Layout.stack [ Layout.gap 4 ]
            (List.concat
                [ [ NumberInput.view OdometerMsg
                        [ NumberInput.label (word "odometer")
                        , NumberInput.hint (Words.startReading ctx.locale (km sheet.startKm) (km sheet.plannedKm))
                        , NumberInput.suffixText "km"
                        , NumberInput.decimals 0
                        , NumberInput.noSteppers
                        , NumberInput.required
                        , NumberInput.size Theme.Large
                        , NumberInput.errorMaybe (fieldError "odometerKm")
                        , NumberInput.settings ctx.settings
                        ]
                        model.odometer
                  ]
                , if driven > 2 * sheet.plannedKm + 50 then
                    [ Alert.view [ Alert.tone Theme.Warning, Alert.compact, Alert.settings ctx.settings ] (Words.tooFar ctx.locale (km driven) (km sheet.plannedKm)) ]

                  else
                    []
                , if sheet.codExpectedMinor > 0 then
                    [ MoneyInput.view CashMsg
                        [ MoneyInput.label (word "cashHanded")
                        , MoneyInput.hint (word "cashExpected" ++ ": " ++ nok ctx sheet.codExpectedMinor)
                        , MoneyInput.required
                        , MoneyInput.size Theme.Large
                        , MoneyInput.errorMaybe (fieldError "codHandedMinor")
                        , MoneyInput.settings ctx.settings
                        ]
                        model.cash
                    ]

                  else
                    []
                , if List.isEmpty sheet.returns then
                    [ Text.muted (word "noReturns") ]

                  else
                    [ CheckboxGroup.view
                        [ CheckboxGroup.label (word "returns")
                        , CheckboxGroup.options (List.map (returnOption ctx) sheet.returns)
                        , CheckboxGroup.selected model.returned
                        , CheckboxGroup.onChange Returned
                        , CheckboxGroup.size Theme.Large
                        , CheckboxGroup.id "close-returns"
                        , CheckboxGroup.errorMaybe (fieldError "returnedOrderIds")
                        , CheckboxGroup.settings ctx.settings
                        ]
                    ]
                , [ TextArea.view
                        [ TextArea.label (word "note")
                        , TextArea.hint (word "noteHint")
                        , TextArea.value model.note
                        , TextArea.onInput Note
                        , TextArea.id "close-note"
                        , TextArea.rows 3
                        , TextArea.errorMaybe (fieldError "note")
                        , TextArea.settings ctx.settings
                        ]
                  ]
                , problemAlert ctx model
                , [ Button.view
                        [ Button.primary, Button.large, Button.block, Button.id "save-close-out", Button.loading model.busy, Button.onClick Submit, Button.settings ctx.settings ]
                        (word "save")
                  ]
                ]
            )
        ]


returnOption : Context -> Return -> CheckboxGroup.Option Int
returnOption ctx line =
    CheckboxGroup.option line.orderId (line.orderNumber ++ " · " ++ Words.parcels ctx.locale line.parcels)
        |> CheckboxGroup.withDescription (DriverWords.stopTitle ctx.locale line.seq ++ " · " ++ line.customer ++ " · " ++ DriverWords.failureReason ctx.locale line.reason)


nok : Context -> Int -> String
nok ctx minor =
    Ui.money ctx minor


closedFacts : Context -> Sheet -> Closed -> Html msg
closedFacts ctx sheet closed =
    let
        word =
            Words.word ctx.locale

        kilometres value =
            Format.int ctx.locale value ++ " km"
    in
    Layout.stack [ Layout.gap 3 ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
            [ DescriptionList.text (word "odometerEnd") (kilometres closed.odometerKm)
            , DescriptionList.text (word "driven") (kilometres (closed.odometerKm - sheet.startKm))
            , DescriptionList.text (word "cashExpected") (nok ctx closed.codExpectedMinor)
            , DescriptionList.text (word "cashHanded") (nok ctx closed.codHandedMinor)
            , DescriptionList.text (word "returns") (String.fromInt closed.returnedParcels)
            , DescriptionList.maybe (word "missing") (positive closed.missingParcels)
            , DescriptionList.maybe (word "note") (filled closed.note)
            ]
        , Text.caption (Words.closedBy ctx.locale closed.closedBy (Settings.dateTime ctx.settings closed.at))
        ]


positive : Int -> Maybe String
positive count =
    if count > 0 then
        Just (String.fromInt count)

    else
        Nothing


filled : String -> Maybe String
filled text =
    if String.isEmpty text then
        Nothing

    else
        Just text


{-| The check and the close-out on the route page.
-}
summary : Context -> Sheet -> List (Html msg)
summary ctx sheet =
    let
        word =
            Words.word ctx.locale

        check =
            case sheet.check of
                Just made ->
                    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                        [ DescriptionList.text (word "check") (Settings.dateTime ctx.settings made.at)
                        , DescriptionList.text (word "odometerStart") (Format.int ctx.locale made.odometerKm ++ " km")
                        , DescriptionList.text (word "defects")
                            (case made.severity of
                                "minor" ->
                                    word "minorShort" ++ ": " ++ made.defects

                                "unsafe" ->
                                    word "unsafeShort" ++ ": " ++ made.defects

                                _ ->
                                    word "noDefect"
                            )
                        , case made.workOrderId of
                            Just id ->
                                DescriptionList.html (word "workOrder")
                                    (if Context.can "maintenance.read" ctx then
                                        Ui.link ctx.settings ("/work-orders/" ++ String.fromInt id) made.workOrderNumber

                                     else
                                        Text.text made.workOrderNumber
                                    )

                            Nothing ->
                                DescriptionList.maybe (word "workOrder") Nothing
                        ]

                Nothing ->
                    Text.muted (word "noCheck")
    in
    [ check
    , case sheet.closed of
        Just closed ->
            closedFacts ctx sheet closed

        Nothing ->
            Text.muted (word "notClosed")
    ]
