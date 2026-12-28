module Page.InvoiceMoney exposing (Model, Msg, Outcome(..), init, notices, openWriteOff, overlay, setAccounts, update)

{-| The money of one invoice besides its payments (S30), a part of `Page.Invoice`: paying back what the
customer is owed, using an advance, and writing the invoice off. One modal, three forms.
-}

import Api.Invoices exposing (BankAccount, Invoice)
import Copy.Credits as C
import Copy.Invoices as T
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Money as Money
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Ui exposing (Effect(..))


type Kind
    = Refund
    | Advance
    | WriteOff


type alias Fields =
    { date : Form.Field (Maybe Date)
    , amount : Form.Field (Maybe Float)
    , account : Form.Field (Maybe String)
    , reason : Form.Field String
    }


type alias Values =
    { date : Date
    , amount : Maybe Float
    , account : Maybe String
    , reason : Maybe String
    }


{-| The form of a kind: every kind has the date, and only the fields it asks for besides.
-}
formOf : Kind -> Form.Form () Fields Values
formOf kind =
    let
        only kinds _ _ =
            List.member kind kinds
    in
    Spec.define "invoice-money" Fields Values
        |> Spec.with (Spec.date "Date" |> Spec.required |> Spec.label C.date)
        |> Spec.with (Spec.number "Amount" |> Spec.range 0.01 100000000 |> Spec.label C.amount)
        |> Spec.with (Spec.choice Ids.string "Bank account" |> Spec.serverKey "bankAccountId" |> Spec.label C.account)
        |> Spec.with (Spec.text "Reason" |> Spec.rules [ Validate.maxLength 200 ] |> Spec.label C.reason)
        |> Spec.shownWhen (only [ Refund, Advance ]) .amount
        |> Spec.requiredWhen (only [ Refund, Advance ]) .amount
        |> Spec.shownWhen (only [ Refund ]) .account
        |> Spec.requiredWhen (only [ Refund ]) .account
        |> Spec.shownWhen (only [ WriteOff ]) .reason
        |> Spec.requiredWhen (only [ WriteOff ]) .reason
        |> Spec.build


fields : Fields
fields =
    Form.fields (formOf Refund)


type alias Model =
    { kind : Kind
    , modal : Modal.State
    , form : Form.State ()
    , accounts : Remote (List BankAccount)
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = Open Kind Float
    | Close
    | ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply ())


{-| `Changed`: the server changed the invoice, so the page reads it again.
-}
type Outcome
    = Changed
    | Unchanged Effect


init : String -> Model
init seed =
    { kind = Refund
    , modal = Modal.init "invoice-money-dialog"
    , form = Form.init (formOf Refund)
    , accounts = Remote.NotAsked
    , keys = KlarApi.keys (seed ++ "-money")
    , openings = KlarApi.keys (seed ++ "-money")
    }


setAccounts : Remote (List BankAccount) -> Model -> Model
setAccounts accounts model =
    { model | accounts = accounts }


openWriteOff : Msg
openWriteOff =
    Open WriteOff 0


update : Settings -> Int -> Msg -> Model -> ( Model, Cmd Msg, Outcome )
update settings invoice msg model =
    let
        idle ( next, cmd ) =
            ( next, cmd, Unchanged NoEffect )
    in
    case msg of
        Open kind amount ->
            let
                ( openings, keys ) =
                    KlarApi.newKeys model.openings

                ( modal, cmd ) =
                    Modal.open (openerOf kind) model.modal

                account =
                    Remote.toMaybe model.accounts
                        |> Maybe.withDefault []
                        |> (\list -> List.filter (\a -> a.code == "1920") list ++ list)
                        |> List.head
                        |> Maybe.map (.id >> String.fromInt)
            in
            idle
                ( { model
                    | modal = modal
                    , kind = kind
                    , keys = keys
                    , openings = openings
                    , form =
                        Form.init (formOf kind)
                            |> Form.set fields.date (Settings.today settings)
                            |> Form.set fields.amount (Just amount)
                            |> Form.set fields.account account
                            |> Form.markClean
                  }
                , Cmd.map ModalMsg cmd
                )

        Close ->
            Modal.close model.modal |> (\( modal, cmd ) -> idle ( { model | modal = modal }, Cmd.map ModalMsg cmd ))

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> idle ( { model | modal = modal }, Cmd.map ModalMsg cmd ))

        FormMsg inner ->
            Form.update (formOf model.kind) inner model.form |> (\( state, cmd ) -> idle ( { model | form = state }, Cmd.map FormMsg cmd ))

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale settings) (formOf model.kind) model.form
            in
            case attempt.request of
                Just r ->
                    let
                        ( keys, send ) =
                            Ui.write (Settings.locale settings)
                                { method = "POST"
                                , url = "/api/invoices/" ++ String.fromInt invoice ++ "/" ++ path model.kind
                                , body = Just (Encode.object (( "date", Encode.string (Date.toIso r.values.date) ) :: rest model.kind r.values))
                                }
                                (Decode.succeed ())
                                (Saved r.ticket)
                                model.keys
                    in
                    idle ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, send ] )

                Nothing ->
                    idle ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError KlarApi.submissionError) (formOf model.kind) model.form

                next =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok () ->
                    Modal.close model.modal
                        |> (\( modal, closeCmd ) -> ( { next | modal = modal }, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg closeCmd ], Changed ))

                Err failure ->
                    ( next, Cmd.map FormMsg cmd, Unchanged (Ui.unauthorized failure) )


{-| The button that opens a kind, which gets the focus back.
-}
openerOf : Kind -> String
openerOf kind =
    case kind of
        Refund ->
            "invoice-owed-button"

        Advance ->
            "invoice-advance-button"

        WriteOff ->
            "invoice-write-off"


path : Kind -> String
path kind =
    case kind of
        Refund ->
            "refund"

        Advance ->
            "apply-advance"

        WriteOff ->
            "write-off"


rest : Kind -> Values -> List ( String, Encode.Value )
rest kind v =
    let
        amount =
            ( "amount", Encode.int (round (Maybe.withDefault 0 v.amount * 100)) )
    in
    case kind of
        Refund ->
            [ amount, ( "bankAccountId", Encode.int (v.account |> Maybe.andThen String.toInt |> Maybe.withDefault 0) ) ]

        Advance ->
            [ amount ]

        WriteOff ->
            [ ( "reason", Encode.string (Maybe.withDefault "" v.reason) ) ]



-- VIEW


inKroner : Int -> Float
inKroner minor =
    toFloat minor / 100


{-| What the invoice's money asks for: the customer is owed something, or has paid in advance.
-}
notices : Settings -> List String -> Invoice -> Html Msg
notices settings permissions invoice =
    let
        locale =
            Settings.locale settings

        owed =
            -(Money.toMinor invoice.row.outstanding)

        advance =
            Money.toMinor invoice.customerAdvance

        notice config =
            Alert.viewWith [ Alert.tone Theme.Info, Alert.id config.id, Alert.settings settings ]
                [ Layout.row [ Layout.gap 3, Layout.wrap ]
                    [ Text.text config.text
                    , if List.member "payment.register" permissions then
                        Button.view [ Button.small, Button.id (config.id ++ "-button"), Button.onClick config.onClick, Button.settings settings ] config.label

                      else
                        Html.text ""
                    ]
                ]

        minorText n =
            Money.fromMinor (Money.currencyOf invoice.row.gross) n |> Maybe.map (Ui.money settings) |> Maybe.withDefault ""
    in
    if invoice.row.kind == "invoice" && owed > 0 then
        notice { id = "invoice-owed", text = C.owed locale (minorText owed), label = C.refund locale, onClick = Open Refund (inKroner owed) }

    else if invoice.row.kind == "invoice" && invoice.row.status == "issued" && invoice.row.currency == "NOK" && advance > 0 then
        notice { id = "invoice-advance", text = C.hasAdvance locale (minorText advance), label = C.advance locale, onClick = Open Advance (inKroner (min advance -owed)) }

    else
        Html.text ""


overlay : Settings -> Maybe Invoice -> Model -> Overlay Msg
overlay settings invoice model =
    let
        locale =
            Settings.locale settings

        ( title, button ) =
            words locale model.kind

        most i =
            case model.kind of
                Refund ->
                    abs (Money.toMinor i.row.outstanding)

                _ ->
                    min (Money.toMinor i.customerAdvance) (Money.toMinor i.row.outstanding)

        hint i =
            Money.fromMinor (Money.currencyOf i.row.gross) (most i) |> Maybe.map (Ui.money settings >> C.maximum locale) |> Maybe.withDefault ""
    in
    Modal.view ModalMsg
        [ Modal.medium, Modal.onRequestClose Close, Modal.settings settings ]
        model.modal
        title
        [ if model.kind == WriteOff then
            Text.paragraph (C.writeOffIntro locale)

          else
            Html.text ""
        , Ui.formFrame settings
            { id = "invoice-money-form"
            , form = formOf model.kind
            , state = model.form
            , toMsg = FormMsg
            , onSave = Save
            , saveLabel = button
            , cancel = Nothing
            , body =
                \bound f ->
                    [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                        [ Form.datePicker bound f.date [ DatePicker.settings settings ]
                        , Form.numberInput bound
                            f.amount
                            [ NumberInput.hint (invoice |> Maybe.map hint |> Maybe.withDefault ""), NumberInput.decimals 2, NumberInput.alignRight, NumberInput.settings settings ]
                        , Form.select bound
                            f.account
                            (Remote.map (List.map (\a -> Select.option (String.fromInt a.id) (T.bankAccountName locale a.code a.name a.nameNb))) model.accounts)
                            [ Select.settings settings ]
                        , Form.textInput bound f.reason [ TextInput.settings settings ]
                        ]
                    ]
            }
        ]


words : Locale -> Kind -> ( String, String )
words locale kind =
    case kind of
        Refund ->
            ( C.refundTitle locale, C.refund locale )

        Advance ->
            ( C.advanceTitle locale, C.advance locale )

        WriteOff ->
            ( C.writeOffTitle locale, C.writeOff locale )
