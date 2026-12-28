module Page.VehicleForm exposing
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

import Api
import Api.Vehicles as Vehicles exposing (Detail)
import Context exposing (Context)
import Copy.Vehicles as Words
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Switch as Switch
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.VehicleForm.Declaration as Declaration exposing (fields, form)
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
    , keys : KlarApi.Keys
    }


type Msg
    = FormMsg Form.Msg
    | GotDetail (Result Remote.Problem Detail)
    | RetryDetail
    | GotDepots (Result Remote.Problem (List Api.Depot))
    | RetryDepots
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Detail)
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
      , keys = KlarApi.keys seed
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
    Api.get ("/api/vehicles/" ++ String.fromInt id) Vehicles.detailDecoder GotDetail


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
        Saved _ reply ->
            Result.toMaybe (KlarApi.result reply)

        _ ->
            Nothing


failure : Msg -> Maybe Remote.Problem
failure msg =
    case msg of
        GotDetail (Err f) ->
            Just f

        GotDepots (Err f) ->
            Just f

        Saved _ reply ->
            Ui.errorOf (KlarApi.result reply)

        _ ->
            Nothing


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        FormMsg inner ->
            Form.update form inner model.form
                |> Tuple.mapBoth (\state -> { model | form = state }) (Cmd.map FormMsg)

        GotDetail (Ok detail) ->
            ( { model
                | base = Remote.settle model.base (Ok detail)
                , form = Form.init form |> Declaration.fill (Declaration.valuesOf detail) |> Form.markClean
                , stale = False
              }
            , if model.stale then
                -- "Take the latest version" goes away with its notice
                Klar.focus (Form.domId fields.plate) Focused

              else
                Cmd.none
            )

        GotDetail (Err f) ->
            ( { model | base = Remote.settle model.base (Err f) }, Cmd.none )

        RetryDetail ->
            case model.mode of
                Edit id ->
                    ( { model | base = Remote.refresh model.base }, loadDetail id )

                Create ->
                    ( model, Cmd.none )

        GotDepots result ->
            ( { model | depots = Remote.settle model.depots result }, Cmd.none )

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

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\d -> Words.saved ctx.locale d.row.plate) |> Result.mapError KlarApi.submissionError)
                        form
                        model.form

                answered =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok detail ->
                    ( { answered | form = Form.markClean state, base = Remote.Loaded detail, stale = False }, Cmd.map FormMsg cmd )

                Err f ->
                    if KlarApi.code f == "conflict" then
                        -- the alert stands above the form, the button that was pressed below it
                        ( { answered | stale = True }, Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "vehicle-conflict-alert" Focused ] )

                    else
                        ( { answered | stale = False }, Cmd.map FormMsg cmd )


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

                ( method, path ) =
                    case model.mode of
                        Edit id ->
                            ( "PUT", "/api/vehicles/" ++ String.fromInt id )

                        Create ->
                            ( "POST", "/api/vehicles" )

                ( keys, cmd ) =
                    Api.write ctx.locale
                        { method = method, url = path, body = Just (Declaration.encode version request.values) }
                        Vehicles.detailDecoder
                        (Saved request.ticket)
                        model.keys
            in
            ( { next | keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ] )


view : Context -> Model -> Html Msg
view ctx model =
    let
        locale =
            ctx.locale

        ( title, back ) =
            case model.mode of
                Create ->
                    ( Words.word locale "new", "/vehicles" )

                Edit id ->
                    ( Words.word locale "edit" ++ (Remote.toMaybe model.base |> Maybe.map (\d -> " " ++ d.row.plate) |> Maybe.withDefault ""), "/vehicles/" ++ String.fromInt id )
    in
    FormFrame.frame { title = title, back = { href = back, label = Words.word locale "cancel" } }
        (case model.mode of
            Create ->
                [ formView ctx model back ]

            Edit _ ->
                RemoteView.view [ RemoteView.id "vehicle-form-load", RemoteView.onRetry RetryDetail, RemoteView.settings ctx.settings ]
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
            Remote.Loaded (List.map (\code -> Select.option code code) [ "B", "C1", "C", "CE" ])

        kinds =
            Remote.Loaded (List.map (\code -> Select.option code (Words.kindName locale code)) [ "cargo_bike", "van", "electric_van", "box_truck", "truck", "reefer_van", "reefer_truck" ])
    in
    Layout.stack [ Layout.gap 4 ]
        [ if model.stale then
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.polite
                , Alert.id "vehicle-conflict-alert"
                , Alert.title (Words.word locale "conflictTitle")
                , Alert.actions [ Button.view [ Button.secondary, Button.small, Button.id "vehicle-take-latest", Button.onClick TakeLatest, Button.settings s ] (Words.word locale "takeLatest") ]
                , Alert.settings s
                ]
                (Words.word locale "conflictBody")

          else
            Html.text ""
        , FormLayout.view [ FormLayout.id "vehicle-form", FormLayout.settings s, FormLayout.onSubmit Save, FormLayout.saving busy ]
            [ Form.summary bound
            , FormLayout.section (Words.word locale "detailsSection")
                ""
                [ FormLayout.grid 2
                    [ Form.textInput bound fields.plate [ TextInput.settings s ]
                    , Form.select bound fields.depot depots [ Select.onRetry RetryDepots, Select.settings s ]
                    , Form.select bound fields.kind kinds [ Select.settings s ]
                    , Form.textInput bound fields.model [ TextInput.settings s ]
                    ]
                ]
            , FormLayout.section (Words.word locale "loadSection")
                ""
                [ FormLayout.grid 2
                    [ Form.numberInput bound fields.capacityKg [ NumberInput.settings s ]
                    , Form.numberInput bound fields.capacityL [ NumberInput.settings s ]
                    , Form.select bound fields.minLicence licences [ Select.settings s ]
                    , Form.numberInput bound fields.rangeKm [ NumberInput.settings s ]
                    , Form.switch bound fields.cooled [ Switch.settings s ]
                    , Form.switch bound fields.tailLift [ Switch.settings s ]
                    ]
                ]
            , FormLayout.section (Words.word locale "costSection")
                ""
                [ FormLayout.grid 2
                    [ Form.numberInput bound fields.odometerKm [ NumberInput.settings s ]
                    , Form.moneyInput bound fields.kmCost [ MoneyInput.settings s ]
                    , Form.moneyInput bound fields.dayCost [ MoneyInput.settings s ]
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
