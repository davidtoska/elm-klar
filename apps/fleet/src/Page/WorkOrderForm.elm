module Page.WorkOrderForm exposing
    ( Mode(..)
    , Model
    , Msg
    , Prefill
    , dirty
    , failure
    , init
    , saved
    , update
    , view
    )

{-| Create and edit a work order (plan screen 24): the fields, the lines as repeating rows
(`Spec.rows`) with a total under them (`Money.sum`), the save with its Idempotency-Key, a server
message on the field or the line row that caused it, and a stale version (409). "Book workshop"
from a due plan opens it with the vehicle, the plan and the title filled in.
-}

import Api exposing (Failure)
import Api.Vehicles as Vehicles
import Api.WorkOrders as WorkOrders exposing (Detail)
import Context exposing (Context)
import Copy.WorkOrders as Words
import Html exposing (Html)
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Money as Money
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.WorkOrderForm.Declaration as Declaration exposing (LineFields, fields, form)
import Ui
import Ui.Detail as Detail
import Ui.FormFrame as FormFrame


type alias Prefill =
    { vehicle : Maybe Int, plan : Maybe Int, title : String }


type Mode
    = Create Prefill
    | Edit Int


type alias Model =
    { mode : Mode
    , form : Form.State ()
    , base : Remote Detail
    , vehicles : Remote (List Vehicles.Row)
    , stale : Bool
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    }


type Msg
    = FormMsg Form.Msg
    | GotDetail (Result Failure Detail)
    | RetryDetail
    | GotVehicles (Result Failure (List Vehicles.Row))
    | RetryVehicles
    | Save
    | Saved Submission.Ticket (Result Failure Detail)
    | TakeLatest
    | Focused


init : String -> Mode -> ( Model, Cmd Msg )
init seed mode =
    let
        blank =
            Form.markClean (Form.init form)
    in
    ( { mode = mode
      , form =
            case mode of
                Create pre ->
                    blank
                        |> Form.set fields.vehicle pre.vehicle
                        |> Form.set fields.title pre.title
                        |> Form.set fields.kind
                            (Just
                                (if pre.plan == Nothing then
                                    "repair"

                                 else
                                    "planned"
                                )
                            )
                        |> Form.markClean

                Edit _ ->
                    blank
      , base =
            case mode of
                Create _ ->
                    Remote.NotAsked

                Edit _ ->
                    Remote.Loading
      , vehicles = Remote.Loading
      , stale = False
      , attempt = Nothing
      , seed = seed
      , counter = 0
      }
    , Cmd.batch
        [ loadVehicles
        , case mode of
            Create _ ->
                Cmd.none

            Edit id ->
                loadDetail id
        ]
    )


loadVehicles : Cmd Msg
loadVehicles =
    Api.get "/api/vehicles?pageSize=100" (Api.itemsDecoder Vehicles.rowDecoder) GotVehicles


loadDetail : Int -> Cmd Msg
loadDetail id =
    Api.get ("/api/work-orders/" ++ String.fromInt id) WorkOrders.detailDecoder GotDetail


submitting : Model -> Bool
submitting model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


dirty : Model -> Bool
dirty model =
    Form.isDirty model.form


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

        GotVehicles (Err f) ->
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
                Klar.focus (Form.domId fields.kind) Focused

              else
                Cmd.none
            )

        GotDetail (Err f) ->
            ( { model | base = Remote.settle model.base (Err (Api.failureProblem f)) }, Cmd.none )

        RetryDetail ->
            reload model

        Focused ->
            ( model, Cmd.none )

        TakeLatest ->
            reload model

        GotVehicles result ->
            ( { model | vehicles = Remote.settle model.vehicles (Result.mapError Api.failureProblem result) }, Cmd.none )

        RetryVehicles ->
            ( { model | vehicles = Remote.refresh model.vehicles }, loadVehicles )

        Save ->
            if submitting model then
                ( model, Cmd.none )

            else
                save ctx model

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\d -> Words.saved ctx.locale d.row.number) |> Result.mapError Api.submissionError)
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
                        ( { answered | stale = True }, Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "workorder-conflict-alert" Focused ] )

                    else
                        ( { answered | stale = False }, Cmd.map FormMsg cmd )


reload : Model -> ( Model, Cmd Msg )
reload model =
    case model.mode of
        Edit id ->
            ( { model | base = Remote.refresh model.base }, loadDetail id )

        Create _ ->
            ( model, Cmd.none )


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

                        Create _ ->
                            Nothing

                body =
                    case ( model.mode, Declaration.encode version request.values ) of
                        ( Create { plan }, encoded ) ->
                            withPlan plan encoded

                        ( Edit _, encoded ) ->
                            encoded

                ( key, remembered ) =
                    Ui.attemptKey (model.seed ++ "-workorder-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)

                ( method, path ) =
                    case model.mode of
                        Edit id ->
                            ( "PUT", "/api/work-orders/" ++ String.fromInt id )

                        Create _ ->
                            ( "POST", "/api/work-orders" )
            in
            ( { next | attempt = remembered, counter = model.counter + 1 }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Api.send method path (Just key) (Just body) WorkOrders.detailDecoder (Saved request.ticket)
                ]
            )


{-| A work order booked from a plan names the plan, so that finishing it moves the plan on.
-}
withPlan : Maybe Int -> E.Value -> E.Value
withPlan plan encoded =
    case ( plan, D.decodeValue (D.keyValuePairs D.value) encoded ) of
        ( Just id, Ok pairs ) ->
            E.object (( "planId", E.int id ) :: pairs)

        _ ->
            encoded


view : Context -> Model -> Html Msg
view ctx model =
    let
        locale =
            ctx.locale

        ( title, back ) =
            case model.mode of
                Create _ ->
                    ( Words.word locale "new", "/maintenance" )

                Edit id ->
                    ( Words.word locale "edit" ++ (Remote.toMaybe model.base |> Maybe.map (\d -> " " ++ d.row.number) |> Maybe.withDefault ""), "/work-orders/" ++ String.fromInt id )
    in
    FormFrame.frame { title = title, back = { href = back, label = Words.word locale "cancel" } }
        (case model.mode of
            Create _ ->
                [ formView ctx model back ]

            Edit _ ->
                RemoteView.view [ RemoteView.id "workorder-form-load", RemoteView.onRetry RetryDetail, RemoteView.settings ctx.settings ]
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

        word =
            Words.word locale

        bound =
            Form.bind locale FormMsg form model.form

        busy =
            submitting model

        vehicles =
            Remote.map (List.map (\v -> Select.option v.id v.plate)) model.vehicles

        kinds =
            Remote.Loaded (List.map (\code -> Select.option code (Words.kindName locale code)) [ "planned", "repair", "inspection" ])

        isCreate =
            case model.mode of
                Create _ ->
                    True

                Edit _ ->
                    False
    in
    Layout.stack [ Layout.gap 4 ]
        [ if model.stale then
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.polite
                , Alert.id "workorder-conflict-alert"
                , Alert.title (word "conflictTitle")
                , Alert.actions [ Button.view [ Button.secondary, Button.small, Button.id "workorder-take-latest", Button.onClick TakeLatest, Button.settings s ] (word "takeLatest") ]
                , Alert.settings s
                ]
                (word "conflictBody")

          else
            Html.text ""
        , FormLayout.view [ FormLayout.id "workorder-form", FormLayout.settings s, FormLayout.onSubmit Save, FormLayout.saving busy ]
            [ Form.summary bound
            , FormLayout.section (word "detailsSection")
                ""
                [ FormLayout.grid 2
                    ((if isCreate then
                        [ Form.select bound fields.vehicle vehicles [ Select.onRetry RetryVehicles, Select.settings s ] ]

                      else
                        []
                     )
                        ++ [ Form.select bound fields.kind kinds [ Select.settings s ]
                           , FormLayout.fullRow (Form.textInput bound fields.title [ TextInput.settings s ])
                           , Form.datePicker bound fields.dueOn [ DatePicker.settings s ]
                           , Form.textInput bound fields.workshop [ TextInput.settings s ]
                           , FormLayout.fullRow (Form.textInput bound fields.note [ TextInput.settings s ])
                           ]
                    )
                ]
            , FormLayout.section (word "scheduleSection")
                ""
                [ FormLayout.grid 2
                    [ Form.datePicker bound fields.fromOn [ DatePicker.settings s ]
                    , Form.datePicker bound fields.toOn [ DatePicker.settings s ]
                    ]
                ]
            , FormLayout.section (word "linesSection")
                (word "linesHint")
                (List.indexedMap (lineCard ctx model bound) (Form.rowFields fields.lines model.form)
                    ++ [ Form.addRow bound fields.lines [ Button.secondary, Button.id "workorder-add-line" ] (word "addLine")
                       , Html.p [ Html.Attributes.id "workorder-total" ] [ Html.text (word "total" ++ ": " ++ Detail.money ctx (total model)) ]
                       ]
                )
            , FormLayout.unsavedFlag [ FormLayout.settings s ] (Form.isDirty model.form)
            , FormFrame.actions
                { settings = s
                , busy = busy
                , submission = Form.submission model.form
                , onRetry = Save
                , cancelHref = back
                , cancelLabel = word "cancel"
                , saveLabel =
                    case model.mode of
                        Edit _ ->
                            word "save"

                        Create _ ->
                            word "create"
                }
            ]
        ]


{-| The sum of every line's amount, in øre (`Money.sum` over the lines).
-}
total : Model -> Int
total model =
    Form.rowFields fields.lines model.form
        |> List.filterMap
            (\row ->
                Money.fromMinor Money.nok (Declaration.lineTotal (Form.get row.qty model.form) (Form.get row.unit model.form))
            )
        |> Money.sum Money.nok
        |> Result.map Money.toMinor
        |> Result.withDefault 0


lineCard : Context -> Model -> Form.View Msg -> Int -> LineFields -> Html Msg
lineCard ctx model bound i row =
    let
        s =
            ctx.settings

        word =
            Words.word ctx.locale
    in
    Card.view [ Card.title (word "line" ++ " " ++ String.fromInt (i + 1)), Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ FormLayout.grid 3
                [ Form.textInput bound row.description [ TextInput.settings s ]
                , Form.numberInput bound row.qty [ NumberInput.settings s ]
                , Form.moneyInput bound row.unit [ MoneyInput.settings s ]
                ]
            , Html.p [] [ Html.text (word "lineTotal" ++ ": " ++ Detail.money ctx (Declaration.lineTotal (Form.get row.qty model.form) (Form.get row.unit model.form))) ]
            , Form.removeRow bound fields.lines i [ Button.danger, Button.small ]
            ]
        ]
