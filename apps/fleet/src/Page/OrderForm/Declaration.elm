module Page.OrderForm.Declaration exposing
    ( Fields
    , Values
    , encode
    , fields
    , fill
    , form
    , minor
    , suggest
    , valuesOf
    )

{-| The order form as one declaration (plan screen 4): its fields with their labels as functions
of the language, so the labels follow the language while the form is open and the typed values
stay; the rules over several fields; the way a loaded order is put in; and the JSON the server
takes. SPEC.md "How a form is built here" says how the other forms copy it.
-}

import Api.Customers exposing (Hit)
import Api.Orders exposing (Detail)
import Copy.OrderForm as Words
import Copy.OrderPage as OrderWords
import Json.Encode as E
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.TimePicker as TimePicker
import Klar.Validate as Validate


type alias Fields =
    { customer : Form.Field (Maybe Int)
    , address : Form.Field (Maybe Int)
    , street : Form.Field String
    , postalCode : Form.Field String
    , recipientName : Form.Field String
    , recipientPhone : Form.Field String
    , language : Form.Field (Maybe String)
    , service : Form.Field (Maybe String)
    , dueOn : Form.Field (Maybe Date.Date)
    , windowFrom : Form.Field (Maybe TimePicker.Time)
    , windowTo : Form.Field (Maybe TimePicker.Time)
    , priority : Form.Field (Maybe String)
    , weight : Form.Field (Maybe Float)
    , volume : Form.Field (Maybe Float)
    , parcels : Form.Field (Maybe Float)
    , price : Form.Field (Maybe Money)
    , cod : Form.Field (Maybe Money)
    , cooled : Form.Field Bool
    , tailLift : Form.Field Bool
    , pod : Form.Field Bool
    , codeRequired : Form.Field Bool
    , reference : Form.Field String
    , instructions : Form.Field String
    }


{-| `address` is the id of an address of the customer, or 0 for a new recipient address (then
`street` and `postalCode` are the new address).
-}
type alias Values =
    { customer : Int
    , address : Int
    , street : Maybe String
    , postalCode : Maybe String
    , recipientName : Maybe String
    , recipientPhone : Maybe String
    , language : String
    , service : String
    , dueOn : Date.Date
    , windowFrom : TimePicker.Time
    , windowTo : TimePicker.Time
    , priority : String
    , weight : Float
    , volume : Maybe Float
    , parcels : Float
    , price : Maybe Money
    , cod : Maybe Money
    , cooled : Bool
    , tailLift : Bool
    , pod : Bool
    , codeRequired : Bool
    , reference : Maybe String
    , instructions : Maybe String
    }


form : Form.Form () Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.with (Spec.choice Ids.int "Customer" |> Spec.label Words.customer |> Spec.required |> Spec.serverKey "customerId")
        |> Spec.with (Spec.choice Ids.int "Address" |> Spec.label Words.address |> Spec.required |> Spec.serverKey "addressId")
        |> Spec.with (Spec.text "Street" |> Spec.label Words.street |> Spec.serverKey "street" |> Spec.rules [ Validate.maxLength 120 ])
        |> Spec.with (Spec.text "Postal code" |> Spec.label Words.postalCode |> Spec.serverKey "postalCode")
        |> Spec.with (Spec.text "Recipient" |> Spec.label Words.recipientName |> Spec.serverKey "recipientName" |> Spec.rules [ Validate.maxLength 80 ])
        |> Spec.with (Spec.text "Recipient phone" |> Spec.label Words.recipientPhone |> Spec.serverKey "recipientPhone" |> Spec.rules [ Validate.maxLength 30 ])
        |> Spec.with (Spec.choice Ids.string "Language" |> Spec.label Words.language |> Spec.initial (Just "nb") |> Spec.required |> Spec.serverKey "language")
        |> Spec.with (Spec.choice Ids.string "Service" |> Spec.label Words.serviceLabel |> Spec.initial (Just "delivery") |> Spec.required |> Spec.serverKey "service")
        |> Spec.with (Spec.date "Due date" |> Spec.label Words.dueOn |> Spec.required |> Spec.serverKey "dueOn")
        |> Spec.with (Spec.time "Window from" |> Spec.label OrderWords.windowFrom |> Spec.required |> Spec.serverKey "windowFromMin")
        |> Spec.with (Spec.time "Window to" |> Spec.label OrderWords.windowTo |> Spec.required |> Spec.serverKey "windowToMin")
        |> Spec.with (Spec.choice Ids.string "Priority" |> Spec.label Words.priority |> Spec.initial (Just "normal") |> Spec.required |> Spec.serverKey "priority")
        |> Spec.with (Spec.number "Weight" |> Spec.label Words.weight |> Spec.range 0.001 100000 |> Spec.required |> Spec.serverKey "weightG")
        |> Spec.with (Spec.number "Volume" |> Spec.label Words.volume |> Spec.range 0 1000000 |> Spec.whole |> Spec.serverKey "volumeL")
        |> Spec.with (Spec.number "Parcels" |> Spec.label Words.parcels |> Spec.range 1 999 |> Spec.whole |> Spec.initial (Just 1) |> Spec.required |> Spec.serverKey "parcels")
        |> Spec.with (Spec.money Money.nok "Price" |> Spec.label Words.price |> Spec.serverKey "priceMinor")
        |> Spec.with (Spec.money Money.nok "Cash on delivery" |> Spec.label Words.cod |> Spec.serverKey "codMinor")
        |> Spec.with (Spec.toggle "Cooled" |> Spec.label Words.cooled |> Spec.serverKey "cooled")
        |> Spec.with (Spec.toggle "Tail lift" |> Spec.label Words.tailLift |> Spec.serverKey "needsTailLift")
        |> Spec.with (Spec.toggle "Proof required" |> Spec.label Words.pod |> Spec.serverKey "podRequired")
        |> Spec.with (Spec.toggle "Delivery code required" |> Spec.label Words.codeRequired |> Spec.serverKey "codeRequired")
        |> Spec.with (Spec.text "Reference" |> Spec.label Words.reference |> Spec.serverKey "reference" |> Spec.rules [ Validate.maxLength 60 ])
        |> Spec.with (Spec.text "Instructions" |> Spec.label Words.instructions |> Spec.serverKey "instructions" |> Spec.rules [ Validate.maxLength 500 ])
        |> Spec.checkFields checks
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| The rules over several fields: a new address needs its street and a four-digit postal code,
and the window is at least 30 minutes. What needs the depot or the date is the server's.
-}
checks : Locale -> Fields -> Form.State () -> List (Form.Problem ())
checks locale handles state =
    let
        newAddress =
            Form.get handles.address state == Just 0

        postal =
            Form.get handles.postalCode state
    in
    List.concat
        [ if newAddress && String.trim (Form.get handles.street state) == "" then
            [ Form.problem handles.street (Words.streetRequired locale) ]

          else
            []
        , if newAddress && not (String.length postal == 4 && String.all Char.isDigit postal) then
            [ Form.problem handles.postalCode (Words.postalCodeFour locale) ]

          else
            []
        , case ( Form.get handles.windowFrom state, Form.get handles.windowTo state ) of
            ( Just from, Just to ) ->
                if TimePicker.toMinutes to - TimePicker.toMinutes from < 30 then
                    [ Form.problem handles.windowTo (OrderWords.windowTooShort locale) ]

                else
                    []

            _ ->
                []
        ]


{-| Put values in the form, as loading a record does.
-}
fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.customer (Just v.customer)
        |> Form.set fields.address (Just v.address)
        |> Form.set fields.street (Maybe.withDefault "" v.street)
        |> Form.set fields.postalCode (Maybe.withDefault "" v.postalCode)
        |> Form.set fields.recipientName (Maybe.withDefault "" v.recipientName)
        |> Form.set fields.recipientPhone (Maybe.withDefault "" v.recipientPhone)
        |> Form.set fields.language (Just v.language)
        |> Form.set fields.service (Just v.service)
        |> Form.set fields.dueOn (Just v.dueOn)
        |> Form.set fields.windowFrom (Just v.windowFrom)
        |> Form.set fields.windowTo (Just v.windowTo)
        |> Form.set fields.priority (Just v.priority)
        |> Form.set fields.weight (Just v.weight)
        |> Form.set fields.volume v.volume
        |> Form.set fields.parcels (Just v.parcels)
        |> Form.set fields.price v.price
        |> Form.set fields.cod v.cod
        |> Form.set fields.cooled v.cooled
        |> Form.set fields.tailLift v.tailLift
        |> Form.set fields.pod v.pod
        |> Form.set fields.codeRequired v.codeRequired
        |> Form.set fields.reference (Maybe.withDefault "" v.reference)
        |> Form.set fields.instructions (Maybe.withDefault "" v.instructions)


{-| An amount from the server's minor units; nothing for zero, so the field shows empty.
-}
minor : Int -> Maybe Money
minor amount =
    if amount > 0 then
        Money.fromMinor Money.nok amount

    else
        Nothing


{-| The values of a loaded order; a duplicate takes them for another day.
-}
valuesOf : Detail -> Date.Date -> Values
valuesOf d day =
    { customer = d.customerId
    , address = d.address.id
    , street = Nothing
    , postalCode = Nothing
    , recipientName = nonEmpty d.recipientName
    , recipientPhone = nonEmpty d.recipientPhone
    , language = d.language
    , service = d.service
    , dueOn = day
    , windowFrom = TimePicker.fromMinutes d.windowFromMin
    , windowTo = TimePicker.fromMinutes d.windowToMin
    , priority = d.priority
    , weight = toFloat d.weightG / 1000
    , volume = Just (toFloat d.volumeL)
    , parcels = toFloat d.parcels
    , price = minor d.priceMinor
    , cod = minor d.codMinor
    , cooled = d.cooled
    , tailLift = d.needsTailLift
    , pod = d.podRequired
    , codeRequired = d.codeRequired
    , reference = nonEmpty d.reference
    , instructions = nonEmpty d.instructions
    }


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.isEmpty (String.trim text) then
        Nothing

    else
        Just text


{-| The body of the write; `version` is the loaded order's, for an edit.
-}
encode : Maybe Int -> Values -> E.Value
encode version v =
    let
        text maybe =
            E.string (Maybe.withDefault "" maybe |> String.trim)

        amount maybe =
            E.int (Maybe.map Money.toMinor maybe |> Maybe.withDefault 0)

        address =
            if v.address == 0 then
                ( "newAddress"
                , E.object [ ( "street", text v.street ), ( "postalCode", text v.postalCode ), ( "label", E.string "" ) ]
                )

            else
                ( "addressId", E.int v.address )
    in
    E.object
        (List.filterMap identity [ Maybe.map (\n -> ( "version", E.int n )) version ]
            ++ [ ( "customerId", E.int v.customer )
               , address
               , ( "recipientName", text v.recipientName )
               , ( "recipientPhone", text v.recipientPhone )
               , ( "language", E.string v.language )
               , ( "service", E.string v.service )
               , ( "dueOn", E.string (Date.toIso v.dueOn) )
               , ( "windowFromMin", E.int (TimePicker.toMinutes v.windowFrom) )
               , ( "windowToMin", E.int (TimePicker.toMinutes v.windowTo) )
               , ( "priority", E.string v.priority )
               , ( "weightG", E.int (round (v.weight * 1000)) )
               , ( "volumeL", E.int (round (Maybe.withDefault 0 v.volume)) )
               , ( "parcels", E.int (round v.parcels) )
               , ( "cooled", E.bool v.cooled )
               , ( "needsTailLift", E.bool v.tailLift )
               , ( "podRequired", E.bool v.pod )
               , ( "codeRequired", E.bool v.codeRequired )
               , ( "codMinor", amount v.cod )
               , ( "priceMinor", amount v.price )
               , ( "reference", text v.reference )
               , ( "instructions", text v.instructions )
               ]
        )


{-| What a chosen customer suggests: the time window of its latest order, and a delivery code for
a pharmacy.
-}
suggest : Maybe Hit -> Form.State () -> Form.State ()
suggest hit state =
    state |> windowOf hit |> pharmacy hit


windowOf : Maybe Hit -> Form.State () -> Form.State ()
windowOf hit state =
    case Maybe.map2 Tuple.pair (Maybe.andThen .windowFromMin hit) (Maybe.andThen .windowToMin hit) of
        Just ( from, to ) ->
            state
                |> Form.set fields.windowFrom (Just (TimePicker.fromMinutes from))
                |> Form.set fields.windowTo (Just (TimePicker.fromMinutes to))

        Nothing ->
            state


pharmacy : Maybe Hit -> Form.State () -> Form.State ()
pharmacy hit state =
    if Maybe.map .segment hit == Just "pharmacy" then
        Form.set fields.codeRequired True state

    else
        state
