module Page.Exceptions.Forms exposing (Model, Msg, body, chosen, focus, init, ready, reset, setFields, update, view, windowProblem)

{-| The resolution forms of the detail pane (plan 5.4): a `Radio` of the resolutions the record
allows (an unavailable one says why) and, under it, the fields of the chosen one: a day and a
window for a new attempt, a note, the route that takes a stop, a driver and a vehicle for a
change of crew, an amount for a credit.
-}

import Api.Exceptions exposing (Crew, Detail)
import Context exposing (Context)
import Copy.Exceptions as Words
import Copy.OrderPage as OrderWords
import Copy.Sequence as SequenceWords
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Radio as Radio
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.TimePicker as TimePicker
import Page.Exceptions.Rescue as Rescue
import Ui
import Ui.Refused as Refused


type alias Model =
    { choice : Maybe String
    , note : String
    , dueOn : DatePicker.State
    , from : TimePicker.State
    , to : TimePicker.State
    , target : Select.State Int
    , driver : Select.State Int
    , vehicle : Select.State Int
    , amount : String
    , rescue : Rescue.Model
    , fields : Dict String String
    }


type Msg
    = Choose String
    | NoteInput String
    | DueMsg DatePicker.Msg
    | FromMsg TimePicker.Msg
    | ToMsg TimePicker.Msg
    | TargetMsg (Select.Msg Int)
    | DriverMsg (Select.Msg Int)
    | VehicleMsg (Select.Msg Int)
    | AmountInput String
    | RescueMsg Rescue.Msg


init : Model
init =
    { choice = Nothing
    , note = ""
    , dueOn = DatePicker.init "exception-day"
    , from = TimePicker.init "exception-from"
    , to = TimePicker.init "exception-to"
    , target = Select.init "exception-target"
    , driver = Select.init "exception-driver"
    , vehicle = Select.init "exception-vehicle"
    , amount = ""
    , rescue = Rescue.init []
    , fields = Dict.empty
    }


{-| A freshly loaded exception: the first resolution that can be made is chosen, and a new attempt
starts on the next day with the window the order has.
-}
reset : Context -> Detail -> Model
reset ctx detail =
    let
        tomorrow =
            Date.fromPosix (Settings.zone ctx.settings) ctx.now |> Date.addDays 1

        window order =
            ( order.windowFromMin, order.windowToMin )

        ( from, to ) =
            detail.order |> Maybe.map window |> Maybe.withDefault ( 480, 720 )
    in
    { init
        | choice =
            if String.isEmpty detail.default then
                Nothing

            else
                Just detail.default
        , dueOn = DatePicker.setValue (Just tomorrow) init.dueOn
        , from = TimePicker.setValue (Just (TimePicker.fromMinutes from)) init.from
        , rescue = Rescue.init detail.remaining
        , to = TimePicker.setValue (Just (TimePicker.fromMinutes to)) init.to
    }


setFields : Dict String String -> Model -> Model
setFields fields model =
    { model | fields = fields }


{-| Where a refused resolution is put right.
-}
focus : msg -> Remote.Problem -> Cmd msg
focus =
    Refused.focus
        [ ( "resolution", "exception-resolution" )
        , ( "dueOn", "exception-day" )
        , ( "windowFromMin", "exception-from" )
        , ( "windowToMin", "exception-to" )
        , ( "routeId", "exception-target" )
        , ( "driverId", "exception-driver" )
        , ( "vehicleId", "exception-vehicle" )
        , ( "amountMinor", "exception-amount" )
        , ( "note", "exception-note" )
        ]


chosen : Model -> Maybe String
chosen model =
    model.choice


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        clean m =
            { m | fields = Dict.empty }

        settled value before after names =
            Refused.settled value before after names model.fields
    in
    case msg of
        Choose code ->
            ( clean { model | choice = Just code }, Cmd.none )

        NoteInput text ->
            ( clean { model | note = text }, Cmd.none )

        AmountInput text ->
            ( clean { model | amount = text }, Cmd.none )

        RescueMsg inner ->
            Rescue.update inner model.rescue |> Tuple.mapBoth (\s -> { model | rescue = s, fields = settled Rescue.routes model.rescue s [ "moves" ] }) (Cmd.map RescueMsg)

        DueMsg inner ->
            DatePicker.update inner model.dueOn |> Tuple.mapBoth (\s -> { model | dueOn = s, fields = settled DatePicker.value model.dueOn s [ "dueOn" ] }) (Cmd.map DueMsg)

        FromMsg inner ->
            TimePicker.update inner model.from |> Tuple.mapBoth (\s -> { model | from = s, fields = settled TimePicker.value model.from s [ "windowFromMin", "windowToMin" ] }) (Cmd.map FromMsg)

        ToMsg inner ->
            TimePicker.update inner model.to |> Tuple.mapBoth (\s -> { model | to = s, fields = settled TimePicker.value model.to s [ "windowFromMin", "windowToMin" ] }) (Cmd.map ToMsg)

        TargetMsg inner ->
            Select.update inner model.target |> Tuple.mapBoth (\s -> { model | target = s, fields = settled Select.value model.target s [ "routeId" ] }) (Cmd.map TargetMsg)

        DriverMsg inner ->
            Select.update inner model.driver |> Tuple.mapBoth (\s -> { model | driver = s, fields = settled Select.value model.driver s [ "driverId" ] }) (Cmd.map DriverMsg)

        VehicleMsg inner ->
            Select.update inner model.vehicle |> Tuple.mapBoth (\s -> { model | vehicle = s, fields = settled Select.value model.vehicle s [ "vehicleId" ] }) (Cmd.map VehicleMsg)


{-| Why a new attempt's window cannot be sent, said at the field; the depot's hours are the server's.
-}
windowProblem : Locale -> Model -> Maybe String
windowProblem locale model =
    if TimePicker.value model.from /= Nothing && TimePicker.value model.to /= Nothing && minutes model.to - minutes model.from < 30 then
        Just (OrderWords.windowTooShort locale)

    else
        Nothing


{-| An amount that cannot be read, once something is written.
-}
amountProblem : Locale -> Model -> Maybe String
amountProblem locale model =
    if String.trim model.amount /= "" && amountMinor model == Nothing then
        Just (Words.word locale "amountUnread")

    else
        Nothing


minutes : TimePicker.State -> Int
minutes picker =
    TimePicker.value picker |> Maybe.map TimePicker.toMinutes |> Maybe.withDefault 0


amountMinor : Model -> Maybe Int
amountMinor model =
    String.toFloat (String.replace "," "." (String.trim model.amount))
        |> Maybe.map (\x -> round (x * 100))
        |> Maybe.andThen
            (\n ->
                if n > 0 then
                    Just n

                else
                    Nothing
            )


{-| Whether the chosen resolution has what it needs; the server checks again.
-}
ready : Model -> Bool
ready model =
    case model.choice of
        Nothing ->
            False

        Just "newAttempt" ->
            DatePicker.value model.dueOn /= Nothing && TimePicker.value model.from /= Nothing && TimePicker.value model.to /= Nothing && windowProblem Locale.en model == Nothing

        Just "hold" ->
            String.trim model.note /= ""

        Just "noted" ->
            String.trim model.note /= ""

        Just "credit" ->
            String.trim model.note /= "" && amountMinor model /= Nothing

        Just "moveStop" ->
            Select.value model.target /= Nothing

        Just "rescue" ->
            Rescue.ready model.rescue

        Just "reassign" ->
            Select.value model.driver /= Nothing || Select.value model.vehicle /= Nothing

        Just _ ->
            True


{-| The request body of the chosen resolution.
-}
body : Int -> Model -> E.Value
body version model =
    let
        choice =
            Maybe.withDefault "" model.choice

        optionalId select name =
            Select.value select |> Maybe.map (\id -> [ ( name, E.int id ) ]) |> Maybe.withDefault []
    in
    E.object
        (( "version", E.int version )
            :: ( "resolution", E.string choice )
            :: ( "note", E.string (String.trim model.note) )
            :: (case choice of
                    "newAttempt" ->
                        [ ( "dueOn", E.string (DatePicker.value model.dueOn |> Maybe.map Date.toIso |> Maybe.withDefault "") )
                        , ( "windowFromMin", E.int (minutes model.from) )
                        , ( "windowToMin", E.int (minutes model.to) )
                        ]

                    "moveStop" ->
                        optionalId model.target "routeId"

                    "rescue" ->
                        [ ( "moves", Rescue.moves model.rescue ) ]

                    "reassign" ->
                        optionalId model.driver "driverId" ++ optionalId model.vehicle "vehicleId"

                    "credit" ->
                        [ ( "amountMinor", E.int (Maybe.withDefault 0 (amountMinor model)) ) ]

                    _ ->
                        []
               )
        )


crewOptions : Locale -> List Crew -> List (Select.Option Int)
crewOptions locale crew =
    List.map
        (\c ->
            let
                option =
                    Select.option c.id c.name
            in
            if c.free then
                option

            else
                option |> Select.withDescription (SequenceWords.crewReason locale c) |> Select.disabledOption
        )
        crew


{-| The server's message, or the client's own.
-}
firstOf : Maybe a -> Maybe a -> Maybe a
firstOf first second =
    if first == Nothing then
        second

    else
        first


view : Context -> Detail -> Model -> Html Msg
view ctx detail model =
    let
        locale =
            ctx.locale

        error name =
            Dict.get name model.fields

        radio =
            Radio.view
                [ Radio.label (Words.word locale "resolution")
                , Radio.id "exception-resolution"
                , Radio.options
                    (List.map
                        (\o ->
                            let
                                option =
                                    Radio.option o.code (Words.resolutionName locale o.code)
                            in
                            if o.enabled then
                                option

                            else
                                option |> Radio.withDescription o.reason |> Radio.disabledOption
                        )
                        detail.resolutions
                    )
                , Radio.selected model.choice
                , Radio.onChange Choose
                , Radio.errorMaybe (error "resolution")
                ]

        noteArea required =
            TextArea.view
                ([ TextArea.label (Words.word locale "note")
                 , TextArea.id "exception-note"
                 , TextArea.value model.note
                 , TextArea.onInput NoteInput
                 , TextArea.rows 3
                 , TextArea.errorMaybe (error "note")
                 , TextArea.settings ctx.settings
                 ]
                    ++ (if required then
                            [ TextArea.required ]

                        else
                            []
                       )
                )

        timeField name label picker problem toMsg =
            TimePicker.view toMsg
                [ TimePicker.label label
                , TimePicker.required
                , TimePicker.step 15
                , TimePicker.settings ctx.settings
                , TimePicker.errorMaybe (firstOf (error name) problem)
                ]
                picker

        fields =
            case model.choice of
                Just "newAttempt" ->
                    [ DatePicker.view DueMsg
                        [ DatePicker.label (Words.word locale "date")
                        , DatePicker.required
                        , DatePicker.min (Date.fromPosix (Settings.zone ctx.settings) ctx.now)
                        , DatePicker.settings ctx.settings
                        , DatePicker.errorMaybe (error "dueOn")
                        ]
                        model.dueOn
                    , Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignStart ]
                        [ timeField "windowFromMin" (Words.word locale "from") model.from Nothing FromMsg
                        , timeField "windowToMin" (Words.word locale "to") model.to (windowProblem locale model) ToMsg
                        ]
                    ]

                Just "returnToSender" ->
                    [ noteArea False ]

                Just "hold" ->
                    [ noteArea True ]

                Just "noted" ->
                    [ noteArea True ]

                Just "credit" ->
                    [ TextInput.view
                        [ TextInput.label (Words.word locale "amount")
                        , TextInput.id "exception-amount"
                        , TextInput.value model.amount
                        , TextInput.onInput AmountInput
                        , TextInput.required
                        , TextInput.errorMaybe (firstOf (error "amountMinor") (amountProblem locale model))
                        , TextInput.settings ctx.settings
                        ]
                    , noteArea True
                    ]

                Just "moveStop" ->
                    [ Select.view TargetMsg
                        [ Select.label (Words.word locale "target")
                        , Select.options (List.map (\t -> Select.option t.id t.code |> Select.withMeta (Ui.kg ctx.settings (t.freeG // 1000))) detail.targets)
                        , Select.required
                        , Select.errorMaybe (error "routeId")
                        , Select.settings ctx.settings
                        ]
                        model.target
                    ]

                Just "reassign" ->
                    [ Select.view DriverMsg
                        [ Select.label (Words.word locale "driver")
                        , Select.options (crewOptions locale detail.drivers)
                        , Select.clearable
                        , Select.errorMaybe (error "driverId")
                        , Select.settings ctx.settings
                        ]
                        model.driver
                    , Select.view VehicleMsg
                        [ Select.label (Words.word locale "vehicle")
                        , Select.options (crewOptions locale detail.vehicles)
                        , Select.clearable
                        , Select.errorMaybe (error "vehicleId")
                        , Select.settings ctx.settings
                        ]
                        model.vehicle
                    ]

                Just "informRecipient" ->
                    [ Text.caption (Words.word locale "message"), Text.paragraph detail.message ]

                Just "resequence" ->
                    [ Text.paragraph (Words.word locale "sequenceHint")
                    , case detail.row.routeId of
                        Just id ->
                            Link.view [ Link.id "exception-sequence", Link.settings ctx.settings ]
                                (Link.internal ("/routes/" ++ String.fromInt id ++ "/sequence"))
                                (Words.word locale "openSequence")

                        Nothing ->
                            Html.text ""
                    ]

                Just "rescue" ->
                    List.map (Html.map RescueMsg) (Rescue.view ctx detail.remaining detail.targets (error "moves") model.rescue)

                Just "cancelRoute" ->
                    [ Text.paragraph (Words.word locale "cancelHint") ]

                _ ->
                    []
    in
    Layout.stack [ Layout.gap 3 ] (radio :: fields)
