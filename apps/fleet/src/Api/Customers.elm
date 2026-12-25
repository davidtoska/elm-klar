module Api.Customers exposing (AddressRow, Change, Detail, Hit, Row, Site, Stats, TrailEntry, addressesDecoder, addressesUrl, detailDecoder, hitsDecoder, rowDecoder, searchUrl, statsDecoder)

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



-- THE CUSTOMER PAGES (F21)


{-| A customer as the list and the detail show it.
-}
type alias Row =
    { id : Int
    , number : String
    , name : String
    , orgNo : String
    , segment : String
    , contact : String
    , phone : String
    , email : String
    , serviceClass : String
    , invoiceRef : String
    , note : String
    , active : Bool
    , orders : Int
    , version : Int
    }


{-| A site address of a customer; `uses` is how many orders go to it.
-}
type alias Site =
    { id : Int
    , label : String
    , street : String
    , postalCode : String
    , city : String
    , depotId : Int
    , depotName : String
    , accessNote : String
    , uses : Int
    }


type alias TrailEntry =
    { id : Int, at : Int, userName : String, action : String, summary : String, changes : List Change }


{-| One field an edit changed, as the server wrote it in the audit detail (`from` and `to` as text).
-}
type alias Change =
    { field : String, from : String, to : String }


type alias Detail =
    { row : Row
    , sites : List Site
    , recipientCount : Int
    , trail : List TrailEntry
    }


type alias Stats =
    { orders90 : Int
    , onTimeRate : Maybe Float
    , failedRate : Maybe Float
    , revenueMinor : Int
    , weeks : List ( String, Int )
    }


required : String -> Decoder a -> Decoder (a -> b) -> Decoder b
required name decoder =
    D.map2 (|>) (D.field name decoder)


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> required "id" D.int
        |> required "number" D.string
        |> required "name" D.string
        |> required "orgNo" D.string
        |> required "segment" D.string
        |> required "contact" D.string
        |> required "phone" D.string
        |> required "email" D.string
        |> required "serviceClass" D.string
        |> required "invoiceRef" D.string
        |> required "note" D.string
        |> required "active" D.bool
        |> required "orders" D.int
        |> required "version" D.int


siteDecoder : Decoder Site
siteDecoder =
    D.succeed Site
        |> required "id" D.int
        |> required "label" D.string
        |> required "street" D.string
        |> required "postalCode" D.string
        |> required "city" D.string
        |> required "depotId" D.int
        |> required "depotName" D.string
        |> required "accessNote" D.string
        |> required "uses" D.int


detailDecoder : Decoder Detail
detailDecoder =
    D.map4 Detail
        rowDecoder
        (D.field "addresses" (D.list siteDecoder))
        (D.field "recipientCount" D.int)
        (D.field "trail" (D.list trailEntryDecoder))


trailEntryDecoder : Decoder TrailEntry
trailEntryDecoder =
    D.succeed TrailEntry
        |> required "id" D.int
        |> required "at" D.int
        |> required "userName" D.string
        |> required "action" D.string
        |> required "summary" D.string
        |> required "detail" (D.oneOf [ D.field "changes" (D.list changeDecoder), D.succeed [] ])


changeDecoder : Decoder Change
changeDecoder =
    let
        text =
            D.oneOf [ D.string, D.map String.fromInt D.int, D.map flag D.bool ]

        flag on =
            if on then
                "true"

            else
                "false"
    in
    D.map3 Change (D.field "field" D.string) (D.field "from" text) (D.field "to" text)


statsDecoder : Decoder Stats
statsDecoder =
    D.succeed Stats
        |> required "orders90" D.int
        |> required "onTimeRate" (D.nullable D.float)
        |> required "failedRate" (D.nullable D.float)
        |> required "revenueMinor" D.int
        |> required "weeks" (D.list (D.map2 Tuple.pair (D.field "weekStart" D.string) (D.field "orders" D.int)))
