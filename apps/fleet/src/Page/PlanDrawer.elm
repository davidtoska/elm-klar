module Page.PlanDrawer exposing
    ( Model
    , Msg
    , Outcome(..)
    , dirty
    , failure
    , init
    , open
    , overlays
    , update
    )

{-| The maintenance plan drawer (plan 5.6, screen 23): a plan of either kind, made new or edited
from the vehicle's Maintenance tab. An interval plan is two `NumberInput`s; a calendar plan is a
`RecurrencePicker` with `Recurrence.describe` and the next dates listed, and the client sends the
rule text with the dates of the next five years (at most 60). The picker is not bound by `Form`,
so its problems are given to the form with `Form.outside`.
-}

import Api exposing (Failure)
import Api.Maintenance as Maintenance exposing (Full)
import Context exposing (Context)
import Copy.Maintenance as Words
import Copy.Vehicles as VehicleWords
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Drawer as Drawer
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay
import Klar.Recurrence as Recurrence
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Page.PlanDrawer.Declaration as Declaration exposing (Calendar, fields, form)
import Ui
import Ui.Discard as Discard


type Mode
    = Create
    | Edit Int


type alias Model =
    { vehicleId : Int
    , mode : Mode
    , drawer : Drawer.State
    , discard : ConfirmDialog.State
    , form : Form.State ()
    , picker : RecurrencePicker.State
    , opened : Maybe Recurrence.Rule
    , base : Remote Full
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    }


type Msg
    = DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | PickerMsg RecurrencePicker.Msg
    | GotPlans (Result Failure (List Full))
    | Retry
    | Save
    | Cancel
    | DiscardMsg ConfirmDialog.Msg
    | Discard
    | Saved Submission.Ticket (Result Failure Full)


{-| What the page that owns the drawer is told: nothing, or that a plan was stored.
-}
type Outcome
    = Quiet
    | Stored String


pickerId : String
pickerId =
    "plan-recurrence"


init : String -> Model
init seed =
    { vehicleId = 0
    , mode = Create
    , drawer = Drawer.init "plan-drawer"
    , discard = Discard.init "plan-discard"
    , form = Form.markClean (Form.init form)
    , picker = RecurrencePicker.init pickerId (Date.fromEpochDay 0)
    , opened = Nothing
    , base = Remote.NotAsked
    , attempt = Nothing
    , seed = seed
    , counter = 0
    }


today : Context -> Date
today ctx =
    Date.fromPosix (Settings.zone ctx.settings) ctx.now


{-| Opens the drawer for a new plan of the vehicle, or for one of its plans (loaded first, since
the list of the vehicle page has neither its version nor its rule).
-}
open : Context -> String -> Maybe Int -> Int -> Model -> ( Model, Cmd Msg )
open ctx opener planId vehicleId model =
    let
        day =
            today ctx

        ( drawer, cmd ) =
            Drawer.open opener (Drawer.setInitialFocus [ Form.domId fields.title ] model.drawer)
    in
    ( { model
        | vehicleId = vehicleId
        , mode = Maybe.map Edit planId |> Maybe.withDefault Create
        , drawer = drawer
        , form = Form.init form |> Form.set fields.startOn (Just day) |> Form.markClean
        , picker = RecurrencePicker.init pickerId day
        , opened = RecurrencePicker.value (RecurrencePicker.init pickerId day)
        , base =
            case planId of
                Just _ ->
                    Remote.Loading

                Nothing ->
                    Remote.NotAsked
        , attempt = Nothing
      }
    , Cmd.batch
        [ Cmd.map DrawerMsg cmd
        , case planId of
            Just _ ->
                load vehicleId

            Nothing ->
                Cmd.none
        ]
    )


load : Int -> Cmd Msg
load vehicleId =
    Api.get ("/api/maintenance/plans?vehicle=" ++ String.fromInt vehicleId) (D.list Maintenance.fullDecoder) GotPlans


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotPlans (Err f) ->
            Just f

        Saved _ (Err f) ->
            if f.status == 401 then
                Just f

            else
                Nothing

        _ ->
            Nothing



-- UNSAVED CHANGES


{-| The drawer is open and something in it is not as it was when it opened.
-}
dirty : Model -> Bool
dirty model =
    Drawer.isOpen model.drawer && (Form.isDirty model.form || (isCalendar model && RecurrencePicker.value model.picker /= model.opened))



-- THE CALENDAR PART


{-| The first day of a calendar plan as the form has it, today while the field is empty.
-}
startOf : Context -> Model -> Date
startOf ctx model =
    Form.get fields.startOn model.form |> Maybe.withDefault (today ctx)


{-| What a calendar plan sends: the rule text and the dates of the next five years, from the later
of its start and today (at most 60).
-}
calendarOf : Context -> Model -> Result String Calendar
calendarOf ctx model =
    case RecurrencePicker.value model.picker of
        Nothing ->
            Err
                (case RecurrencePicker.problem model.picker of
                    Just p ->
                        RecurrencePicker.problemText ctx.locale p

                    Nothing ->
                        Words.word ctx.locale "chooseRepeat"
                )

        Just rule ->
            let
                start =
                    startOf ctx model

                from =
                    if Date.compare start (today ctx) == LT then
                        today ctx

                    else
                        start

                dates =
                    Recurrence.between { start = start, from = from, to = Date.addYears 5 from } rule
                        |> .dates
                        |> List.take 60
            in
            if List.isEmpty dates then
                Err (Words.word ctx.locale "noDates")

            else
                Ok { rrule = Recurrence.toRRule rule, startOn = Date.toIso start, dates = List.map Date.toIso dates }


isCalendar : Model -> Bool
isCalendar model =
    Form.get fields.basis model.form == Just "calendar"


{-| The repeat choices follow a first day that was changed ("On 20 March" for a plan from 20 March).
-}
follow : Context -> Model -> Model -> Model
follow ctx before model =
    if startOf ctx before == startOf ctx model then
        model

    else
        { model | picker = RecurrencePicker.setStart (startOf ctx model) model.picker }


{-| The picker's problems, as the form counts them.
-}
sync : Context -> Model -> Model
sync ctx model =
    let
        problems =
            if isCalendar model then
                case calendarOf ctx model of
                    Err message ->
                        [ { field = pickerId, label = Words.word ctx.locale "repeats", message = message, step = Nothing } ]

                    Ok _ ->
                        []

            else
                []
    in
    { model | form = Form.outside form problems model.form }



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Outcome )
update ctx msg model =
    case msg of
        DrawerMsg inner ->
            Drawer.update inner model.drawer |> (\( d, c ) -> ( { model | drawer = d }, Cmd.map DrawerMsg c, Quiet ))

        FormMsg inner ->
            Form.update form inner model.form
                |> (\( state, cmd ) -> ( sync ctx (follow ctx model { model | form = state }), Cmd.map FormMsg cmd, Quiet ))

        PickerMsg inner ->
            RecurrencePicker.update inner model.picker
                |> (\( picker, cmd ) -> ( sync ctx { model | picker = picker }, Cmd.map PickerMsg cmd, Quiet ))

        GotPlans (Err f) ->
            ( { model | base = Remote.settle model.base (Err (Api.failureProblem f)) }, Cmd.none, Quiet )

        GotPlans (Ok plans) ->
            case ( model.mode, List.filter (\p -> Just p.id == modeId model) plans ) of
                ( Edit _, plan :: _ ) ->
                    ( sync ctx (loaded ctx plan model), Cmd.none, Quiet )

                _ ->
                    ( { model | base = Remote.settle model.base (Err (Api.failureProblem { status = 404, code = "not_found", message = "", fields = Dict.empty })) }, Cmd.none, Quiet )

        Retry ->
            ( { model | base = Remote.refresh model.base }, load model.vehicleId, Quiet )

        Cancel ->
            if submitting model then
                ( model, Cmd.none, Quiet )

            else if dirty model then
                Discard.ask DiscardMsg (Drawer.closeButtonId model.drawer) model.discard |> (\( d, c ) -> ( { model | discard = d }, c, Quiet ))

            else
                Drawer.close model.drawer |> (\( d, c ) -> ( { model | drawer = d }, Cmd.map DrawerMsg c, Quiet ))

        DiscardMsg inner ->
            ConfirmDialog.update inner model.discard |> (\( d, c ) -> ( { model | discard = d }, Cmd.map DiscardMsg c, Quiet ))

        Discard ->
            Drawer.close model.drawer |> (\( d, c ) -> ( { model | drawer = d, discard = Tuple.first (ConfirmDialog.close model.discard) }, Cmd.map DrawerMsg c, Quiet ))

        Save ->
            if submitting model || Remote.isLoading model.base then
                ( model, Cmd.none, Quiet )

            else
                save ctx model

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\p -> Words.saved ctx.locale p.title) |> Result.mapError Api.submissionError)
                        form
                        model.form

                answered =
                    { model | form = state, attempt = Ui.attemptAnswered (Result.toMaybe (swap result)) model.attempt }
            in
            case result of
                Ok plan ->
                    let
                        ( drawer, closing ) =
                            Drawer.close model.drawer
                    in
                    ( { answered | drawer = drawer, form = Form.markClean state, attempt = Nothing }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closing ]
                    , Stored (Words.saved ctx.locale plan.title)
                    )

                Err _ ->
                    ( answered, Cmd.map FormMsg cmd, Quiet )


modeId : Model -> Maybe Int
modeId model =
    case model.mode of
        Edit id ->
            Just id

        Create ->
            Nothing


loaded : Context -> Full -> Model -> Model
loaded ctx plan model =
    let
        start =
            plan.startOn |> Maybe.andThen Date.fromIso |> Maybe.withDefault (today ctx)

        picker =
            case Maybe.map (Recurrence.fromRRule { start = start }) plan.rrule of
                Just (Ok rule) ->
                    RecurrencePicker.init pickerId start |> RecurrencePicker.setValue (Just rule)

                _ ->
                    RecurrencePicker.init pickerId start
    in
    { model
        | base = Remote.Loaded plan
        , picker = picker
        , opened = RecurrencePicker.value picker
        , form = Form.init form |> Declaration.fill plan |> Form.markClean
    }


swap : Result a b -> Result b a
swap result =
    case result of
        Ok a ->
            Err a

        Err b ->
            Ok b


submitting : Model -> Bool
submitting model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


save : Context -> Model -> ( Model, Cmd Msg, Outcome )
save ctx model =
    let
        attempt =
            Form.submit ctx.locale form model.form

        next =
            { model | form = attempt.state }
    in
    case attempt.request of
        Nothing ->
            ( next, Cmd.map FormMsg attempt.cmd, Quiet )

        Just request ->
            let
                target =
                    case ( model.mode, model.base ) of
                        ( Edit _, Remote.Loaded plan ) ->
                            Err plan.version

                        _ ->
                            Ok model.vehicleId

                calendar =
                    if request.values.basis == "calendar" then
                        Result.toMaybe (calendarOf ctx model)

                    else
                        Nothing

                body =
                    Declaration.encode target calendar request.values

                ( key, remembered ) =
                    Ui.attemptKey (model.seed ++ "-plan-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)

                ( method, path ) =
                    case model.mode of
                        Edit id ->
                            ( "PUT", "/api/maintenance/plans/" ++ String.fromInt id )

                        Create ->
                            ( "POST", "/api/maintenance/plans" )
            in
            ( { next | attempt = remembered, counter = model.counter + 1 }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Api.send method path (Just key) (Just body) Maintenance.fullDecoder (Saved request.ticket)
                ]
            , Quiet
            )



-- VIEW


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        word =
            Words.word ctx.locale

        busy =
            submitting model
    in
    [ Drawer.view DrawerMsg
        [ Drawer.medium
        , Drawer.busy busy
        , Drawer.onRequestClose Cancel
        , Drawer.footerStart [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form) ]
        , Drawer.footer
            [ Button.view [ Button.secondary, Button.id "plan-cancel", Button.onClick Cancel, Button.settings ctx.settings ] (word "cancel")
            , Button.view [ Button.primary, Button.id "plan-save", Button.onClick Save, Button.loading busy, Button.settings ctx.settings ] (word "save")
            ]
        , Drawer.settings ctx.settings
        ]
        model.drawer
        (word
            (case model.mode of
                Create ->
                    "newPlan"

                Edit _ ->
                    "editPlan"
            )
        )
        (case model.mode of
            Create ->
                [ formView ctx model ]

            Edit _ ->
                RemoteView.view [ RemoteView.id "plan-load", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                    model.base
                    (\_ -> [ formView ctx model ])
        )
    , Discard.view ctx DiscardMsg Discard model.discard
    ]


formView : Context -> Model -> Html Msg
formView ctx model =
    let
        s =
            ctx.settings

        word =
            Words.word ctx.locale

        bound =
            Form.bind ctx.locale FormMsg form model.form

        kinds =
            Remote.Loaded (List.map (\k -> Select.option k (VehicleWords.planKind ctx.locale k)) [ "service", "cooling_unit", "tachograph", "tyres", "inspection" ])

        bases =
            [ Select.option "interval" (word "basisInterval"), Select.option "calendar" (word "basisCalendar") ]
    in
    FormLayout.view [ FormLayout.id "plan-form", FormLayout.settings s, FormLayout.onSubmit Save, FormLayout.saving (submitting model) ]
        [ Form.summary bound
        , FormLayout.grid 1
            [ Form.textInput bound fields.title [ TextInput.settings s ]
            , Form.select bound fields.kind kinds [ Select.settings s ]
            , Form.segmented bound fields.basis bases [ SegmentedControl.settings s ]
            , Form.numberInput bound fields.leadDays [ NumberInput.suffixText (word "daysUnit"), NumberInput.settings s ]
            , Form.numberInput bound fields.everyDays [ NumberInput.suffixText (word "daysUnit"), NumberInput.settings s ]
            , Form.numberInput bound fields.everyKm [ NumberInput.suffixText "km", NumberInput.settings s ]
            , Form.datePicker bound fields.startOn [ DatePicker.hint (word "startOnHint"), DatePicker.settings s ]
            ]
        , if isCalendar model then
            calendarPart ctx model

          else
            Html.text ""
        ]


calendarPart : Context -> Model -> Html Msg
calendarPart ctx model =
    let
        word =
            Words.word ctx.locale

        shown =
            case calendarOf ctx model of
                Ok c ->
                    [ Html.p [ Attr.id "plan-describe" ]
                        [ Html.text (RecurrencePicker.value model.picker |> Maybe.map (Recurrence.describe ctx.locale) |> Maybe.withDefault "") ]
                    , Html.p [ Attr.id "plan-dates" ]
                        [ Html.text (word "nextDates" ++ ": " ++ String.join ", " (List.take 5 c.dates |> List.filterMap (Ui.dateText ctx.settings >> Just))) ]
                    ]

                Err _ ->
                    []
    in
    Layout.stack [ Layout.gap 3 ]
        (RecurrencePicker.view PickerMsg
            [ RecurrencePicker.label (word "repeats")
            , RecurrencePicker.settings ctx.settings
            ]
            model.picker
            :: shown
        )
