module Api.Vendor exposing (Delay, Line, Offer, Purchase, Request, purchaseDecoder, requestDecoder)

{-| What a supplier reads of a request for offers and of a purchase (H40): `P/portal-request/{id}` and
`P/portal-purchase/{id}`. The answers hold the supplier's own offers and nothing of the others.
-}

import Json.Decode as D exposing (Decoder)
import Klar.Money as Money exposing (Money)


type alias Offer =
    { id : String, status : String, price : Money, shipping : Money, total : Money, minimum : Int, quantity : Int, due : String, validUntil : String, remark : String }


{-| `currency` is what the supplier charges in; `can` are the ids of the actions open now.
-}
type alias Request =
    { id : String
    , revision : Int
    , number : String
    , status : String
    , product : String
    , sku : String
    , warehouse : String
    , quantity : Int
    , needBy : String
    , answerBy : String
    , message : String
    , currency : Money.Currency
    , offers : List Offer
    , can : List String
    }


type alias Line =
    { id : String, sku : String, product : String, quantity : Int, received : Int, price : Money, amount : Money }


type alias Delay =
    { from : String, to : String, reason : String, at : String }


{-| `asked` is the day the buyer wrote, `due` the day that is promised now.
-}
type alias Purchase =
    { id : String
    , revision : Int
    , number : String
    , status : String
    , warehouse : String
    , lines : List Line
    , shipping : Money
    , total : Money
    , due : String
    , asked : String
    , delays : List Delay
    , can : List String
    }


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


text : String -> Decoder String
text name =
    D.field name D.string


int : String -> Decoder Int
int name =
    D.field name D.int


currency : Decoder Money.Currency
currency =
    D.field "currency" (D.map (Money.currency >> Maybe.withDefault Money.nok) D.string)


money : Money.Currency -> String -> Decoder Money
money code name =
    D.field name (Money.minorDecoder code)


can : Decoder (List String)
can =
    D.field "actions" (D.list (text "id"))


requestDecoder : Decoder Request
requestDecoder =
    D.succeed Request
        |> andMap (text "id")
        |> andMap (int "revision")
        |> andMap (text "number")
        |> andMap (text "status")
        |> andMap (text "product")
        |> andMap (text "sku")
        |> andMap (text "warehouse")
        |> andMap (int "quantity")
        |> andMap (text "needBy")
        |> andMap (text "answerBy")
        |> andMap (text "message")
        |> andMap currency
        |> andMap (D.field "offers" (D.list offerDecoder))
        |> andMap can


offerDecoder : Decoder Offer
offerDecoder =
    currency
        |> D.andThen
            (\code ->
                D.succeed Offer
                    |> andMap (text "id")
                    |> andMap (text "status")
                    |> andMap (money code "price")
                    |> andMap (money code "shipping")
                    |> andMap (money code "total")
                    |> andMap (int "minimum")
                    |> andMap (int "quantity")
                    |> andMap (text "due")
                    |> andMap (text "validUntil")
                    |> andMap (text "remark")
            )


purchaseDecoder : Decoder Purchase
purchaseDecoder =
    currency
        |> D.andThen
            (\code ->
                D.succeed Purchase
                    |> andMap (text "id")
                    |> andMap (int "revision")
                    |> andMap (text "number")
                    |> andMap (text "status")
                    |> andMap (text "warehouse")
                    |> andMap (D.field "lines" (D.list (D.map7 Line (text "id") (text "sku") (text "product") (int "quantity") (int "received") (money code "price") (money code "amount"))))
                    |> andMap (money code "shipping")
                    |> andMap (money code "total")
                    |> andMap (text "due")
                    |> andMap (text "asked")
                    |> andMap (D.field "delays" (D.list (D.map4 Delay (text "from") (text "to") (text "reason") (text "at"))))
                    |> andMap can
            )
