module Page.MyCheck exposing (Model, Msg, dirty, enter, failure, reload, saved, update, view)

{-| The vehicle check (plan screen 31, D1): eight items, the odometer and any defect, before the
route leaves. Built for 390 px. A defect that is not safe to drive is told to dispatch and the
workshop, and the server then refuses to start the route.
-}

import Api exposing (Failure)
import Api.CloseOut as CloseOut exposing (CheckForm)
import Context exposing (Context)
import Copy.CloseOut as Words
import Copy.Failure as Failure
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.CheckboxGroup as CheckboxGroup
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Ui
import Ui.Refused as Refused


type alias Model =
    { form : Remote CheckForm
    , ticked : List String
    , odometer : NumberInput.State
    , severity : String
    , defects : String
    , busy : Bool
    , problem : Maybe Failure
    , fields : Dict String String
    , attempt : Ui.Attempt
    , counter : Int
    , seed : String
    , path : String
    }


type Msg
    = Focused
    | Got (Result Failure CheckForm)
    | Reload
    | Tick (List String)
    | OdometerMsg NumberInput.Msg
    | Severity String
    | Defects String
    | Submit
    | Saved (Result Failure CheckForm)


{-| The driver's own route of today, or the route a dispatcher checks for a driver without a phone.
-}
enter : String -> Maybe Int -> ( Model, Cmd Msg )
enter seed route =
    let
        path =
            case route of
                Just id ->
                    "/api/routes/" ++ String.fromInt id ++ "/check"

                Nothing ->
                    "/api/my/route/check"
    in
    ( { form = Remote.Loading
      , ticked = []
      , odometer = NumberInput.init "check-odometer"
      , severity = ""
      , defects = ""
      , busy = False
      , problem = Nothing
      , fields = Dict.empty
      , attempt = Nothing
      , counter = 0
      , seed = seed
      , path = path
      }
    , load path
    )


load : String -> Cmd Msg
load path =
    Api.get path CloseOut.checkFormDecoder Got


{-| Something is filled in and not sent.
-}
dirty : Model -> Bool
dirty model =
    not (List.isEmpty model.ticked) || NumberInput.value model.odometer /= Nothing || NumberInput.text model.odometer /= "" || model.severity /= "" || model.defects /= ""


reload : Msg
reload =
    Reload


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got (Err f) ->
            Just f

        Saved (Err f) ->
            Just f

        _ ->
            Nothing


{-| The state of the vehicle after a saved check (`ok` or `unsafe`), for leaving the page.
-}
saved : Msg -> Maybe String
saved msg =
    case msg of
        Saved (Ok form) ->
            Just form.state

        _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Focused ->
            ( model, Cmd.none )

        Got result ->
            ( { model | form = Remote.settle model.form (Result.mapError Api.failureProblem result) }, Cmd.none )

        Reload ->
            ( { model | form = Remote.refresh model.form }, load model.path )

        Tick items ->
            ( { model | ticked = items, fields = Dict.remove "items" model.fields }, Cmd.none )

        OdometerMsg inner ->
            NumberInput.update inner model.odometer
                |> Tuple.mapBoth (\odometer -> { model | odometer = odometer, fields = Refused.settled NumberInput.value model.odometer odometer [ "odometerKm" ] model.fields }) (Cmd.map OdometerMsg)

        Severity value ->
            ( { model | severity = value, fields = model.fields |> Dict.remove "severity" |> Dict.remove "defects" |> Dict.remove "items" }, Cmd.none )

        Defects text ->
            ( { model | defects = text, fields = Dict.remove "defects" model.fields }, Cmd.none )

        Submit ->
            if model.busy then
                ( model, Cmd.none )

            else
                let
                    payload =
                        body model

                    ( key, attempt ) =
                        Ui.attemptKey (model.seed ++ "-check-" ++ String.fromInt model.counter) model.attempt (E.encode 0 payload)
                in
                ( { model | busy = True, problem = Nothing, fields = Dict.empty, counter = model.counter + 1, attempt = attempt }
                , Api.send "POST" model.path (Just key) (Just payload) CloseOut.checkFormDecoder Saved
                )

        Saved (Ok form) ->
            ( { model | form = Remote.Loaded form, busy = False, attempt = Nothing }, Cmd.none )

        Saved (Err f) ->
            ( { model
                | busy = False
                , attempt = Ui.attemptAnswered (Just f) model.attempt
                , fields = f.fields
                , problem =
                    if Dict.isEmpty f.fields then
                        Just f

                    else
                        Nothing
              }
            , Refused.focus [ ( "items", "check-items" ), ( "odometerKm", "check-odometer" ), ( "severity", "check-severity" ), ( "defects", "check-defects" ) ] Focused f
            )


body : Model -> E.Value
body model =
    E.object
        [ ( "odometerKm", NumberInput.value model.odometer |> Maybe.map (round >> E.int) |> Maybe.withDefault E.null )
        , ( "items", E.list E.string model.ticked )
        , ( "severity", E.string model.severity )
        , ( "defects"
          , E.string
                (if model.severity == "" then
                    ""

                 else
                    String.trim model.defects
                )
          )
        ]


{-| `back` is where the page was opened from.
-}
view : Context -> { href : String, label : String } -> Model -> Html Msg
view ctx back model =
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view
            [ PageHeader.title (Words.word ctx.locale "check")
            , PageHeader.backLink back
            ]
            :: RemoteView.view [ RemoteView.id "vehicle-check", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ] model.form (content ctx model)
        )


content : Context -> Model -> CheckForm -> List (Html Msg)
content ctx model form =
    if form.status /= "published" && form.status /= "loading" then
        [ Alert.view [ Alert.tone Theme.Info, Alert.settings ctx.settings ] (Words.word ctx.locale "notNow") ]

    else if form.vehicleStatus /= "in_service" then
        [ Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] (Words.word ctx.locale "inWorkshop") ]

    else
        [ formCard ctx model form ]


formCard : Context -> Model -> CheckForm -> Html Msg
formCard ctx model form =
    let
        word =
            Words.word ctx.locale

        fieldError name =
            Dict.get name model.fields
    in
    Card.view [ Card.title (form.plate ++ " · " ++ form.code), Card.headingLevel 2, Card.id "check-form" ]
        [ Layout.stack [ Layout.gap 4 ]
            (List.concat
                [ [ Text.paragraph (Words.checkOf ctx.locale form.plate)
                  , CheckboxGroup.view
                        [ CheckboxGroup.label (word "items")
                        , CheckboxGroup.options (List.map (\name -> CheckboxGroup.option name (Words.item ctx.locale name)) form.items)
                        , CheckboxGroup.selected model.ticked
                        , CheckboxGroup.onChange Tick
                        , CheckboxGroup.selectAll
                        , CheckboxGroup.selectAllLabel (word "all")
                        , CheckboxGroup.size Theme.Large
                        , CheckboxGroup.id "check-items"
                        , CheckboxGroup.errorMaybe (fieldError "items")
                        , CheckboxGroup.settings ctx.settings
                        ]
                  , NumberInput.view OdometerMsg
                        [ NumberInput.label (word "odometer")
                        , NumberInput.hint (Words.lastReading ctx.locale (Format.int ctx.locale form.odometerKm))
                        , NumberInput.suffixText "km"
                        , NumberInput.decimals 0
                        , NumberInput.noSteppers
                        , NumberInput.required
                        , NumberInput.size Theme.Large
                        , NumberInput.errorMaybe (fieldError "odometerKm")
                        , NumberInput.settings ctx.settings
                        ]
                        model.odometer
                  , Radio.view
                        [ Radio.label (word "defect")
                        , Radio.options [ Radio.option "" (word "none"), Radio.option "minor" (word "minor"), Radio.option "unsafe" (word "unsafe") ]
                        , Radio.selected (Just model.severity)
                        , Radio.onChange Severity
                        , Radio.id "check-severity"
                        , Radio.size Theme.Large
                        , Radio.errorMaybe (fieldError "severity")
                        ]
                  ]
                , if model.severity == "" then
                    []

                  else
                    [ TextArea.view
                        [ TextArea.label (word "defectText")
                        , TextArea.value model.defects
                        , TextArea.onInput Defects
                        , TextArea.id "check-defects"
                        , TextArea.rows 3
                        , TextArea.errorMaybe (fieldError "defects")
                        , TextArea.settings ctx.settings
                        ]
                    ]
                , if model.severity == "unsafe" then
                    [ Alert.view [ Alert.tone Theme.Warning, Alert.compact, Alert.settings ctx.settings ] (word "unsafeNote") ]

                  else
                    []
                , case model.problem of
                    Just f ->
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.id "check-problem", Alert.settings ctx.settings ] (Failure.text ctx.locale f) ]

                    Nothing ->
                        [ Html.text "" ]
                , [ Button.view
                        [ Button.primary, Button.large, Button.block, Button.id "save-check", Button.loading model.busy, Button.onClick Submit, Button.settings ctx.settings ]
                        (word
                            (if model.severity == "unsafe" then
                                "report"

                             else
                                "saveCheck"
                            )
                        )
                  ]
                ]
            )
        ]
