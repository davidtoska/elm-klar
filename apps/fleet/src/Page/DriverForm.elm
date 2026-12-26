module Page.DriverForm exposing
    ( Mode(..)
    , Model
    , Msg
    , dirty
    , failure
    , init
    , saved
    , update
    , view
    )

{-| Create and edit a driver (plan screen 19): the fields, the save with its Idempotency-Key,
server messages on the field that caused them, and a stale version (409): the person takes in the
latest version and makes the change again.
-}

import Api exposing (Failure)
import Api.Drivers as Drivers exposing (Detail)
import Context exposing (Context)
import Copy.Drivers as Words
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.DriverForm.Declaration as Declaration exposing (fields, form)
import Ui
import Ui.FormFrame as FormFrame


type Mode
    = Create
    | Edit Int


type alias Model =
    { mode : Mode
    , form : Form.State ()
    , base : Remote Detail
    , depots : Remote (List Api.Depot)
    , stale : Bool
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    }


type Msg
    = FormMsg Form.Msg
    | GotDetail (Result Failure Detail)
    | RetryDetail
    | GotDepots (Result Failure (List Api.Depot))
    | RetryDepots
    | Save
    | Saved Submission.Ticket (Result Failure Detail)
    | TakeLatest
    | Focused


init : String -> Mode -> ( Model, Cmd Msg )
init seed mode =
    ( { mode = mode
      , form = Form.markClean (Form.init form)
      , base =
            case mode of
                Create ->
                    Remote.NotAsked

                Edit _ ->
                    Remote.Loading
      , depots = Remote.Loading
      , stale = False
      , attempt = Nothing
      , seed = seed
      , counter = 0
      }
    , Cmd.batch
        [ Api.get "/api/depots" Api.depotsDecoder GotDepots
        , case mode of
            Create ->
                Cmd.none

            Edit id ->
                loadDetail id
        ]
    )


loadDetail : Int -> Cmd Msg
loadDetail id =
    Api.get ("/api/drivers/" ++ String.fromInt id) Drivers.detailDecoder GotDetail


submitting : Model -> Bool
submitting model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


dirty : Model -> Bool
dirty model =
    Form.isDirty model.form


{-| The driver a successful save answered with, for Main to open and announce.
-}
saved : Msg -> Maybe Detail
saved msg =
    case msg of
        Saved _ (Ok detail) ->
            Just detail

        _ ->
            Nothing


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotDetail (Err f) ->
            Just f

        GotDepots (Err f) ->
            Just f

        Saved _ (Err f) ->
            Just f

        _ ->
            Nothing


fallbackDate : Context -> Date.Date
fallbackDate ctx =
    Date.fromPosix (Settings.zone ctx.settings) ctx.now


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        FormMsg inner ->
            Form.update form inner model.form
                |> Tuple.mapBoth (\state -> { model | form = state }) (Cmd.map FormMsg)

        GotDetail (Ok detail) ->
            ( { model
                | base = Remote.settle model.base (Ok detail)
                , form = Form.init form |> Declaration.fill (Declaration.valuesOf detail (fallbackDate ctx)) |> Form.markClean
                , stale = False
              }
            , if model.stale then
                -- "Take the latest version" goes away with its notice
                Klar.focus (Form.domId fields.employeeNo) Focused

              else
                Cmd.none
            )

        GotDetail (Err f) ->
            ( { model | base = Remote.settle model.base (Err (Api.failureProblem f)) }, Cmd.none )

        RetryDetail ->
            case model.mode of
                Edit id ->
                    ( { model | base = Remote.refresh model.base }, loadDetail id )

                Create ->
                    ( model, Cmd.none )

        GotDepots result ->
            ( { model | depots = Remote.settle model.depots (Result.mapError Api.failureProblem result) }, Cmd.none )

        RetryDepots ->
            ( { model | depots = Remote.refresh model.depots }, Api.get "/api/depots" Api.depotsDecoder GotDepots )

        Focused ->
            ( model, Cmd.none )

        TakeLatest ->
            case model.mode of
                Edit id ->
                    ( { model | base = Remote.refresh model.base }, loadDetail id )

                Create ->
                    ( model, Cmd.none )

        Save ->
            if submitting model then
                ( model, Cmd.none )

            else
                save ctx model

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\d -> Words.saved ctx.locale d.row.name) |> Result.mapError Api.submissionError)
                        form
                        model.form

                answered =
                    { model | form = state, attempt = Ui.attemptAnswered (Result.toMaybe (swap result)) model.attempt }
            in
            case result of
                Ok detail ->
                    ( { answered | form = Form.markClean state, base = Remote.Loaded detail, attempt = Nothing, stale = False }, Cmd.map FormMsg cmd )

                Err f ->
                    if f.status == 409 && f.code == "conflict" then
                        -- the alert stands above the form, the button that was pressed below it
                        ( { answered | stale = True }, Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "driver-conflict-alert" Focused ] )

                    else
                        ( { answered | stale = False }, Cmd.map FormMsg cmd )


swap : Result a b -> Result b a
swap result =
    case result of
        Ok a ->
            Err a

        Err b ->
            Ok b


save : Context -> Model -> ( Model, Cmd Msg )
save ctx model =
    let
        attempt =
            Form.submit ctx.locale form model.form

        next =
            { model | form = attempt.state }
    in
    case attempt.request of
        Nothing ->
            ( next, Cmd.map FormMsg attempt.cmd )

        Just request ->
            let
                version =
                    case model.mode of
                        Edit _ ->
                            Remote.toMaybe model.base |> Maybe.map (\d -> d.row.version)

                        Create ->
                            Nothing

                body =
                    Declaration.encode version request.values

                ( key, remembered ) =
                    Ui.attemptKey (model.seed ++ "-driver-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)

                ( method, path ) =
                    case model.mode of
                        Edit id ->
                            ( "PUT", "/api/drivers/" ++ String.fromInt id )

                        Create ->
                            ( "POST", "/api/drivers" )
            in
            ( { next | attempt = remembered, counter = model.counter + 1 }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Api.send method path (Just key) (Just body) Drivers.detailDecoder (Saved request.ticket)
                ]
            )


view : Context -> Model -> Html Msg
view ctx model =
    let
        locale =
            ctx.locale

        ( title, back ) =
            case model.mode of
                Create ->
                    ( Words.word locale "new", "/drivers" )

                Edit id ->
                    ( Words.word locale "edit" ++ (Remote.toMaybe model.base |> Maybe.map (\d -> " " ++ d.row.employeeNo) |> Maybe.withDefault ""), "/drivers/" ++ String.fromInt id )
    in
    FormFrame.frame { title = title, back = { href = back, label = Words.word locale "cancel" } }
        (case model.mode of
            Create ->
                [ formView ctx model back ]

            Edit _ ->
                RemoteView.view [ RemoteView.id "driver-form-load", RemoteView.onRetry RetryDetail, RemoteView.settings ctx.settings ]
                    model.base
                    (\_ -> [ formView ctx model back ])
        )


formView : Context -> Model -> String -> Html Msg
formView ctx model back =
    let
        s =
            ctx.settings

        locale =
            ctx.locale

        bound =
            Form.bind locale FormMsg form model.form

        busy =
            submitting model

        depots =
            Remote.map (List.map (\d -> Select.option d.id (d.name ++ " (" ++ d.city ++ ")"))) model.depots

        licences =
            Remote.Loaded (List.map (\code -> Select.option code (Words.licenceName locale code)) [ "B", "C1", "C", "CE" ])
    in
    Layout.stack [ Layout.gap 4 ]
        [ if model.stale then
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.polite
                , Alert.id "driver-conflict-alert"
                , Alert.title (Words.word locale "conflictTitle")
                , Alert.actions [ Button.view [ Button.secondary, Button.small, Button.id "driver-take-latest", Button.onClick TakeLatest, Button.settings s ] (Words.word locale "takeLatest") ]
                , Alert.settings s
                ]
                (Words.word locale "conflictBody")

          else
            Html.text ""
        , FormLayout.view [ FormLayout.id "driver-form", FormLayout.settings s, FormLayout.onSubmit Save, FormLayout.saving busy ]
            [ Form.summary bound
            , FormLayout.section (Words.word locale "detailsSection")
                ""
                [ FormLayout.grid 2
                    [ Form.textInput bound fields.employeeNo [ TextInput.settings s ]
                    , Form.textInput bound fields.name [ TextInput.settings s ]
                    , Form.textInput bound fields.phone [ TextInput.settings s ]
                    , Form.select bound fields.depot depots [ Select.onRetry RetryDepots, Select.settings s ]
                    ]
                ]
            , FormLayout.section (Words.word locale "licenceSection")
                ""
                [ FormLayout.grid 2
                    [ Form.select bound fields.licence licences [ Select.settings s ]
                    , Form.datePicker bound fields.licenceExpiresOn [ DatePicker.settings s ]
                    , Form.numberInput bound fields.contractHours [ NumberInput.decimals 2, NumberInput.step 0.5, NumberInput.suffixText (Words.word locale "hoursUnit"), NumberInput.settings s ]
                    , Form.moneyInput bound fields.hourly [ MoneyInput.settings s ]
                    , Form.switch bound fields.coldChain [ Switch.settings s ]
                    ]
                ]
            , FormLayout.unsavedFlag [ FormLayout.settings s ] (Form.isDirty model.form)
            , FormFrame.actions
                { settings = s
                , busy = busy
                , submission = Form.submission model.form
                , onRetry = Save
                , cancelHref = back
                , cancelLabel = Words.word locale "cancel"
                , saveLabel =
                    case model.mode of
                        Edit _ ->
                            Words.word locale "save"

                        Create ->
                            Words.word locale "create"
                }
            ]
        ]
