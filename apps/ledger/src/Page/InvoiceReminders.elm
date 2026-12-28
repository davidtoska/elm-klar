module Page.InvoiceReminders exposing (Model, Msg, Outcome(..), badge, cancelOverlay, holdOverlay, init, update, view)

{-| The reminders of one invoice (S29), a card of `Page.Invoice`: the letters that went out, taking
back the latest one, and holding the invoice out of the runs until a date.
-}

import Api
import Api.Invoices exposing (Invoice, InvoiceRow, Reminder)
import Copy.Reminders as R
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Ui exposing (Effect(..))


type alias Fields =
    { until : Form.Field (Maybe Date)
    , reason : Form.Field String
    }


type alias Values =
    { until : Date
    , reason : String
    }


form : Form.Form () Fields Values
form =
    Spec.define "hold" Fields Values
        |> Spec.with (Spec.date "Hold until" |> Spec.required |> Spec.serverKey "until" |> Spec.label R.holdUntil)
        |> Spec.with (Spec.text "Reason" |> Spec.required |> Spec.serverKey "reason" |> Spec.rules [ Validate.maxLength 200 ] |> Spec.label R.reason)
        |> Spec.build


type alias Model =
    { table : Table.State Int
    , modal : Modal.State
    , form : Form.State ()
    , confirm : ConfirmDialog.State
    , cancelling : Maybe Int
    , releasing : Bool
    , failure : Maybe Remote.Problem
    , keys : KlarApi.Keys
    }


type Msg
    = TableMsg Table.Msg
    | OpenHold
    | CloseHold
    | ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | Hold
    | Held Submission.Ticket (KlarApi.Reply ())
    | Release
    | Released (KlarApi.Reply ())
    | AskCancel Int
    | Keep
    | ConfirmMsg ConfirmDialog.Msg
    | CancelReminder
    | Cancelled (KlarApi.Reply ())


{-| `Changed`: the server changed the invoice, so the page reads it again.
-}
type Outcome
    = Changed
    | Unchanged Effect


init : String -> Model
init seed =
    { table = Table.init "invoice-reminders"
    , modal = Modal.init "invoice-hold-dialog"
    , form = Form.init form
    , confirm = ConfirmDialog.init "reminder-cancel-dialog"
    , cancelling = Nothing
    , releasing = False
    , failure = Nothing
    , keys = KlarApi.keys (seed ++ "-hold")
    }


update : Settings -> Int -> Msg -> Model -> ( Model, Cmd Msg, Outcome )
update settings invoice msg model =
    let
        locale =
            Settings.locale settings

        post send path body toMsg =
            send locale { method = "POST", url = path, body = Just (Encode.object body) } (Decode.succeed ()) toMsg model.keys

        base =
            "/api/invoices/" ++ String.fromInt invoice

        idle ( next, cmd ) =
            ( next, cmd, Unchanged NoEffect )
    in
    case msg of
        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> idle ( { model | table = table }, Cmd.map TableMsg cmd ))

        OpenHold ->
            Modal.open "invoice-hold" model.modal |> (\( modal, cmd ) -> idle ( { model | modal = modal, form = Form.init form }, Cmd.map ModalMsg cmd ))

        CloseHold ->
            Modal.close model.modal |> (\( modal, cmd ) -> idle ( { model | modal = modal }, Cmd.map ModalMsg cmd ))

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> idle ( { model | modal = modal }, Cmd.map ModalMsg cmd ))

        FormMsg inner ->
            Form.update form inner model.form |> (\( state, cmd ) -> idle ( { model | form = state }, Cmd.map FormMsg cmd ))

        Hold ->
            let
                attempt =
                    Form.submit locale form model.form
            in
            case attempt.request of
                Just r ->
                    let
                        ( keys, send ) =
                            post Ui.writeAnew (base ++ "/hold") [ ( "until", Encode.string (Date.toIso r.values.until) ), ( "reason", Encode.string r.values.reason ) ] (Held r.ticket)
                    in
                    idle ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, send ] )

                Nothing ->
                    idle ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd )

        Held ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError KlarApi.submissionError) form model.form

                next =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok () ->
                    Modal.close model.modal |> (\( modal, closeCmd ) -> ( { next | modal = modal }, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg closeCmd ], Changed ))

                Err failure ->
                    ( next, Cmd.map FormMsg cmd, Unchanged (Ui.unauthorized failure) )

        Release ->
            if model.releasing then
                idle ( model, Cmd.none )

            else
                post Ui.writeAnew (base ++ "/release") [] Released |> (\( keys, cmd ) -> idle ( { model | keys = keys, releasing = True, failure = Nothing }, cmd ))

        Released reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            settled result { model | releasing = False, failure = failureOf result, keys = keys } Cmd.none

        AskCancel id ->
            ConfirmDialog.open "reminder-cancel" (ConfirmDialog.clearFailure model.confirm)
                |> (\( dialog, cmd ) -> idle ( { model | confirm = dialog, cancelling = Just id }, Cmd.map ConfirmMsg cmd ))

        Keep ->
            if ConfirmDialog.isBusy model.confirm then
                idle ( model, Cmd.none )

            else
                ConfirmDialog.close model.confirm |> (\( dialog, cmd ) -> idle ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd ))

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm |> (\( dialog, cmd ) -> idle ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd ))

        CancelReminder ->
            case ( ConfirmDialog.isBusy model.confirm, model.cancelling ) of
                ( False, Just id ) ->
                    post Ui.write ("/api/reminders/" ++ String.fromInt id ++ "/cancel") [] Cancelled
                        |> (\( keys, cmd ) -> idle ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }, cmd ))

                _ ->
                    idle ( model, Cmd.none )

        Cancelled reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok () ->
                    ConfirmDialog.close model.confirm |> (\( dialog, cmd ) -> settled result { model | confirm = dialog, keys = keys } (Cmd.map ConfirmMsg cmd))

                Err failure ->
                    settled result { model | confirm = ConfirmDialog.setFailed failure model.confirm, keys = keys } Cmd.none


settled : Result Remote.Problem () -> Model -> Cmd Msg -> ( Model, Cmd Msg, Outcome )
settled result model cmd =
    case result of
        Ok () ->
            ( model, cmd, Changed )

        Err failure ->
            ( model, cmd, Unchanged (Ui.unauthorized failure) )


failureOf : Result Remote.Problem a -> Maybe Remote.Problem
failureOf result =
    case result of
        Ok _ ->
            Nothing

        Err failure ->
            Just failure



-- VIEW


badge : Settings -> InvoiceRow -> Html msg
badge settings row =
    if row.holdUntil == "" then
        Html.text ""

    else
        Badge.view [ Badge.tone Theme.Warning, Badge.settings settings ] (R.onHold (Settings.locale settings))


{-| Drawn for an open invoice, and for any other that has been reminded.
-}
view : Settings -> List String -> Invoice -> Model -> Html Msg
view settings permissions invoice model =
    let
        locale =
            Settings.locale settings

        may permission =
            List.member permission permissions

        row =
            invoice.row

        open =
            row.kind == "invoice" && row.status == "issued"

        latest =
            invoice.reminders |> List.filter (not << .cancelled) |> List.reverse |> List.head

        button attrs =
            Button.view (attrs ++ [ Button.settings settings ])
    in
    if not open && List.isEmpty invoice.reminders then
        Html.text ""

    else
        Card.view [ Card.title (R.title locale), Card.headingLevel 2, Card.id "invoice-reminders-card" ]
            [ Layout.stack [ Layout.gap 3 ]
                [ if row.holdUntil /= "" then
                    Alert.view [ Alert.tone Theme.Warning, Alert.id "invoice-hold-note", Alert.settings settings ] (R.holdText locale (Ui.date settings row.holdUntil) row.holdReason)

                  else
                    Html.text ""
                , case model.failure of
                    Just failure ->
                        Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] (Api.explain locale failure)

                    Nothing ->
                        Html.text ""
                , Table.view TableMsg
                    [ Table.ariaLabel (R.title locale)
                    , Table.settings settings
                    , Table.columns (columns settings)
                    , Table.rowId Ids.int .id
                    , Table.remote (Remote.Loaded invoice.reminders)
                    , Table.unpaged
                    , Table.emptyState [ EmptyState.title (R.none locale) ]
                    ]
                    model.table
                , Layout.row [ Layout.gap 3, Layout.wrap ]
                    [ if not open || not (may "invoice.credit") then
                        Html.text ""

                      else if row.holdUntil == "" then
                        button [ Button.id "invoice-hold", Button.icon Icon.clock, Button.onClick OpenHold ] (R.hold locale)

                      else
                        button [ Button.id "invoice-release", Button.icon Icon.clock, Button.loading model.releasing, Button.onClick Release ] (R.release locale)
                    , case latest of
                        Just reminder ->
                            if open && may "reminder.send" then
                                button [ Button.id "reminder-cancel", Button.icon Icon.undo, Button.onClick (AskCancel reminder.id) ] (R.cancelReminder locale)

                            else
                                Html.text ""

                        Nothing ->
                            Html.text ""
                    ]
                ]
            ]


columns : Settings -> List (Table.Column Reminder Msg)
columns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "level")
        (R.level locale)
        (.level >> R.levelName locale)
        [ Table.unsortable
        , Table.minWidth 160
        , Table.cell (\r -> Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.PrintReminder r.id))) (R.levelName locale r.level))
        ]
    , Table.text (Table.columnId "date") (R.date locale) (.sentAt >> Ui.date settings) [ Table.unsortable ]
    , Table.text (Table.columnId "newDueDate") (R.newDueDate locale) (.newDueDate >> Ui.date settings) [ Table.unsortable ]
    , Table.money (Table.columnId "fee") (R.fee locale) .fee [ Table.unsortable ]
    , Table.text (Table.columnId "by")
        (R.by locale)
        (\r ->
            if r.cancelled then
                r.sentBy ++ " - " ++ R.cancelled locale

            else
                r.sentBy
        )
        [ Table.unsortable ]
    ]


holdOverlay : Settings -> Model -> Overlay Msg
holdOverlay settings model =
    let
        locale =
            Settings.locale settings
    in
    Modal.view ModalMsg
        [ Modal.medium, Modal.onRequestClose CloseHold, Modal.settings settings ]
        model.modal
        (R.holdTitle locale)
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.paragraph (R.holdIntro locale)
            , Ui.formFrame settings
                { id = "hold-form"
                , form = form
                , state = model.form
                , toMsg = FormMsg
                , onSave = Hold
                , saveLabel = R.hold locale
                , cancel = Nothing
                , body =
                    \bound f ->
                        [ Form.datePicker bound f.until [ DatePicker.settings settings ]
                        , Form.textInput bound f.reason [ TextInput.settings settings ]
                        ]
                }
            ]
        ]


cancelOverlay : Settings -> Model -> Overlay Msg
cancelOverlay settings model =
    let
        locale =
            Settings.locale settings
    in
    ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (R.cancelBody locale)
        , ConfirmDialog.confirmLabel (R.cancelReminder locale)
        , ConfirmDialog.cancelLabel (R.keep locale)
        , ConfirmDialog.onConfirm CancelReminder
        , ConfirmDialog.onCancel Keep
        , ConfirmDialog.settings settings
        ]
        model.confirm
        (R.cancelTitle locale)
