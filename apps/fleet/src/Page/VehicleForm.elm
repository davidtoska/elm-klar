module Page.VehicleForm exposing (Mode(..), Model, Msg, failure, init, update, view)

{-| Create and edit a vehicle (manager). The server's per-field errors (422) land on
the fields; a version conflict (409) is shown and the latest record can be loaded.
-}

import Api exposing (Failure)
import Browser.Navigation as Nav
import Copy exposing (Key(..))
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Ui exposing (Ctx)


type Mode
    = Create
    | Edit Int


type alias Model =
    { mode : Mode
    , base : Remote Api.Vehicle
    , form : Form.State ()
    , depots : Remote (List Api.Depot)
    , conflicted : Bool
    , attempt : Ui.Attempt
    }


type Msg
    = FormMsg Form.Msg
    | GotVehicle (Result Failure Api.VehicleDetail)
    | GotDepots (Result Failure (List Api.Depot))
    | Save
    | Saved Submission.Ticket (Result Failure Api.Vehicle)
    | RetryVehicle
    | RetryDepots


type alias Fields =
    { plate : Form.Field String
    , depot : Form.Field (Maybe Int)
    , kind : Form.Field (Maybe String)
    , capacity : Form.Field (Maybe Float)
    , status : Form.Field (Maybe String)
    , odometer : Form.Field (Maybe Float)
    , nextService : Form.Field (Maybe Date.Date)
    }


type alias Values =
    { plate : String
    , depot : Int
    , kind : String
    , capacity : Float
    , status : String
    , odometer : Float
    , nextService : Date.Date
    }


kinds : List String
kinds =
    [ "van", "truck", "refrigerated", "cargo-bike" ]


statuses : List String
statuses =
    [ "available", "maintenance", "retired" ]


{-| Two letters, a space and four or five digits, as the server demands.
-}
plateOk : String -> Bool
plateOk raw =
    case String.toList (String.toUpper (String.trim raw)) of
        a :: b :: ' ' :: digits ->
            Char.isAlpha a && Char.isAlpha b && List.length digits >= 4 && List.length digits <= 5 && List.all Char.isDigit digits

        _ ->
            False


form : Locale -> Form.Form () Fields Values
form locale =
    let
        label key =
            Copy.text locale key
    in
    Spec.define "vehicle" Fields Values
        |> Spec.with
            (Spec.text (label Plate)
                |> Spec.required
                |> Spec.rules [ Validate.custom plateOk (\l -> Copy.text l PlateFormat) ]
                |> Spec.hint "AB 12345"
                |> Spec.serverKey "plate"
            )
        |> Spec.with (Spec.choice Ids.int (label Depot) |> Spec.required |> Spec.serverKey "depotId")
        |> Spec.with (Spec.choice Ids.string (label Kind) |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.number (label Capacity) |> Spec.range 20 30000 |> Spec.whole |> Spec.required |> Spec.serverKey "capacityKg")
        |> Spec.with (Spec.choice Ids.string (label Status) |> Spec.required |> Spec.serverKey "status")
        |> Spec.with (Spec.number (label Odometer) |> Spec.range 0 5000000 |> Spec.whole |> Spec.required |> Spec.serverKey "odometerKm")
        |> Spec.with (Spec.date (label NextService) |> Spec.required |> Spec.serverKey "nextServiceOn")
        |> Spec.build


fields : Fields
fields =
    Form.fields (form Locale.en)


initialState : Form.State ()
initialState =
    Form.init (form Locale.en)
        |> Form.set fields.status (Just "available")
        |> Form.set fields.kind (Just "van")
        |> Form.markClean


vehicleState : Api.Vehicle -> Form.State ()
vehicleState vehicle =
    Form.init (form Locale.en)
        |> Form.set fields.plate vehicle.plate
        |> Form.set fields.depot (Just vehicle.depotId)
        |> Form.set fields.kind (Just vehicle.kind)
        |> Form.set fields.capacity (Just (toFloat vehicle.capacityKg))
        |> Form.set fields.status (Just vehicle.status)
        |> Form.set fields.odometer (Just (toFloat vehicle.odometerKm))
        |> Form.set fields.nextService (Date.fromIso vehicle.nextServiceOn)
        |> Form.markClean


encode : Maybe Int -> Values -> E.Value
encode version values =
    E.object
        ([ ( "plate", E.string values.plate )
         , ( "depotId", E.int values.depot )
         , ( "kind", E.string values.kind )
         , ( "capacityKg", E.int (round values.capacity) )
         , ( "status", E.string values.status )
         , ( "odometerKm", E.int (round values.odometer) )
         , ( "nextServiceOn", E.string (Date.toIso values.nextService) )
         ]
            ++ (version |> Maybe.map (\v -> [ ( "version", E.int v ) ]) |> Maybe.withDefault [])
        )


init : Mode -> ( Model, Cmd Msg )
init mode =
    ( { mode = mode
      , base =
            case mode of
                Create ->
                    Remote.NotAsked

                Edit _ ->
                    Remote.Loading
      , form = initialState
      , depots = Remote.Loading
      , conflicted = False
      , attempt = Nothing
      }
    , Cmd.batch
        [ loadDepots
        , case mode of
            Create ->
                Cmd.none

            Edit id ->
                loadVehicle id
        ]
    )


loadDepots : Cmd Msg
loadDepots =
    Api.get "/api/depots" Api.depotsDecoder GotDepots


loadVehicle : Int -> Cmd Msg
loadVehicle id =
    Api.get ("/api/vehicles/" ++ String.fromInt id) Api.vehicleDetailDecoder GotVehicle


submitting : Model -> Bool
submitting model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


update : Ctx -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    let
        locale =
            Settings.locale ctx.settings
    in
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update (form locale) inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd )

        GotDepots result ->
            ( { model | depots = Remote.settle model.depots (Result.mapError Api.failureProblem result) }, Cmd.none )

        RetryDepots ->
            ( { model | depots = Remote.refresh model.depots }, loadDepots )

        GotVehicle result ->
            let
                base =
                    Remote.settle model.base (Result.mapError Api.failureProblem (Result.map .vehicle result))
            in
            case result of
                Ok detail ->
                    ( { model | base = base, form = vehicleState detail.vehicle, conflicted = False }, Cmd.none )

                Err _ ->
                    ( { model | base = base }, Cmd.none )

        RetryVehicle ->
            case model.mode of
                Edit id ->
                    ( { model | base = Remote.refresh model.base }, loadVehicle id )

                Create ->
                    ( model, Cmd.none )

        Save ->
            if submitting model then
                ( model, Cmd.none )

            else
                let
                    attempt =
                        Form.submit locale (form locale) model.form

                    next =
                        { model | form = attempt.state, conflicted = False }
                in
                case attempt.request of
                    Nothing ->
                        ( next, Cmd.map FormMsg attempt.cmd )

                    Just request ->
                        let
                            body =
                                encode (Remote.toMaybe model.base |> Maybe.map .version) request.values

                            ( key, remembered ) =
                                Ui.attemptKey ctx model.attempt (E.encode 0 body)

                            ( method, path ) =
                                case model.mode of
                                    Create ->
                                        ( "POST", "/api/vehicles" )

                                    Edit id ->
                                        ( "PUT", "/api/vehicles/" ++ String.fromInt id )
                        in
                        ( { next | attempt = remembered }
                        , Cmd.batch
                            [ Cmd.map FormMsg attempt.cmd
                            , Api.send method path (Just key) (Just body) Api.vehicleDecoder (Saved request.ticket)
                            ]
                        )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> Copy.text locale SavedOk) |> Result.mapError Api.submissionError)
                        (form locale)
                        model.form
            in
            case result of
                Ok vehicle ->
                    ( { model | form = Form.markClean state, attempt = Nothing, base = Remote.Loaded vehicle }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Nav.pushUrl ctx.navKey ("/vehicles/" ++ String.fromInt vehicle.id) ]
                    )

                Err f ->
                    ( { model | form = state, conflicted = f.status == 409, attempt = Ui.attemptAnswered (Just f) model.attempt }
                    , Cmd.map FormMsg cmd
                    )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotVehicle (Err f) ->
            Just f

        GotDepots (Err f) ->
            Just f

        Saved _ (Err f) ->
            Just f

        _ ->
            Nothing


view : Ctx -> Model -> Html Msg
view ctx model =
    let
        s =
            ctx.settings

        t =
            Ui.t s

        back =
            case model.mode of
                Create ->
                    "/vehicles"

                Edit id ->
                    "/vehicles/" ++ String.fromInt id

        title =
            case model.mode of
                Create ->
                    t NewVehicle

                Edit _ ->
                    Remote.toMaybe model.base |> Maybe.map (\v -> t EditVehicle ++ " " ++ v.plate) |> Maybe.withDefault (t EditVehicle)
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title title, PageHeader.backLink { href = back, label = t Cancel } ]
        , Layout.stack [ Layout.gap 4 ]
            (if ctx.user.role /= "manager" then
                [ Alert.view [ Alert.tone Theme.Warning, Alert.settings s ] (t OnlyForRole) ]

             else
                case model.mode of
                    Create ->
                        [ formView ctx model back ]

                    Edit _ ->
                        RemoteView.view [ RemoteView.id "vehicle-edit", RemoteView.onRetry RetryVehicle, RemoteView.settings s ]
                            model.base
                            (\_ -> [ formView ctx model back ])
            )
        ]


formView : Ctx -> Model -> String -> Html Msg
formView ctx model back =
    let
        s =
            ctx.settings

        locale =
            Settings.locale s

        t =
            Ui.t s

        bound =
            Form.bind locale FormMsg (form locale) model.form

        busy =
            submitting model

        depotOptions =
            Remote.map (List.map (\d -> Select.option d.id (d.name ++ " · " ++ d.city))) model.depots

        words list =
            List.map (\value -> Select.option value (Copy.status locale value)) list
    in
    Layout.stack [ Layout.gap 4 ]
        [ if model.conflicted then
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.polite
                , Alert.title (t ConflictTitle)
                , Alert.actions
                    [ case model.mode of
                        Edit _ ->
                            Button.view [ Button.secondary, Button.small, Button.onClick RetryVehicle, Button.settings s ] (t LoadLatest)

                        Create ->
                            Html.text ""
                    ]
                , Alert.settings s
                ]
                (t VehicleConflictBody)

          else
            Html.text ""
        , FormLayout.view [ FormLayout.id "vehicle-form", FormLayout.settings s, FormLayout.onSubmit Save, FormLayout.saving busy ]
            [ Form.summary bound
            , FormLayout.grid 2
                [ Form.textInput bound fields.plate [ TextInput.settings s ]
                , Form.select bound fields.depot depotOptions [ Select.settings s, Select.onRetry RetryDepots ]
                , Form.select bound fields.kind (Remote.Loaded (words kinds)) [ Select.settings s ]
                , Form.select bound fields.status (Remote.Loaded (words statuses)) [ Select.settings s ]
                , Form.numberInput bound fields.capacity [ NumberInput.settings s, NumberInput.suffixText "kg" ]
                , Form.numberInput bound fields.odometer [ NumberInput.settings s, NumberInput.suffixText "km" ]
                , Form.datePicker bound fields.nextService [ DatePicker.settings s ]
                ]
            , FormLayout.unsavedFlag [ FormLayout.settings s ] (Form.isDirty model.form)
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings s ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.href (Link.internal back), Button.settings s ] (t Cancel)
                , Button.view [ Button.primary, Button.submit, Button.loading busy, Button.settings s ]
                    (case model.mode of
                        Create ->
                            t CreateVehicle

                        Edit _ ->
                            t SaveChanges
                    )
                ]
            ]
        ]
