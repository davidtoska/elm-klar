module Page.InvoiceForm exposing
    ( Fields
    , LineFields
    , LineValues
    , Values
    , body
    , codeFor
    , currentRate
    , fields
    , fill
    , fillInvoice
    , form
    , formIn
    , retag
    , sample
    , setDue
    , unique
    )

{-| The form of the invoice editor: its fields and values, a record that loads into it, and the body
of the save request. Split out of `Page.InvoiceEditor` to keep that module under the size bar.
-}

import Api.Customers
import Api.Invoices
import Copy.InvoiceEditor as W
import Copy.Lists as Lists
import Json.Encode as Encode
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Validate as Validate



-- THE FORM


type alias LineFields =
    { product : Form.Field (Maybe Int)
    , description : Form.Field String
    , quantity : Form.Field (Maybe Float)
    , unit : Form.Field String
    , unitPrice : Form.Field (Maybe Float)
    , discount : Form.Field (Maybe Float)
    , vatCode : Form.Field (Maybe String)
    , account : Form.Field (Maybe Int)
    }


type alias LineValues =
    { product : Maybe Int
    , description : String
    , quantity : Float
    , unit : Maybe String
    , unitPrice : Float
    , discount : Maybe Float
    , vatCode : Maybe String
    , account : Maybe Int
    }


lineForm : Form.Form () LineFields LineValues
lineForm =
    Spec.define "line" LineFields LineValues
        |> Spec.with (Spec.choice Ids.int "Product" |> Spec.serverKey "productId" |> Spec.label W.product)
        |> Spec.with (Spec.text "Description" |> Spec.required |> Spec.rules [ Validate.maxLength 200 ] |> Spec.label W.description)
        |> Spec.with (Spec.number "Quantity" |> Spec.required |> Spec.whole |> Spec.range 1 1000000 |> Spec.initial (Just 1) |> Spec.label W.quantity)
        |> Spec.with (Spec.text "Unit" |> Spec.rules [ Validate.maxLength 12 ] |> Spec.label W.unit)
        |> Spec.with (Spec.number "Unit price" |> Spec.required |> Spec.serverKey "unitPrice" |> Spec.range 0 100000000 |> Spec.label W.unitPrice)
        |> Spec.with (Spec.number "Discount" |> Spec.serverKey "discountBp" |> Spec.range 0 100 |> Spec.initial (Just 0) |> Spec.label W.discount)
        |> Spec.with (Spec.choice Ids.string "VAT code" |> Spec.serverKey "vatCode" |> Spec.label W.vatCode)
        |> Spec.with (Spec.choice Ids.int "Account" |> Spec.serverKey "accountId" |> Spec.label W.account)
        |> Spec.build


type alias Fields =
    { customer : Form.Field (Maybe Int)
    , issueDate : Form.Field (Maybe Date.Date)
    , dueDate : Form.Field (Maybe Date.Date)
    , currency : Form.Field (Maybe String)
    , rate : Form.Field (Maybe Float)
    , note : Form.Field String
    , lines : Form.Field (Form.Rows LineFields)
    }


type alias Values =
    { customer : Int
    , issueDate : Date.Date
    , dueDate : Date.Date
    , currency : String
    , rate : Maybe Float
    , note : Maybe String
    , lines : List LineValues
    }


form : Form.Form () Fields Values
form =
    formIn Locale.en


{-| The declaration in a language: the word for a row is a plain String in `Spec.rows`.
-}
formIn : Locale -> Form.Form () Fields Values
formIn locale =
    Spec.define "invoice" Fields Values
        |> Spec.with (Spec.choice Ids.int "Customer" |> Spec.required |> Spec.serverKey "customerId" |> Spec.label W.customer)
        |> Spec.with (Spec.date "Issue date" |> Spec.required |> Spec.serverKey "issueDate" |> Spec.label W.issueDate)
        |> Spec.with (Spec.date "Due date" |> Spec.required |> Spec.serverKey "dueDate" |> Spec.label W.dueDate)
        |> Spec.with (Spec.choice Ids.string "Currency" |> Spec.required |> Spec.initial (Just "NOK") |> Spec.label Lists.currency)
        |> Spec.with (Spec.number "Rate" |> Spec.serverKey "ratePpm" |> Spec.label W.rate)
        |> Spec.with (Spec.text "Note" |> Spec.rules [ Validate.maxLength 500 ] |> Spec.label W.note)
        |> Spec.with (Spec.rows { label = "Lines", item = W.line locale } lineForm |> Spec.atLeast 1 |> Spec.atMost 100 |> Spec.label W.lines)
        |> Spec.shownWhen (\f state -> Form.get f.currency state /= Just "NOK") .rate
        |> Spec.requiredWhen (\f state -> Form.get f.currency state /= Just "NOK") .rate
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| A record that loads into the form and reads back unchanged, for the round-trip test.
-}
sample : Maybe Values
sample =
    Maybe.map2
        (\issue due ->
            { customer = 7
            , issueDate = issue
            , dueDate = due
            , currency = "EUR"
            , rate = Just 11.5
            , note = Just "Thank you"
            , lines =
                [ { product = Just 3, description = "Consulting", quantity = 4, unit = Just "hour", unitPrice = 1250.5, discount = Just 10, vatCode = Just "52", account = Just 12 }
                , { product = Nothing, description = "Travel", quantity = 1, unit = Just "pcs", unitPrice = 200, discount = Just 0, vatCode = Just "3", account = Just 13 }
                ]
            }
        )
        (Date.fromParts 2026 12 5)
        (Date.fromParts 2027 1 4)


{-| Put a record into a form state: what the round-trip test does with `sample`.
-}
fill : Values -> Form.State () -> Form.State ()
fill v state =
    let
        fillLine l row =
            Form.set row.product l.product
                >> Form.set row.description l.description
                >> Form.set row.quantity (Just l.quantity)
                >> Form.set row.unit (Maybe.withDefault "" l.unit)
                >> Form.set row.unitPrice (Just l.unitPrice)
                >> Form.set row.discount l.discount
                >> Form.set row.vatCode l.vatCode
                >> Form.set row.account l.account
    in
    state
        |> Form.set fields.customer (Just v.customer)
        |> Form.set fields.issueDate (Just v.issueDate)
        |> Form.set fields.dueDate (Just v.dueDate)
        |> Form.set fields.currency (Just v.currency)
        |> Form.set fields.rate v.rate
        |> Form.set fields.note (Maybe.withDefault "" v.note)
        |> Form.fillRows fields.lines fillLine v.lines



-- THE REQUEST


body : Int -> Values -> Encode.Value
body revision v =
    let
        line l =
            Encode.object
                ([ ( "productId", l.product |> Maybe.map Encode.int |> Maybe.withDefault Encode.null )
                 , ( "description", Encode.string l.description )
                 , ( "quantity", Encode.int (round l.quantity) )
                 , ( "unit", Encode.string (Maybe.withDefault "" l.unit) )
                 , ( "unitPrice", Encode.int (round (l.unitPrice * 100)) )
                 , ( "discountBp", Encode.int (round (Maybe.withDefault 0 l.discount * 100)) )
                 ]
                    ++ (case l.vatCode of
                            Just code ->
                                [ ( "vatCode", Encode.string code ) ]

                            Nothing ->
                                []
                       )
                    ++ (case l.account of
                            Just account ->
                                [ ( "accountId", Encode.int account ) ]

                            Nothing ->
                                []
                       )
                )
    in
    Encode.object
        [ ( "customerId", Encode.int v.customer )
        , ( "issueDate", Encode.string (Date.toIso v.issueDate) )
        , ( "dueDate", Encode.string (Date.toIso v.dueDate) )
        , ( "currency", Encode.string v.currency )
        , ( "ratePpm"
          , Encode.int
                (if v.currency == "NOK" then
                    1000000

                 else
                    round (Maybe.withDefault 1 v.rate * 1000000)
                )
          )
        , ( "note", Encode.string (Maybe.withDefault "" v.note) )
        , ( "version", Encode.int revision )
        , ( "lines", Encode.list line v.lines )
        ]



-- LOADING AND SMALL RULES OF THE EDITOR


{-| Put a saved invoice into the form. A copy (`keepDates` false) takes today's dates.
-}
fillInvoice : Bool -> Settings -> Api.Invoices.Invoice -> Form.State () -> Form.State ()
fillInvoice keepDates settings i state =
    let
        today =
            Settings.today settings

        issue =
            if keepDates then
                Date.fromIso i.row.issueDate

            else
                today

        due =
            if keepDates then
                Date.fromIso i.row.dueDate

            else
                today |> Maybe.map (Date.addDays 30)

        fillLine l row =
            Form.set row.description l.description
                >> Form.set row.quantity (Just (toFloat l.quantity))
                >> Form.set row.unit l.unit
                >> Form.set row.unitPrice (Just (toFloat (Money.toMinor l.unitPrice) / 100))
                >> Form.set row.discount (Just (toFloat l.discountBp / 100))
                >> Form.set row.vatCode (Just l.vatCode)
                >> Form.set row.account l.accountId
                >> Form.set row.product l.productId
    in
    state
        |> Form.setOption fields.customer (Select.option i.row.customerId i.row.customerName)
        |> Form.set fields.issueDate issue
        |> Form.set fields.dueDate due
        |> Form.set fields.currency (Just i.row.currency)
        |> Form.set fields.rate
            (if i.row.currency == "NOK" then
                Nothing

             else
                Just (toFloat i.ratePpm / 1000000)
            )
        |> Form.set fields.note i.note
        |> Form.fillRows fields.lines fillLine i.lines


{-| The exchange rate in the form, 1 for NOK or while it is empty.
-}
currentRate : Form.State () -> Float
currentRate state =
    case ( Form.get fields.currency state, Form.get fields.rate state ) of
        ( Just "NOK", _ ) ->
            1

        ( _, Just r ) ->
            if r > 0 then
                r

            else
                1

        _ ->
            1


{-| The due date at the customer's payment terms from the issue date.
-}
setDue : Maybe Api.Customers.Customer -> Form.State () -> Form.State ()
setDue customer state =
    case ( customer, Form.get fields.issueDate state ) of
        ( Just c, Just issue ) ->
            Form.set fields.dueDate (Just (Date.addDays c.paymentDays issue)) state

        _ ->
            state


unique : List String -> List String
unique items =
    List.foldr
        (\x acc ->
            if List.member x acc then
                acc

            else
                x :: acc
        )
        []
        items


{-| The VAT code of an export: a customer outside Norway is zero-rated whatever the product says.
-}
exportCode : String
exportCode =
    "52"


{-| The code a line gets: export outside Norway, else its own.
-}
codeFor : Bool -> String -> String
codeFor foreign own =
    if foreign then
        exportCode

    else
        own


{-| A customer was chosen: the lines take its code (52 outside Norway, else the product's own,
`productCode` says which).
-}
retag : (Int -> Maybe String) -> Api.Customers.Customer -> List LineFields -> Form.State () -> Form.State ()
retag productCode customer rows state =
    let
        one r st =
            if customer.country /= "NO" && customer.country /= "" then
                Form.set r.vatCode (Just exportCode) st

            else
                case Form.get r.product st |> Maybe.andThen productCode of
                    Just code ->
                        Form.set r.vatCode (Just code) st

                    Nothing ->
                        st
    in
    List.foldl one state rows
