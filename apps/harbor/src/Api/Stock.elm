module Api.Stock exposing
    ( Batch
    , Level
    , Movement
    , Reservation
    , Shipment
    , batchDecoder
    , free
    , levelDecoder
    , movementDecoder
    )

{-| The stock screens' types and decoders (H16): a level row of `P/stock-levels`, a movement of
`P/movements` and the batch page (`P/stock/{id}`, its `view` block).
-}

import Api.Records exposing (Action)
import Json.Decode as D exposing (Decoder)
import Klar.Money as Money exposing (Money)


type alias Level =
    { product : String
    , number : String
    , title : String
    , category : String
    , warehouse : String
    , warehouseTitle : String
    , onHand : Int
    , held : Int
    , reserved : Int
    , incoming : Int
    , available : Int
    , value : Money
    , below : Bool
    , point : Int
    }


levelDecoder : Decoder Level
levelDecoder =
    D.succeed Level
        |> andMap (D.field "product" D.string)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "category" D.string)
        |> andMap (D.field "warehouse" D.string)
        |> andMap (D.field "warehouseTitle" D.string)
        |> andMap (D.field "onHand" D.int)
        |> andMap (D.field "held" D.int)
        |> andMap (D.field "reserved" D.int)
        |> andMap (D.field "incoming" D.int)
        |> andMap (D.field "available" D.int)
        |> andMap (D.field "value" (Money.minorDecoder Money.nok))
        |> andMap (D.field "belowReorder" D.bool)
        |> andMap (D.field "reorderPoint" D.int)


type alias Movement =
    { id : Int
    , at : String
    , batch : String
    , batchNumber : String
    , number : String
    , title : String
    , warehouseTitle : String
    , kind : String
    , quantity : Int
    , reason : String
    , actor : String
    }


movementDecoder : Decoder Movement
movementDecoder =
    D.succeed Movement
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "at" D.string)
        |> andMap (D.field "batch" D.string)
        |> andMap (D.field "batchNumber" D.string)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "warehouseTitle" D.string)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "quantity" D.int)
        |> andMap (D.field "reason" D.string)
        |> andMap (D.field "actorName" D.string)


type alias Reservation =
    { order : String, number : String, title : String, quantity : Int }


type alias Shipment =
    { id : String, title : String, status : String, order : String }


type alias Batch =
    { id : String
    , title : String
    , status : String
    , revision : Int
    , actions : List Action
    , bin : String
    , received : String
    , product : String
    , productTitle : String
    , warehouse : String
    , warehouseTitle : String
    , inScope : Bool
    , onHand : Int
    , reserved : Int
    , ledger : List Movement
    , balances : List Int
    , reservations : List Reservation
    , shipments : List Shipment
    }


{-| What can still be promised from a batch: nothing while it is on hold, as on the product page.
-}
free : Batch -> Int
free batch =
    if batch.status == "available" then
        batch.onHand - batch.reserved

    else
        0


batchDecoder : Decoder Batch
batchDecoder =
    let
        text key =
            D.oneOf [ D.field key D.string, D.succeed "" ]

        line =
            D.map2 Tuple.pair
                (D.succeed Movement
                    |> andMap (D.field "id" D.int)
                    |> andMap (D.field "at" D.string)
                    |> andMap (D.succeed "")
                    |> andMap (D.succeed "")
                    |> andMap (D.succeed "")
                    |> andMap (D.succeed "")
                    |> andMap (D.succeed "")
                    |> andMap (D.field "kind" D.string)
                    |> andMap (D.field "quantity" D.int)
                    |> andMap (D.field "reason" D.string)
                    |> andMap (D.field "actorName" D.string)
                )
                (D.field "balance" D.int)
    in
    D.succeed Batch
        |> andMap (D.at [ "record", "id" ] D.string)
        |> andMap (D.at [ "record", "title" ] D.string)
        |> andMap (D.at [ "record", "status" ] D.string)
        |> andMap (D.at [ "record", "revision" ] D.int)
        |> andMap (D.field "actions" (D.list Api.Records.actionDecoder))
        |> andMap (D.at [ "record", "data" ] (text "bin"))
        |> andMap (D.at [ "record", "data" ] (text "received"))
        |> andMap (D.at [ "record", "data" ] (text "product"))
        |> andMap (D.at [ "view" ] (text "productTitle"))
        |> andMap (D.at [ "view" ] (text "warehouse"))
        |> andMap (D.at [ "view" ] (text "warehouseTitle"))
        |> andMap (D.at [ "view", "inScope" ] D.bool)
        |> andMap (D.at [ "view", "onHand" ] D.int)
        |> andMap (D.at [ "view", "reserved" ] D.int)
        |> andMap (D.at [ "view", "ledger" ] (D.list line |> D.map (List.map Tuple.first)))
        |> andMap (D.at [ "view", "ledger" ] (D.list line |> D.map (List.map Tuple.second)))
        |> andMap
            (D.at [ "view", "reservations" ]
                (D.list
                    (D.map4 Reservation
                        (D.field "order" D.string)
                        (D.field "number" D.string)
                        (D.field "title" D.string)
                        (D.field "quantity" D.int)
                    )
                )
            )
        |> andMap
            (D.at [ "view", "shipments" ]
                (D.list
                    (D.map4 Shipment
                        (D.field "id" D.string)
                        (D.field "title" D.string)
                        (D.field "status" D.string)
                        (D.field "order" D.string)
                    )
                )
            )


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)
