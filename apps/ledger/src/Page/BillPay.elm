module Page.BillPay exposing (Model, Msg, Outcome(..), init, open, overlay, update)

{-| The payment dialog of a bill's page: the date, the amount (what is still owed, to begin with) and
the bank account the money left. The server's field errors land on their fields.
-}

import Api
import Api.Bills exposing (Bill)
import Api.Invoices exposing (BankAccount)
import Copy.Bills as B
import Copy.Invoices as T
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Money as Money
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Page.InvoiceForms exposing (payFields, payForm)
import Ui


type alias Model =
    { dialog : Modal.State
    , form : Form.State ()
    , accounts : Remote (List BankAccount)
    , keys : Api.Keys
    }


type Msg
    = DialogMsg Modal.Msg
    | Close
    | GotAccounts (Result Api.Failure (List BankAccount))
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Bill)


{-| What the page has to do after an update.
-}
type Outcome
    = Stay
    | Paid Bill
    | Lost


init : String -> Model
init seed =
    { dialog = Modal.init "bill-pay-dialog"
    , form = Form.init payForm
    , accounts = Remote.NotAsked
    , keys = Api.initKeys (seed ++ "-billpay")
    }


{-| Open for a bill: today and all of what is owed.
-}
open : Settings -> Bill -> Model -> ( Model, Cmd Msg )
open settings bill model =
    let
        ( dialog, cmd ) =
            -- klar-lint: verified Page.Bill draws the opener with Ledger.Actions.button, which gives it the id "bill-pay"
            Modal.open "bill-pay" model.dialog
    in
    ( { model
        | dialog = dialog
        , accounts = Remote.refresh model.accounts
        , form =
            Form.init payForm
                |> Form.set payFields.date (Settings.today settings)
                |> Form.set payFields.amount (Just (toFloat (Money.toMinor bill.outstanding) / 100))
                |> chooseAccount model.accounts
                |> Form.markClean
      }
    , Cmd.batch [ Cmd.map DialogMsg cmd, Ui.get "/api/meta" Api.Invoices.bankAccountsDecoder GotAccounts ]
    )


{-| The operating account (1920), or the first one of the chart, until the person chooses.
-}
chooseAccount : Remote (List BankAccount) -> Form.State () -> Form.State ()
chooseAccount accounts state =
    case ( Form.get payFields.account state, Remote.toMaybe accounts |> Maybe.andThen (\list -> List.filter (\a -> a.code == "1920") list ++ list |> List.head) ) of
        ( Nothing, Just account ) ->
            Form.set payFields.account (Just (String.fromInt account.id)) state

        _ ->
            state


update : Settings -> Int -> Msg -> Model -> ( Model, Cmd Msg, Outcome )
update settings bill msg model =
    let
        locale =
            Settings.locale settings
    in
    case msg of
        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Stay )

        Close ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Stay )

        GotAccounts result ->
            let
                ( accounts, _ ) =
                    Ui.settle model.accounts result
            in
            ( { model | accounts = accounts, form = chooseAccount accounts model.form }, Cmd.none, lostBy result )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update payForm inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, Stay )

        Save ->
            let
                attempt =
                    Form.submit locale payForm model.form

                ( key, keys ) =
                    Api.takeKey model.keys

                send r =
                    Api.requestIn locale
                        { method = "POST"
                        , path = "/api/bills/" ++ String.fromInt bill ++ "/payments"
                        , key = key
                        , body =
                            Just
                                (Encode.object
                                    [ ( "date", Encode.string (Date.toIso r.values.date) )
                                    , ( "amount", Encode.int (round (r.values.amount * 100)) )
                                    , ( "bankAccountId", Encode.int (String.toInt r.values.account |> Maybe.withDefault 0) )
                                    ]
                                )
                        , decoder = Api.Bills.billDecoder
                        , toMsg = Saved r.ticket
                        }
            in
            ( { model | form = attempt.state, keys = keys }
            , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
            , Stay
            )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> B.paymentRegistered locale) |> Result.mapError Api.submissionError)
                        payForm
                        model.form

                settled =
                    { model | form = state, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok paid ->
                    let
                        ( dialog, closeCmd ) =
                            Modal.close model.dialog
                    in
                    ( { settled | dialog = dialog, form = Form.markClean state }, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DialogMsg closeCmd ], Paid paid )

                Err _ ->
                    ( settled, Cmd.map FormMsg cmd, lostBy result )


lostBy : Result Api.Failure a -> Outcome
lostBy result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Lost

            else
                Stay

        Ok _ ->
            Stay


overlay : Settings -> Maybe Bill -> Model -> Overlay Msg
overlay settings bill model =
    Modal.view DialogMsg
        [ Modal.medium, Modal.onRequestClose Close, Modal.settings settings ]
        model.dialog
        (B.payBill (Settings.locale settings))
        (case bill of
            Just b ->
                [ viewForm settings b model ]

            Nothing ->
                []
        )


viewForm : Settings -> Bill -> Model -> Html Msg
viewForm settings bill model =
    let
        locale =
            Settings.locale settings
    in
    Ui.formFrame settings
        { id = "bill-payment-form"
        , form = payForm
        , state = model.form
        , toMsg = FormMsg
        , onSave = Save
        , saveLabel = B.payBill locale
        , cancel = Nothing
        , labels =
            [ ( Form.domId payFields.date, B.payDate locale )
            , ( Form.domId payFields.amount, B.payAmount locale )
            , ( Form.domId payFields.account, T.bankAccount locale )
            ]
        , body =
            \bound f ->
                [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                    [ Form.datePicker bound f.date [ DatePicker.label (B.payDate locale), DatePicker.settings settings ]
                    , Form.numberInput bound
                        f.amount
                        [ NumberInput.label (B.payAmount locale)
                        , NumberInput.hint (B.outstanding locale ++ ": " ++ Ui.money settings bill.outstanding)
                        , NumberInput.decimals 2
                        , NumberInput.alignRight
                        , NumberInput.settings settings
                        ]
                    , Form.select bound
                        f.account
                        (Remote.map
                            (List.map (\a -> Select.option (String.fromInt a.id) (T.bankAccountName locale a.code a.name a.nameNb)))
                            model.accounts
                        )
                        [ Select.label (T.bankAccount locale), Select.settings settings ]
                    ]
                ]
        }
