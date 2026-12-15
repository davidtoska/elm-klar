module Api.Customers exposing (AddressRow, Hit, addressesDecoder, addressesUrl, hitsDecoder, searchUrl)

{-| What the order form asks for besides the order: the customers that match what the person
types (`Select.serverSearch`, at most 25) and the addresses of one customer.
-}

import Json.Decode as D exposing (Decoder)
import Url


{-| A customer in the search, with the address and window of the customer's latest order.
-}
type alias Hit =
    { id : Int
    , number : String
    , name : String
    , segment : String
    , addressId : Maybe Int
    , street : String
    , postalCode : String
    , city : String
    , windowFromMin : Maybe Int
    , windowToMin : Maybe Int
    }


type alias AddressRow =
    { id : Int
    , kind : String
    , label : String
    , street : String
    , postalCode : String
    , city : String
    }


searchUrl : String -> String
searchUrl text =
    "/api/customers/search?q=" ++ Url.percentEncode text


addressesUrl : Int -> String
addressesUrl customer =
    "/api/addresses?kind=site&customer=" ++ String.fromInt customer


hitsDecoder : Decoder (List Hit)
hitsDecoder =
    D.field "items" (D.list hit)


addressesDecoder : Decoder (List AddressRow)
addressesDecoder =
    D.field "items" (D.list addressRow)


hit : Decoder Hit
hit =
    D.map8 (\id number name segment addressId street postalCode city -> Hit id number name segment addressId street postalCode city Nothing Nothing)
        (D.field "id" D.int)
        (D.field "number" D.string)
        (D.field "name" D.string)
        (D.field "segment" D.string)
        (D.field "addressId" (D.nullable D.int))
        (D.field "street" D.string)
        (D.field "postalCode" D.string)
        (D.field "city" D.string)
        |> D.andThen
            (\partial ->
                D.map2 (\from to -> { partial | windowFromMin = from, windowToMin = to })
                    (D.field "windowFromMin" (D.nullable D.int))
                    (D.field "windowToMin" (D.nullable D.int))
            )


addressRow : Decoder AddressRow
addressRow =
    D.map6 AddressRow
        (D.field "id" D.int)
        (D.field "kind" D.string)
        (D.field "label" D.string)
        (D.field "street" D.string)
        (D.field "postalCode" D.string)
        (D.field "city" D.string)
