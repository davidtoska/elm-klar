module Page.VendorForms exposing (OfferValues, dayForm, daySend, dayStart, dayView, offerForm, offerSend, offerStart, offerView, reasonForm, reasonSend, reasonStart, reasonView)

{-| The forms of the supplier's portal (H40), each drawn in a `Dialog`: an offer, the day of a
confirmation, and a later day with its reason.
-}

import Api.Allocation
import Api.Records exposing (Outcome)
import Api.Vendor exposing (Purchase, Request)
import Copy.Vendor as T
import Dialog
import Html exposing (Html)
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote
import Klar.TextArea as TextArea



-- AN OFFER


type alias OfferFields =
    { price : Form.Field (Maybe Money)
    , shipping : Form.Field (Maybe Money)
    , quantity : Form.Field (Maybe Float)
    , minimum : Form.Field (Maybe Float)
    , due : Form.Field (Maybe Date)
    , validUntil : Form.Field (Maybe Date)
    , reason : Form.Field String
    }


type alias OfferValues =
    { price : Money, shipping : Maybe Money, quantity : Float, minimum : Float, due : Date, validUntil : Maybe Date, reason : String }


{-| In the currency the supplier charges in.
-}
offerForm : Money.Currency -> Form.Form () OfferFields OfferValues
offerForm currency =
    let
        units english label key =
            Spec.number english |> Spec.label label |> Spec.serverKey key |> Spec.whole |> Spec.range 1 1000000 |> Spec.required
    in
    Spec.define "offer" OfferFields OfferValues
        |> Spec.with (Spec.money currency "Price" |> Spec.label T.price |> Spec.serverKey "price" |> Spec.required)
        |> Spec.with (Spec.money currency "Shipping" |> Spec.label T.shipping |> Spec.serverKey "shipping")
        |> Spec.with (units "Quantity" T.quantity "quantity")
        |> Spec.with (units "Minimum" T.minimum "minimum")
        |> Spec.with (Spec.date "Due" |> Spec.label T.deliveryDay |> Spec.serverKey "due" |> Spec.required)
        |> Spec.with (Spec.date "Valid until" |> Spec.label T.validUntil |> Spec.serverKey "validUntil")
        |> Spec.with (Spec.text "Remark" |> Spec.label T.remark |> Spec.serverKey "reason" |> Spec.required)
        |> Spec.checkFields
            (\locale f state ->
                case ( Form.get f.quantity state, Form.get f.minimum state ) of
                    ( Just quantity, Just minimum ) ->
                        if minimum > quantity then
                            [ Form.problem f.minimum (T.minimumRule locale) ]

                        else
                            []

                    _ ->
                        []
            )
        |> Spec.build


{-| The offer that counts now, or what was asked for.
-}
offerStart : Request -> Form.State ()
offerStart request =
    let
        form =
            offerForm request.currency

        f =
            Form.fields form

        date =
            Date.fromIso
    in
    case List.filter (\o -> o.status == "submitted") request.offers of
        offer :: _ ->
            Form.init form
                |> Form.set f.price (Just offer.price)
                |> Form.set f.shipping (Just offer.shipping)
                |> Form.set f.quantity (Just (toFloat offer.quantity))
                |> Form.set f.minimum (Just (toFloat offer.minimum))
                |> Form.set f.due (date offer.due)
                |> Form.set f.validUntil (date offer.validUntil)
                |> Form.set f.reason offer.remark

        [] ->
            Form.init form
                |> Form.set f.quantity (Just (toFloat request.quantity))
                |> Form.set f.minimum (Just 1)
                |> Form.set f.due (date request.needBy)


offerSend : (String -> String) -> Request -> Dialog.Command OfferValues
offerSend scope request sent values =
    let
        minor =
            Money.toMinor >> String.fromInt
    in
    Api.Allocation.send scope
        { key = sent.key
        , kind = "rfqs"
        , id = request.id
        , revision = sent.revision
        , action = "offer"
        , fields =
            [ ( "price", minor values.price )
            , ( "currency", Money.currencyCode request.currency )
            , ( "shipping", Maybe.map minor values.shipping |> Maybe.withDefault "0" )
            , ( "quantity", String.fromInt (round values.quantity) )
            , ( "minimum", String.fromInt (round values.minimum) )
            , ( "due", Date.toIso values.due )
            , ( "validUntil", Maybe.map Date.toIso values.validUntil |> Maybe.withDefault "" )
            , ( "reason", values.reason )
            ]
        }


offerView : Locale -> Request -> Form.View Form.Msg -> List (Html Form.Msg)
offerView locale request v =
    let
        f =
            Form.fields (offerForm request.currency)
    in
    [ FormLayout.grid 2
        [ Form.moneyInput v f.price []
        , Form.moneyInput v f.shipping []
        , Form.numberInput v f.quantity []
        , Form.numberInput v f.minimum [ NumberInput.hint (T.minimumHint locale) ]
        , Form.datePicker v f.due []
        , Form.datePicker v f.validUntil []
        ]
    , Form.textArea v f.reason [ TextArea.rows 2 ]
    ]



-- THE DAY OF A CONFIRMATION


type alias DayFields =
    { due : Form.Field (Maybe Date) }


type alias DayValues =
    { due : Date }


dayForm : Form.Form () DayFields DayValues
dayForm =
    Spec.define "confirm" DayFields DayValues
        |> Spec.with (Spec.date "Due" |> Spec.label T.deliveryDay |> Spec.serverKey "due" |> Spec.required)
        |> Spec.build


dayStart : Purchase -> Form.State ()
dayStart purchase =
    Form.init dayForm |> Form.set (Form.fields dayForm).due (Date.fromIso purchase.due)


daySend : (String -> String) -> Purchase -> Dialog.Command DayValues
daySend scope purchase sent values =
    act scope { purchase | revision = sent.revision } "acknowledge" sent.key [ ( "due", Date.toIso values.due ) ]


act : (String -> String) -> Purchase -> String -> String -> List ( String, String ) -> (Result Remote.Problem Outcome -> msg) -> Cmd msg
act scope purchase action key fields =
    Api.Allocation.send scope { key = key, kind = "purchases", id = purchase.id, revision = purchase.revision, action = action, fields = fields }


dayView : Form.View Form.Msg -> List (Html Form.Msg)
dayView v =
    [ Form.datePicker v (Form.fields dayForm).due [] ]



-- A LATER DAY


type alias ReasonFields =
    { due : Form.Field (Maybe Date), reason : Form.Field String }


type alias ReasonValues =
    { due : Date, reason : String }


reasonForm : Form.Form () ReasonFields ReasonValues
reasonForm =
    Spec.define "delay" ReasonFields ReasonValues
        |> Spec.with (Spec.date "Due" |> Spec.label T.newDay |> Spec.serverKey "due" |> Spec.required)
        |> Spec.with (Spec.text "Why" |> Spec.label T.why |> Spec.serverKey "reason" |> Spec.required)
        |> Spec.build


reasonStart : Form.State ()
reasonStart =
    Form.init reasonForm


reasonSend : (String -> String) -> Purchase -> Dialog.Command ReasonValues
reasonSend scope purchase sent values =
    act scope { purchase | revision = sent.revision } "report-delay" sent.key [ ( "due", Date.toIso values.due ), ( "reason", values.reason ) ]


reasonView : Form.View Form.Msg -> List (Html Form.Msg)
reasonView v =
    let
        f =
            Form.fields reasonForm
    in
    [ Form.datePicker v f.due []
    , Form.textArea v f.reason [ TextArea.rows 3 ]
    ]
