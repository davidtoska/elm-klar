module Page.Driver.Absence exposing (Model, Msg, dirty, failure, init, open, overlays, update)

{-| "Register absence" on the driver page (plan 5.3): a `Modal` with a `Calendar.initRange`, the
kind and a note. "Continue" asks the server what the absence would hit; the answer is shown in the
`ConfirmDialog` as its consequences (shifts cancelled, routes that lose their driver, routes that
open a `driverAbsent` exception); only its confirmation saves.
-}

import Api exposing (Failure)
import Api.Drivers as Drivers exposing (Impact, Saved)
import Context exposing (Context)
import Copy.Drivers as Words
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay as Overlay
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Ui
import Ui.Discard as Discard


type alias Model =
    { driverId : Int
    , driverName : String
    , seed : String
    , counter : Int
    , attempt : Ui.Attempt
    , modal : Modal.State
    , calendar : Calendar.State
    , kind : Select.State String
    , note : String
    , dialog : ConfirmDialog.State
    , discard : ConfirmDialog.State
    , impact : Maybe Impact
    , checking : Bool
    , problem : Maybe Failure
    }


type Msg
    = ModalMsg Modal.Msg
    | CalendarMsg Calendar.Msg
    | KindMsg (Select.Msg String)
    | NoteInput String
    | Cancel
    | DiscardMsg ConfirmDialog.Msg
    | Discard
    | Continue
    | GotImpact (Result Failure Impact)
    | DialogMsg ConfirmDialog.Msg
    | CancelDialog
    | Confirm
    | Saved (Result Failure Saved)


init : String -> Model
init seed =
    { driverId = 0
    , driverName = ""
    , seed = seed
    , counter = 0
    , attempt = Nothing
    , modal = Modal.init "driver-absence-modal" |> Modal.setInitialFocus [ "driver-absence-kind" ]
    , calendar = Calendar.initRange "driver-absence-calendar"
    , kind = Select.init "driver-absence-kind" |> Select.setValue (Just "vacation")
    , note = ""
    , dialog = ConfirmDialog.init "driver-absence-confirm"
    , discard = Discard.init "driver-absence-discard"
    , impact = Nothing
    , checking = False
    , problem = Nothing
    }


{-| The page's button opened the modal for this driver, with the calendar on today.
-}
open : Context -> Int -> String -> Model -> ( Model, Cmd Msg )
open ctx driverId name model =
    let
        ( modal, cmd ) =
            Modal.open "driver-absence" model.modal

        today =
            Date.fromPosix (Settings.zone ctx.settings) ctx.now
    in
    ( { model
        | driverId = driverId
        , driverName = name
        , modal = modal
        , calendar = Calendar.initRange "driver-absence-calendar" |> Calendar.setToday today |> Calendar.showDate today
        , kind = Select.setValue (Just "vacation") model.kind
        , note = ""
        , impact = Nothing
        , checking = False
        , problem = Nothing
        , attempt = Nothing
      }
    , Cmd.map ModalMsg cmd
    )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotImpact (Err f) ->
            Just f

        Saved (Err f) ->
            if f.status == 401 then
                Just f

            else
                Nothing

        _ ->
            Nothing


chosen : Model -> Maybe ( String, String )
chosen model =
    Calendar.range model.calendar |> Maybe.map (\( a, b ) -> ( Date.toIso a, Date.toIso b ))


closed : Model -> ( Model, Cmd Msg, Maybe Saved )
closed model =
    Modal.close model.modal |> (\( m, c ) -> ( { model | modal = m }, Cmd.map ModalMsg c, Nothing ))


{-| Days, a kind or a note are chosen, and the dialog or its question is open.
-}
dirty : Model -> Bool
dirty model =
    (Modal.isOpen model.modal || ConfirmDialog.isOpen model.dialog)
        && (chosen model /= Nothing || model.note /= "" || Select.value model.kind /= Just "vacation")


{-| The answer to the page: `Just saved` when the absence is stored.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Saved )
update ctx msg model =
    case msg of
        ModalMsg inner ->
            Modal.update inner model.modal |> (\( m, c ) -> ( { model | modal = m }, Cmd.map ModalMsg c, Nothing ))

        CalendarMsg inner ->
            Calendar.update inner model.calendar |> (\( c, cmd ) -> ( { model | calendar = c, problem = Nothing }, Cmd.map CalendarMsg cmd, Nothing ))

        KindMsg inner ->
            Select.update inner model.kind |> (\( k, c ) -> ( { model | kind = k }, Cmd.map KindMsg c, Nothing ))

        NoteInput text ->
            ( { model | note = text }, Cmd.none, Nothing )

        Cancel ->
            if dirty model then
                Discard.ask DiscardMsg (Modal.closeButtonId model.modal) model.discard |> (\( d, c ) -> ( { model | discard = d }, c, Nothing ))

            else
                closed model

        DiscardMsg inner ->
            ConfirmDialog.update inner model.discard |> (\( d, c ) -> ( { model | discard = d }, Cmd.map DiscardMsg c, Nothing ))

        Discard ->
            closed { model | discard = Tuple.first (ConfirmDialog.close model.discard) }

        Continue ->
            case chosen model of
                Just ( from, to ) ->
                    if model.checking then
                        ( model, Cmd.none, Nothing )

                    else
                        ( { model | checking = True, problem = Nothing }, Api.get (Drivers.impactUrl model.driverId from to) Drivers.impactDecoder GotImpact, Nothing )

                Nothing ->
                    ( { model | problem = Just { status = 0, code = "noRange", message = Words.word ctx.locale "chooseDays", fields = Dict.empty } }, Cmd.none, Nothing )

        GotImpact (Ok impact) ->
            -- the question closes the modal; the confirmation opens from the page's own button
            let
                ( modal, c1 ) =
                    Modal.close model.modal

                ( dialog, c2 ) =
                    ConfirmDialog.open "driver-absence" model.dialog
            in
            ( { model | checking = False, impact = Just impact, modal = modal, dialog = dialog }
            , Cmd.batch [ Cmd.map ModalMsg c1, Cmd.map DialogMsg c2 ]
            , Nothing
            )

        GotImpact (Err f) ->
            ( { model | checking = False, problem = Just f }, Cmd.none, Nothing )

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> (\( d, c ) -> ( { model | dialog = d }, Cmd.map DialogMsg c, Nothing ))

        CancelDialog ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, Nothing )

            else
                -- back to the modal with the days as they were
                let
                    ( dialog, c1 ) =
                        ConfirmDialog.close model.dialog

                    ( modal, c2 ) =
                        Modal.open "driver-absence" model.modal
                in
                ( { model | dialog = dialog, modal = modal }, Cmd.batch [ Cmd.map DialogMsg c1, Cmd.map ModalMsg c2 ], Nothing )

        Confirm ->
            case chosen model of
                Just ( from, to ) ->
                    let
                        body =
                            E.object
                                [ ( "driverId", E.int model.driverId )
                                , ( "fromOn", E.string from )
                                , ( "toOn", E.string to )
                                , ( "kind", E.string (Maybe.withDefault "vacation" (Select.value model.kind)) )
                                , ( "note", E.string model.note )
                                ]

                        ( key, attempt ) =
                            Ui.attemptKey (model.seed ++ "-absence-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)
                    in
                    ( { model | dialog = ConfirmDialog.setBusy model.dialog, attempt = attempt, counter = model.counter + 1 }
                    , Api.send "POST" "/api/absences" (Just key) (Just body) Drivers.savedDecoder Saved
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Saved (Ok saved) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | dialog = dialog, impact = Nothing, attempt = Nothing }, Cmd.map DialogMsg cmd, Just saved )

        Saved (Err f) ->
            ( { model | dialog = ConfirmDialog.setFailed (Api.failureProblem f) model.dialog, attempt = Ui.attemptAnswered (Just f) model.attempt }, Cmd.none, Nothing )


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        word =
            Words.word ctx.locale

        consequences =
            case model.impact of
                Just impact ->
                    Words.consequences ctx.locale impact

                Nothing ->
                    []
    in
    [ Modal.view ModalMsg
        [ Modal.medium
        , Modal.onRequestClose Cancel
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "driver-absence-cancel", Button.onClick Cancel, Button.settings ctx.settings ] (word "cancel")
            , Button.view
                [ Button.primary
                , Button.id "driver-absence-continue"
                , Button.onClick Continue
                , Button.loading model.checking
                , Button.settings ctx.settings
                ]
                (word "continue")
            ]
        , Modal.settings ctx.settings
        ]
        model.modal
        (word "registerAbsence" ++ ": " ++ model.driverName)
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.muted (word "absenceHint")
            , case model.problem of
                Just f ->
                    Ui.failureAlert ctx.settings f

                Nothing ->
                    Html.text ""
            , Calendar.view CalendarMsg
                [ Calendar.ariaLabel (word "days")
                , Calendar.min (Date.fromPosix (Settings.zone ctx.settings) ctx.now)
                , Calendar.maxRangeDays 120
                , Calendar.settings ctx.settings
                ]
                model.calendar
            , Select.view KindMsg
                [ Select.label (word "kind")
                , Select.options (List.map (\k -> Select.option k (Words.kindName ctx.locale k)) [ "vacation", "sick", "training" ])
                , Select.settings ctx.settings
                ]
                model.kind
            , TextArea.view
                [ TextArea.label (word "note")
                , TextArea.id "driver-absence-note"
                , TextArea.value model.note
                , TextArea.onInput NoteInput
                , TextArea.rows 2
                , TextArea.maxLength 200
                , TextArea.settings ctx.settings
                ]
            ]
        ]
    , ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.message (Words.confirmQuestion ctx.locale model.driverName (chosen model |> Maybe.map (Tuple.mapBoth (Ui.dateText ctx.settings) (Ui.dateText ctx.settings))))
        , ConfirmDialog.consequences consequences
        , ConfirmDialog.confirmLabel (word "save")
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel CancelDialog
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (word "registerAbsence")
    , Discard.view ctx DiscardMsg Discard model.discard
    ]
