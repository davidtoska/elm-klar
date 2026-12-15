module Api.Customers exposing
    ( Customer
    , Detail
    , Statement
    , StatementItem
    , customerDecoder
    , detailDecoder
    , encode
    , statementDecoder
    )

{-| Customers as the server sends them: the row of the list, the detail with its figures and its
trail, and the statement of open items.
-}

import Api.Journal exposing (Audit, auditDecoder)
import Api.Json exposing (andMap, moneyIn, nokMoney, req)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Money exposing (Money)


type alias Customer =
    { id : Int
    , number : String
    , name : String
    , email : String
    , country : String
    , currency : String
    , vatNo : String
    , paymentDays : Int
    , active : Bool
    , revision : Int
    , orgNo : String
    , address : String
    , postalCode : String
    , city : String
    , contactName : String
    , phone : String
    , language : String
    , creditLimit : Int
    , notes : String
    , outstanding : Money
    , overdue : Money
    , lastInvoice : String
    , invoices : Int
    }


customerDecoder : Decoder Customer
customerDecoder =
    Decode.succeed Customer
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "name" Decode.string
        |> req "email" Decode.string
        |> req "country" Decode.string
        |> req "currency" Decode.string
        |> req "vatNo" Decode.string
        |> req "paymentDays" Decode.int
        |> req "active" Decode.bool
        |> req "version" Decode.int
        |> req "orgNo" Decode.string
        |> req "address" Decode.string
        |> req "postalCode" Decode.string
        |> req "city" Decode.string
        |> req "contactName" Decode.string
        |> req "phone" Decode.string
        |> req "language" Decode.string
        |> req "creditLimit" Decode.int
        |> req "notes" Decode.string
        |> andMap (nokMoney "outstanding")
        |> andMap (nokMoney "overdue")
        |> req "lastInvoice" Decode.string
        |> req "invoices" Decode.int


{-| The customer with what the detail page shows besides it. `byMonth` is the revenue of the last
twelve months, oldest first, as `( "2026-01", amount )` in NOK.
-}
type alias Detail =
    { customer : Customer
    , avgDaysToPay : Maybe Float
    , revenue12 : Money
    , byMonth : List ( String, Money )
    , overLimit : Bool
    , trail : List Audit
    }


detailDecoder : Decoder Detail
detailDecoder =
    Decode.map6 Detail
        customerDecoder
        (Decode.field "avgDaysToPay" (Decode.nullable Decode.float))
        (nokMoney "revenue12")
        (Decode.field "byMonth" (Decode.list monthDecoder))
        (Decode.field "overLimit" Decode.bool)
        (Decode.field "trail" (Decode.oneOf [ Decode.list auditDecoder, Decode.null [] ]))


monthDecoder : Decoder ( String, Money )
monthDecoder =
    Decode.map2 Tuple.pair (Decode.field "month" Decode.string) (nokMoney "amount")


{-| One open item of the statement: the amounts in the currency of the invoice, the NOK value and
the running NOK balance, oldest first.
-}
type alias StatementItem =
    { invoiceId : Int
    , number : String
    , kind : String
    , issueDate : String
    , dueDate : String
    , gross : Money
    , outstanding : Money
    , base : Money
    , running : Money
    }


type alias Statement =
    { from : String
    , to : String
    , items : List StatementItem
    , balance : Money
    }


statementDecoder : Decoder Statement
statementDecoder =
    Decode.map4 Statement
        (Decode.field "from" Decode.string)
        (Decode.field "to" Decode.string)
        (Decode.field "items" (Decode.list itemDecoder))
        (nokMoney "balance")


itemDecoder : Decoder StatementItem
itemDecoder =
    Decode.succeed StatementItem
        |> req "invoiceId" Decode.int
        |> req "number" Decode.string
        |> req "kind" Decode.string
        |> req "issueDate" Decode.string
        |> req "dueDate" Decode.string
        |> andMap (moneyIn "currency" "gross")
        |> andMap (moneyIn "currency" "outstanding")
        |> andMap (nokMoney "base")
        |> andMap (nokMoney "running")


{-| The whole body of a change: the server replaces every field, so a change of one field
(the notes, edited in place) sends the others as they are.
-}
encode : Customer -> Encode.Value
encode c =
    Encode.object
        [ ( "name", Encode.string c.name )
        , ( "email", Encode.string c.email )
        , ( "country", Encode.string c.country )
        , ( "currency", Encode.string c.currency )
        , ( "vatNo", Encode.string c.vatNo )
        , ( "paymentDays", Encode.int c.paymentDays )
        , ( "active", Encode.bool c.active )
        , ( "orgNo", Encode.string c.orgNo )
        , ( "address", Encode.string c.address )
        , ( "postalCode", Encode.string c.postalCode )
        , ( "city", Encode.string c.city )
        , ( "contactName", Encode.string c.contactName )
        , ( "phone", Encode.string c.phone )
        , ( "language", Encode.string c.language )
        , ( "creditLimit", Encode.int c.creditLimit )
        , ( "notes", Encode.string c.notes )
        , ( "version", Encode.int c.revision )
        ]
