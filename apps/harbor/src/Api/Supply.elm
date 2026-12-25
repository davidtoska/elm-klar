module Api.Supply exposing
    ( Line
    , Purchase
    , Suggestion
    , createPurchases
    , purchaseDecoder
    , suggestionsDecoder
    )

{-| The supply screens' types and decoders (H17): a suggestion of `P/replenishment`, the
command `create-purchases` and the purchase page (`P/purchases/{id}`, its `view` block).
-}

import Api exposing (Failure)
import Api.Records exposing (Action, Event, Record)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Money as Money exposing (Money)
import Page.Approval as Approval exposing (Approval)


type alias Suggestion =
    { id : String
    , product : String
    , number : String
    , title : String
    , warehouse : String
    , warehouseTitle : String
    , available : Int
    , demand : Int
    , incoming : Int
    , point : Int
    , projected : Int
    , drafted : Int
    , quantity : Int
    , supplier : String
    , supplierTitle : String
    , currency : String
    , amount : Money
    , due : String
    }


suggestionsDecoder : Decoder (List Suggestion)
suggestionsDecoder =
    D.field "items" (D.list suggestionDecoder)


suggestionDecoder : Decoder Suggestion
suggestionDecoder =
    D.succeed Suggestion
        |> andMap (D.field "id" D.string)
        |> andMap (D.field "product" D.string)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "warehouse" D.string)
        |> andMap (D.field "warehouseTitle" D.string)
        |> andMap (D.field "available" D.int)
        |> andMap (D.field "demand" D.int)
        |> andMap (D.field "incoming" D.int)
        |> andMap (D.field "point" D.int)
        |> andMap (D.field "projected" D.int)
        |> andMap (D.field "drafted" D.int)
        |> andMap (D.field "quantity" D.int)
        |> andMap (D.field "supplier" D.string)
        |> andMap (D.field "supplierTitle" D.string)
        |> andMap (D.field "currency" D.string)
        |> andMap (D.field "amountNok" (Money.minorDecoder Money.nok))
        |> andMap (D.field "due" D.string)


{-| The command of the replenishment screen: the selected rows as product, warehouse and quantity.
-}
createPurchases : (String -> String) -> String -> List Suggestion -> (Result Failure (List String) -> msg) -> Cmd msg
createPurchases scope key selected toMsg =
    let
        line s =
            E.object [ ( "product", E.string s.product ), ( "warehouse", E.string s.warehouse ), ( "quantity", E.int s.quantity ) ]

        body =
            E.object
                [ ( "id", E.string key )
                , ( "action", E.string "create-purchases" )
                , ( "revision", E.int 0 )
                , ( "fields", E.object [ ( "lines", E.string (E.encode 0 (E.list line selected)) ) ] )
                ]
    in
    Api.change key "POST" (scope "replenishment/commands") (Just body) createdDecoder toMsg


createdDecoder : Decoder (List String)
createdDecoder =
    D.oneOf [ D.field "records" (D.list D.string), D.map List.singleton (D.field "record" D.string) ]


type alias Line =
    { id : String
    , product : String
    , title : String
    , sku : String
    , quantity : Int
    , received : Int
    , invoiced : Int
    , cost : Int
    , due : String
    , amount : Int
    }


type alias Purchase =
    { id : String
    , title : String
    , status : String
    , revision : Int
    , actions : List Action
    , lines : List Line
    , currency : String
    , shipping : Int
    , total : Int
    , supplier : String
    , supplierTitle : String
    , warehouse : String
    , warehouseTitle : String
    , due : String
    , overlimit : Bool
    , approval : Approval
    , receipts : List Record
    , invoices : List Record
    , history : List Event
    , returned : Maybe Approval.Returned
    }


purchaseDecoder : Decoder Purchase
purchaseDecoder =
    let
        text key =
            D.oneOf [ D.field key D.string, D.succeed "" ]

        int key =
            D.oneOf [ D.field key D.int, D.succeed 0 ]

        related kind =
            D.oneOf [ D.field "related" (D.list Api.Records.recordDecoder |> D.map (List.filter (\r -> r.kind == kind))), D.succeed [] ]

        line =
            D.succeed Line
                |> andMap (text "id")
                |> andMap (text "product")
                |> andMap (text "title")
                |> andMap (text "sku")
                |> andMap (int "quantity")
                |> andMap (int "received")
                |> andMap (int "invoiced")
                |> andMap (int "cost")
                |> andMap (text "due")
                |> andMap (int "amount")
    in
    D.succeed Purchase
        |> andMap (D.at [ "record", "id" ] D.string)
        |> andMap (D.at [ "record", "title" ] D.string)
        |> andMap (D.at [ "record", "status" ] D.string)
        |> andMap (D.at [ "record", "revision" ] D.int)
        |> andMap (D.field "actions" (D.list Api.Records.actionDecoder))
        |> andMap (D.at [ "view", "lines" ] (D.list line))
        |> andMap (D.at [ "view" ] (text "currency"))
        |> andMap (D.at [ "view" ] (int "shipping"))
        |> andMap (D.at [ "view" ] (int "total"))
        |> andMap (D.at [ "view" ] (text "supplier"))
        |> andMap (D.at [ "view" ] (text "supplierTitle"))
        |> andMap (D.at [ "view" ] (text "warehouse"))
        |> andMap (D.at [ "view" ] (text "warehouseTitle"))
        |> andMap (D.at [ "view" ] (text "due"))
        |> andMap (D.at [ "view", "overlimit" ] D.bool)
        |> andMap (D.at [ "view", "approval" ] Approval.decoder)
        |> andMap (related "receipts")
        |> andMap (related "invoices")
        |> andMap (D.oneOf [ D.field "history" (D.list Api.Records.eventDecoder), D.succeed [] ])
        |> andMap (D.field "view" Approval.returnedDecoder)


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)
