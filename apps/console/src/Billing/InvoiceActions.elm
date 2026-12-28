module Billing.InvoiceActions exposing (Mode(..), Model, Msg, init, labels, open, overlay, update)

{-| The two dialogs of the invoice page (S21, staff with `invoice.manage`): Record payment and
Credit note. Both use `MoneyInput`. The credit note dialog states how much of the amount lowers
what is still owed and how much goes to the credit balance, the same split the server makes.
-}

import Api
import Api.Billing as Billing exposing (Detail)
import Context exposing (Context, Out(..))
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Money as Money exposing (Money)
import Klar.MoneyInput as MoneyInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Transport


type Mode
    = Pay
    | Credit


type alias Model =
    { modal : Modal.State
    , mode : Mode
    , invoiceId : Int
    , remaining : Money
    , limit : Money
    , amount : MoneyInput.State
    , reason : String
    , amountError : Maybe String
    , reasonError : Maybe String
    , busy : Bool
    , keys : KlarApi.Keys
    , done : Bool
    }


type Msg
    = ModalMsg Modal.Msg
    | AmountMsg MoneyInput.Msg
    | ReasonInput String
    | Send
    | Done (KlarApi.Reply ())
    | Close


init : Model
init =
    { modal = Modal.init "invoice-action-dialog"
    , mode = Pay
    , invoiceId = 0
    , remaining = Money.zero Money.nok
    , limit = Money.zero Money.nok
    , amount = MoneyInput.init "invoice-action-amount" Money.nok
    , reason = ""
    , amountError = Nothing
    , reasonError = Nothing
    , busy = False
    , keys = KlarApi.keys ""
    , done = False
    }


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


{-| The texts the page needs for its own buttons: pay, credit, retry, void and the answers.
-}
labels :
    Locale
    ->
        { pay : String
        , credit : String
        , retry : String
        , void : String
        , retried : String
        , voided : String
        }
labels locale =
    { pay = pick locale "Registrer betaling" "Record payment"
    , credit = pick locale "Kreditnota" "Credit note"
    , retry = pick locale "Prøv betaling på nytt" "Retry payment"
    , void = pick locale "Annuller" "Void"
    , retried = pick locale "Betalingsforsøket er gjort." "The payment attempt was made."
    , voided = pick locale "Fakturaen er annullert." "The invoice was voided."
    }


{-| Open on an invoice. The opener ids are `invoice-pay` and `invoice-credit`.
-}
open : Context -> Mode -> Detail -> Model -> ( Model, Cmd Msg )
open context mode detail model =
    let
        invoice =
            detail.invoice

        opener =
            if mode == Pay then
                "invoice-pay"

            else
                "invoice-credit"

        ( modal, cmd ) =
            Modal.open opener model.modal

        limit =
            Money.subtract invoice.total detail.credited |> Result.withDefault (Money.zero invoice.currency)

        start =
            MoneyInput.init "invoice-action-amount" invoice.currency
    in
    ( { model
        | modal = modal
        , mode = mode
        , invoiceId = invoice.id
        , remaining = invoice.remaining
        , limit = limit
        , amount =
            if mode == Pay then
                MoneyInput.setValue (Just invoice.remaining) start

            else
                start
        , reason = ""
        , amountError = Nothing
        , reasonError = Nothing
        , busy = False
        , keys = KlarApi.keys ""
      }
    , Cmd.map ModalMsg cmd
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] ))

        Close ->
            Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] ))

        AmountMsg inner ->
            MoneyInput.update inner model.amount |> (\( amount, cmd ) -> ( { model | amount = amount, amountError = Nothing }, Cmd.map AmountMsg cmd, [] ))

        ReasonInput text ->
            ( { model | reason = text, reasonError = Nothing }, Cmd.none, [] )

        Send ->
            case ( MoneyInput.value model.amount, model.busy ) of
                ( Just amount, False ) ->
                    let
                        ( suffix, fields ) =
                            if model.mode == Pay then
                                ( "pay", [] )

                            else
                                ( "credit-notes", [ ( "reason", Encode.string model.reason ) ] )

                        ( keys, request ) =
                            Context.write context
                                { method = "POST"
                                , url = "/api/invoices/" ++ String.fromInt model.invoiceId ++ "/" ++ suffix
                                , body = Just (Encode.object (( "amountMinor", Encode.int (Money.toMinor amount) ) :: fields))
                                }
                                (Decode.succeed ())
                                model.keys
                    in
                    ( { model | busy = True, keys = keys }
                    , Transport.send locale request Done
                    , []
                    )

                ( Nothing, _ ) ->
                    ( { model | amountError = Just (pick locale "Oppgi et beløp." "Enter an amount.") }, Cmd.none, [] )

                _ ->
                    ( model, Cmd.none, [] )

        Done reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok () ->
                    Modal.close settled.modal
                        |> (\( modal, cmd ) ->
                                ( { settled | modal = modal, done = True }
                                , Cmd.map ModalMsg cmd
                                , [ Notify Theme.Success
                                        (if model.mode == Pay then
                                            pick locale "Betalingen er registrert." "The payment was recorded."

                                         else
                                            pick locale "Kreditnotaen er utstedt." "The credit note was issued."
                                        )
                                  ]
                                )
                           )

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else if Remote.kind failure == Remote.validation then
                        ( { settled | amountError = Api.fieldMessage "amountMinor" failure, reasonError = Api.fieldMessage "reason" failure }, Cmd.none, Context.refused locale [ ( "amountMinor", "invoice-action-amount" ), ( "reason", "invoice-action-reason" ) ] failure )

                    else
                        ( settled, Cmd.none, [ Notify Theme.Danger (Api.message locale failure) ] )


overlay : Context -> Model -> Overlay Msg
overlay context model =
    let
        locale =
            Settings.locale context.settings

        l =
            labels locale

        credit =
            model.mode == Credit
    in
    Modal.view ModalMsg
        [ Modal.small
        , Modal.onRequestClose Close
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "invoice-action-close", Button.onClick Close, Button.settings context.settings ] (pick locale "Lukk" "Close")
            , Button.view [ Button.primary, Button.id "invoice-action-send", Button.loading model.busy, Button.onClick Send, Button.settings context.settings ]
                (if credit then
                    pick locale "Utsted kreditnota" "Issue credit note"

                 else
                    pick locale "Registrer" "Record"
                )
            ]
        , Modal.settings context.settings
        ]
        model.modal
        (if credit then
            l.credit

         else
            l.pay
        )
        [ Layout.stack [ Layout.gap 3 ]
            ([ MoneyInput.view AmountMsg
                [ MoneyInput.label (pick locale "Beløp" "Amount")
                , MoneyInput.hint
                    (if credit then
                        pick locale "Høyst " "At most " ++ Money.toString locale model.limit

                     else
                        pick locale "Skyldig: " "Owed: " ++ Money.toString locale model.remaining
                    )
                , MoneyInput.errorMaybe model.amountError
                , MoneyInput.settings context.settings
                ]
                model.amount
             ]
                ++ (if credit then
                        [ TextArea.view
                            [ TextArea.id "invoice-action-reason"
                            , TextArea.label (pick locale "Begrunnelse" "Reason")
                            , TextArea.value model.reason
                            , TextArea.onInput ReasonInput
                            , TextArea.rows 3
                            , TextArea.errorMaybe model.reasonError
                            , TextArea.settings context.settings
                            ]
                        , split locale model
                        ]

                    else
                        []
                   )
            )
        ]


split : Locale -> Model -> Html Msg
split locale model =
    case MoneyInput.value model.amount of
        Just amount ->
            let
                toRemainder =
                    if Money.compare amount model.remaining == GT then
                        model.remaining

                    else
                        amount

                toBalance =
                    Money.subtract amount toRemainder |> Result.withDefault (Money.zero (Money.currencyOf amount))
            in
            Layout.stack [ Layout.gap 1, Layout.id "invoice-credit-split" ]
                [ Text.paragraph (pick locale "Lavere restbeløp: " "Lowers what is owed: " ++ Money.toString locale toRemainder)
                , Text.paragraph (pick locale "Til kreditsaldo: " "Goes to the credit balance: " ++ Money.toString locale toBalance)
                ]

        Nothing ->
            Text.caption (pick locale "Oppgi beløpet for å se fordelingen." "Enter the amount to see the split.")
