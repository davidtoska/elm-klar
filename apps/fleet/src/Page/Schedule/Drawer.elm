module Page.Schedule.Drawer exposing (Model, Msg, Out(..), dirty, failure, init, open, overlays, update)

{-| The shift drawer of the schedule (plan 5.3): a new shift (start and end from the gesture) or
an existing one by fields. Save posts or puts; the server's rules come back as field messages.
-}

import Api
import Api.Schedule as Schedule exposing (Shift)
import Context exposing (Context)
import Copy.Drivers as DriverWords
import Copy.Schedule as Words
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DateTimePicker as DateTimePicker
import Klar.Drawer as Drawer
import Klar.Layout as Layout
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.TimePicker as TimePicker
import Time
import Ui
import Ui.Discard as Discard
import Ui.Refused as Refused


type alias Model =
    { drawer : Drawer.State
    , question : ConfirmDialog.State
    , discard : ConfirmDialog.State
    , opened : Values
    , editing : Maybe Shift
    , driver : Select.State Int
    , vehicle : Select.State Int
    , start : DateTimePicker.State
    , end : DateTimePicker.State
    , kind : Select.State String
    , break : NumberInput.State
    , drivers : List ( Int, String )
    , vehicles : List ( Int, String )
    , busy : Bool
    , problem : Maybe Remote.Problem
    , openings : KlarApi.Keys
    , keys : KlarApi.Keys
    }


{-| What the fields hold, to know whether something is changed since the drawer opened.
-}
type alias Values =
    { driver : Maybe Int
    , vehicle : Maybe Int
    , start : ( Maybe Date.Date, Maybe TimePicker.Time )
    , end : ( Maybe Date.Date, Maybe TimePicker.Time )
    , kind : Maybe String
    , break : Maybe Float
    }


type Msg
    = DrawerMsg Drawer.Msg
    | DriverMsg (Select.Msg Int)
    | VehicleMsg (Select.Msg Int)
    | StartMsg DateTimePicker.Msg
    | EndMsg DateTimePicker.Msg
    | KindMsg (Select.Msg String)
    | BreakMsg NumberInput.Msg
    | Save
    | Cancel
    | DiscardMsg ConfirmDialog.Msg
    | Discard
    | Delete
    | KeepShift
    | QuestionMsg ConfirmDialog.Msg
    | ConfirmDelete
    | Focused
    | Saved (KlarApi.Reply Shift)
    | Deleted (KlarApi.Reply ())


{-| What the page learns: nothing, the drawer was closed without a change, or the server stored
or removed a shift.
-}
type Out
    = Quiet
    | Closed
    | Stored Shift
    | Removed


init : String -> Model
init seed =
    { drawer = Drawer.init "shift-drawer" |> Drawer.setInitialFocus [ "shift-driver" ]
    , question = ConfirmDialog.init "shift-delete-question"
    , discard = Discard.init "shift-discard"
    , opened = { driver = Nothing, vehicle = Nothing, start = ( Nothing, Nothing ), end = ( Nothing, Nothing ), kind = Nothing, break = Nothing }
    , editing = Nothing
    , driver = Select.init "shift-driver"
    , vehicle = Select.init "shift-vehicle"
    , start = DateTimePicker.init "shift-start"
    , end = DateTimePicker.init "shift-end"
    , kind = Select.init "shift-kind" |> Select.setValue (Just "regular")
    , break = NumberInput.init "shift-break" |> NumberInput.setValue (Just 30)
    , drivers = []
    , vehicles = []
    , busy = False
    , problem = Nothing
    , openings = KlarApi.keys seed
    , keys = KlarApi.keys seed
    }


{-| Open for a new shift (`Nothing`) or an existing one, with the people and cars to choose from.
-}
open : Context -> { drivers : List ( Int, String ), vehicles : List ( Int, String ) } -> Maybe Shift -> { driver : Maybe Int, start : Time.Posix, end : Time.Posix } -> Model -> ( Model, Cmd Msg )
open ctx choices editing prefill model =
    let
        zone =
            Settings.zone ctx.settings

        ( drawer, cmd ) =
            Drawer.open "schedule-grid" model.drawer

        moment t =
            Just (DateTimePicker.fromPosix zone t)

        ( openings, keys ) =
            KlarApi.newKeys model.openings

        fresh =
            { model
                | drawer = drawer
                , openings = openings
                , keys = keys
                , editing = editing
                , drivers = choices.drivers
                , vehicles = choices.vehicles
                , driver = Select.setValue (Maybe.map .driverId editing |> orElse prefill.driver) model.driver
                , vehicle = Select.setValue (Maybe.andThen .vehicleId editing) model.vehicle
                , start = DateTimePicker.setValue (moment prefill.start) model.start
                , end = DateTimePicker.setValue (moment prefill.end) model.end
                , kind = Select.setValue (Just (Maybe.map .kind editing |> Maybe.withDefault "regular")) model.kind
                , break = NumberInput.setValue (Just (Maybe.map (.breakMin >> toFloat) editing |> Maybe.withDefault 30)) model.break
                , busy = False
                , problem = Nothing
            }
    in
    ( { fresh | opened = valuesOf fresh }, Cmd.map DrawerMsg cmd )


valuesOf : Model -> Values
valuesOf model =
    let
        moment state =
            ( DateTimePicker.date state, DateTimePicker.time state )
    in
    { driver = Select.value model.driver
    , vehicle = Select.value model.vehicle
    , start = moment model.start
    , end = moment model.end
    , kind = Select.value model.kind
    , break = NumberInput.value model.break
    }


{-| The drawer is open and something in it is not as it was when it opened.
-}
dirty : Model -> Bool
dirty model =
    Drawer.isOpen model.drawer && valuesOf model /= model.opened


orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback first =
    case first of
        Just _ ->
            first

        Nothing ->
            fallback


failure : Msg -> Maybe Remote.Problem
failure msg =
    case msg of
        Saved reply ->
            Ui.errorOf (KlarApi.result reply)

        Deleted reply ->
            Ui.errorOf (KlarApi.result reply)

        _ ->
            Nothing


body : Context -> Model -> Maybe E.Value
body ctx model =
    let
        zone =
            Settings.zone ctx.settings

        millis state =
            DateTimePicker.value state |> Maybe.map (\dt -> Time.posixToMillis (DateTimePicker.toPosix zone dt))
    in
    case ( Select.value model.driver, millis model.start, millis model.end ) of
        ( Just driver, Just from, Just to ) ->
            Just
                (E.object
                    [ ( "version", E.int (Maybe.map .version model.editing |> Maybe.withDefault 0) )
                    , ( "driverId", E.int driver )
                    , ( "vehicleId", Select.value model.vehicle |> Maybe.map E.int |> Maybe.withDefault E.null )
                    , ( "startsAt", E.int from )
                    , ( "endsAt", E.int to )
                    , ( "kind", E.string (Select.value model.kind |> Maybe.withDefault "regular") )
                    , ( "breakMin", E.int (NumberInput.value model.break |> Maybe.map round |> Maybe.withDefault 0) )
                    , ( "note", E.string (Maybe.map .note model.editing |> Maybe.withDefault "") )
                    ]
                )

        _ ->
            Nothing


{-| What is not filled in, as the server says it: a refusal with a text per field.
-}
missing : Context -> Model -> Remote.Problem
missing ctx model =
    let
        named name word absent =
            if absent then
                Just ( name, E.string (Words.word ctx.locale word) )

            else
                Nothing

        absentFields =
            List.filterMap identity
                [ named "driverId" "chooseDriver" (Select.value model.driver == Nothing)
                , named "startsAt" "enterTime" (DateTimePicker.value model.start == Nothing)
                , named "endsAt" "enterTime" (DateTimePicker.value model.end == Nothing)
                ]
    in
    Remote.problem Remote.validation
        |> Remote.withDetail (Words.word ctx.locale "fillIn")
        |> Remote.withBody (E.object [ ( "fields", E.object absentFields ) ])


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx msg model =
    case msg of
        DrawerMsg inner ->
            Drawer.update inner model.drawer |> (\( d, c ) -> ( { model | drawer = d }, Cmd.map DrawerMsg c, Quiet ))

        DriverMsg inner ->
            Select.update inner model.driver |> (\( s, c ) -> ( { model | driver = s }, Cmd.map DriverMsg c, Quiet ))

        VehicleMsg inner ->
            Select.update inner model.vehicle |> (\( s, c ) -> ( { model | vehicle = s }, Cmd.map VehicleMsg c, Quiet ))

        KindMsg inner ->
            Select.update inner model.kind |> (\( s, c ) -> ( { model | kind = s }, Cmd.map KindMsg c, Quiet ))

        StartMsg inner ->
            DateTimePicker.update inner model.start |> (\( s, c ) -> ( { model | start = s }, Cmd.map StartMsg c, Quiet ))

        EndMsg inner ->
            DateTimePicker.update inner model.end |> (\( s, c ) -> ( { model | end = s }, Cmd.map EndMsg c, Quiet ))

        BreakMsg inner ->
            NumberInput.update inner model.break |> (\( s, c ) -> ( { model | break = s }, Cmd.map BreakMsg c, Quiet ))

        Cancel ->
            if model.busy then
                ( model, Cmd.none, Quiet )

            else if dirty model then
                Discard.ask DiscardMsg model.discard |> (\( d, c ) -> ( { model | discard = d }, c, Quiet ))

            else
                closed model

        DiscardMsg inner ->
            ConfirmDialog.update inner model.discard |> (\( d, c ) -> ( { model | discard = d }, Cmd.map DiscardMsg c, Quiet ))

        Discard ->
            closed { model | discard = Tuple.first (ConfirmDialog.close model.discard) }

        Save ->
            case ( body ctx model, model.busy ) of
                ( _, True ) ->
                    ( model, Cmd.none, Quiet )

                ( Nothing, False ) ->
                    let
                        problem =
                            missing ctx model
                    in
                    ( { model | problem = Just problem }, focusField model problem, Quiet )

                ( Just value, False ) ->
                    let
                        ( method, path ) =
                            case model.editing of
                                Just shift ->
                                    ( "PUT", "/api/shifts/" ++ String.fromInt shift.id )

                                Nothing ->
                                    ( "POST", "/api/shifts" )

                        ( keys, cmd ) =
                            Api.write ctx.locale { method = method, url = path, body = Just value } Schedule.shiftDecoder Saved model.keys
                    in
                    ( { model | busy = True, problem = Nothing, keys = keys }, cmd, Quiet )

        Focused ->
            ( model, Cmd.none, Quiet )

        Delete ->
            ConfirmDialog.open "shift-delete" model.question |> (\( q, c ) -> ( { model | question = q, problem = Nothing }, Cmd.map QuestionMsg c, Quiet ))

        QuestionMsg inner ->
            ConfirmDialog.update inner model.question |> (\( q, c ) -> ( { model | question = q }, Cmd.map QuestionMsg c, Quiet ))

        KeepShift ->
            if ConfirmDialog.isBusy model.question then
                ( model, Cmd.none, Quiet )

            else
                ConfirmDialog.close model.question |> (\( q, c ) -> ( { model | question = q }, Cmd.map QuestionMsg c, Quiet ))

        ConfirmDelete ->
            case model.editing of
                Just shift ->
                    let
                        ( keys, cmd ) =
                            Api.write ctx.locale
                                { method = "DELETE"
                                , url = "/api/shifts/" ++ String.fromInt shift.id ++ "?version=" ++ String.fromInt shift.version
                                , body = Nothing
                                }
                                (D.succeed ())
                                Deleted
                                model.keys
                    in
                    ( { model | busy = True, question = ConfirmDialog.setBusy model.question, keys = keys }, cmd, Quiet )

                Nothing ->
                    ( model, Cmd.none, Quiet )

        Saved reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok shift ) ->
                    let
                        ( drawer, cmd ) =
                            Drawer.close model.drawer
                    in
                    ( { model | drawer = drawer, busy = False, keys = keys }, Cmd.map DrawerMsg cmd, Stored shift )

                ( keys, Err f ) ->
                    ( { model | busy = False, problem = Just f, keys = keys }, focusField model f, Quiet )

        Deleted reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok () ) ->
                    let
                        ( drawer, cmd ) =
                            Drawer.close model.drawer

                        ( question, asked ) =
                            ConfirmDialog.close model.question
                    in
                    ( { model | drawer = drawer, question = question, busy = False, keys = keys }, Cmd.batch [ Cmd.map QuestionMsg asked, Cmd.map DrawerMsg cmd ], Removed )

                ( keys, Err f ) ->
                    ( { model | busy = False, question = ConfirmDialog.setFailed f model.question, keys = keys }, Cmd.none, Quiet )


closed : Model -> ( Model, Cmd Msg, Out )
closed model =
    Drawer.close model.drawer |> (\( d, c ) -> ( { model | drawer = d, problem = Nothing }, Cmd.map DrawerMsg c, Closed ))


{-| The first field that is refused. A moment is a date and a time: the focus goes to the part that is
missing, or to the date when both stand.
-}
focusField : Model -> Remote.Problem -> Cmd Msg
focusField model =
    let
        part id state =
            if DateTimePicker.date state /= Nothing && DateTimePicker.time state == Nothing then
                id ++ "-time"

            else
                id ++ "-date"
    in
    Refused.focus
        [ ( "driverId", "shift-driver" )
        , ( "startsAt", part "shift-start" model.start )
        , ( "endsAt", part "shift-end" model.end )
        , ( "vehicleId", "shift-vehicle" )
        , ( "kind", "shift-kind" )
        , ( "breakMin", "shift-break" )
        ]
        Focused


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        word =
            Words.word ctx.locale

        field name =
            model.problem |> Maybe.andThen (\f -> Dict.get name (KlarApi.fields f))

        general =
            case model.problem of
                Just f ->
                    if Dict.isEmpty (KlarApi.fields f) then
                        Ui.failureAlert ctx.settings f

                    else
                        Html.text ""

                Nothing ->
                    Html.text ""
    in
    [ Drawer.view DrawerMsg
        [ Drawer.medium
        , Drawer.busy model.busy
        , Drawer.onRequestClose Cancel
        , Drawer.footer
            [ Button.view [ Button.secondary, Button.id "shift-cancel", Button.onClick Cancel, Button.settings ctx.settings ] (word "cancel")
            , Button.view [ Button.primary, Button.id "shift-save", Button.onClick Save, Button.loading model.busy, Button.settings ctx.settings ] (word "save")
            ]
        , case model.editing of
            Just _ ->
                Drawer.footerStart [ Button.view [ Button.danger, Button.id "shift-delete", Button.onClick Delete, Button.settings ctx.settings ] (word "delete") ]

            Nothing ->
                Drawer.footerStart []
        , Drawer.settings ctx.settings
        ]
        model.drawer
        (word
            (if model.editing == Nothing then
                "newShift"

             else
                "editShift"
            )
        )
        [ Layout.stack [ Layout.gap 3 ]
            [ general
            , Select.view DriverMsg
                [ Select.label (word "driver")
                , Select.required
                , Select.options (List.map (\( id, name ) -> Select.option id name) model.drivers)
                , Select.errorMaybe (field "driverId")
                , Select.settings ctx.settings
                ]
                model.driver
            , DateTimePicker.view StartMsg
                [ DateTimePicker.label (word "starts")
                , DateTimePicker.required
                , DateTimePicker.step 15
                , DateTimePicker.errorMaybe (field "startsAt")
                , DateTimePicker.settings ctx.settings
                ]
                model.start
            , DateTimePicker.view EndMsg
                [ DateTimePicker.label (word "ends")
                , DateTimePicker.required
                , DateTimePicker.step 15
                , DateTimePicker.errorMaybe (field "endsAt")
                , DateTimePicker.settings ctx.settings
                ]
                model.end
            , Select.view VehicleMsg
                [ Select.label (word "vehicle")
                , Select.clearable
                , Select.placeholder (word "noVehicle")
                , Select.options (List.map (\( id, plate ) -> Select.option id plate) model.vehicles)
                , Select.errorMaybe (field "vehicleId")
                , Select.settings ctx.settings
                ]
                model.vehicle
            , Select.view KindMsg
                [ Select.label (word "kind")
                , Select.options (List.map (\k -> Select.option k (DriverWords.shiftKind ctx.locale k)) [ "regular", "standby", "overtime" ])
                , Select.errorMaybe (field "kind")
                , Select.settings ctx.settings
                ]
                model.kind
            , NumberInput.view BreakMsg
                [ NumberInput.label (word "break")
                , NumberInput.min 0
                , NumberInput.max 240
                , NumberInput.step 5
                , NumberInput.suffixText "min"
                , NumberInput.errorMaybe (field "breakMin")
                , NumberInput.settings ctx.settings
                ]
                model.break
            ]
        ]
    , ConfirmDialog.view QuestionMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message
            (model.editing
                |> Maybe.map (\s -> s.driverName ++ ", " ++ Settings.dateTime ctx.settings (Time.millisToPosix s.startsAt) ++ " - " ++ Settings.time ctx.settings (Time.millisToPosix s.endsAt))
                |> Maybe.withDefault ""
            )
        , ConfirmDialog.consequences [ word "deleteBody" ]
        , ConfirmDialog.confirmLabel (word "delete")
        , ConfirmDialog.onConfirm ConfirmDelete
        , ConfirmDialog.onCancel KeepShift
        , ConfirmDialog.settings ctx.settings
        ]
        model.question
        (word "deleteTitle")
    , Discard.view ctx DiscardMsg Discard model.discard
    ]
