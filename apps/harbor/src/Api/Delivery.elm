module Api.Delivery exposing (Board, Group, Member, Note, NoteLine, PickRow, Released, boardDecoder, bulk, groupCommand, noteDecoder, pickDecoder)

{-| The delivery board and the pick list (H19): `P/shipments/board`, `P/shipments/pick` and the
group command `P/deliveries/{number}/commands`.
-}

import Api exposing (Failure)
import Api.Records exposing (Outcome)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E


type alias Member =
    { id : String, title : String, status : String, quantity : Int }


type alias Group =
    { delivery : String
    , number : String
    , order : String
    , orderTitle : String
    , customer : String
    , site : String
    , due : String
    , status : String
    , lines : Int
    , quantity : Int
    , held : String
    , members : List Member
    }


type alias Board =
    { date : String, columns : List String, groups : List Group, pickingLimit : Int }


type alias PickRow =
    { id : String
    , shipment : String
    , shipmentTitle : String
    , delivery : String
    , orderTitle : String
    , site : String
    , bin : String
    , productTitle : String
    , sku : String
    , batch : String
    , batchNumber : String
    , toPick : Int
    , held : Bool
    }


boardDecoder : Decoder Board
boardDecoder =
    D.map4 Board
        (D.field "date" D.string)
        (D.field "columns" (D.list D.string))
        (D.field "groups" (D.list group))
        (D.at [ "wip", "picking" ] D.int)


group : Decoder Group
group =
    D.succeed Group
        |> andMap (D.field "delivery" D.string)
        |> andMap (text "number")
        |> andMap (text "order")
        |> andMap (text "orderTitle")
        |> andMap (text "customerTitle")
        |> andMap (text "site")
        |> andMap (text "due")
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "lines" D.int)
        |> andMap (D.field "quantity" D.int)
        |> andMap (text "held")
        |> andMap (D.field "shipments" (D.list member))


member : Decoder Member
member =
    D.map4 Member (D.field "id" D.string) (text "title") (D.field "status" D.string) (D.field "quantity" D.int)


pickDecoder : Decoder (List PickRow)
pickDecoder =
    D.field "items" (D.list pickRow)


pickRow : Decoder PickRow
pickRow =
    D.succeed PickRow
        |> andMap (D.map2 (\s b -> s ++ "/" ++ b) (D.field "shipment" D.string) (D.field "batch" D.string))
        |> andMap (D.field "shipment" D.string)
        |> andMap (text "shipmentTitle")
        |> andMap (text "delivery")
        |> andMap (text "orderTitle")
        |> andMap (text "site")
        |> andMap (text "bin")
        |> andMap (text "productTitle")
        |> andMap (text "sku")
        |> andMap (D.field "batch" D.string)
        |> andMap (D.field "batchNumber" D.string)
        |> andMap (D.field "toPick" D.int)
        |> andMap (D.oneOf [ D.field "held" D.bool, D.succeed False ])


text : String -> Decoder String
text key =
    D.oneOf [ D.field key D.string, D.succeed "" ]


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


{-| One action on every shipment of a delivery group, all or nothing.
-}
groupCommand : (String -> String) -> String -> String -> String -> String -> (Result Failure Outcome -> msg) -> Cmd msg
groupCommand scope key number action reason toMsg =
    let
        body =
            E.object
                [ ( "id", E.string key )
                , ( "action", E.string action )
                , ( "revision", E.int 0 )
                , ( "fields", E.object [ ( "reason", E.string reason ) ] )
                ]
    in
    Api.command key (scope ("deliveries/" ++ number ++ "/commands")) body Api.Records.outcomeDecoder toMsg


type alias NoteLine =
    { sku : String, product : String, quantity : Int, batches : List ( String, Int ) }


type alias Note =
    { number : String, order : String, customer : String, language : String, site : String, due : String, lines : List NoteLine }


{-| The delivery note of a group (`P/deliveries/{number}`): lines with the batch numbers picked.
-}
noteDecoder : Decoder Note
noteDecoder =
    D.map7 Note
        (D.field "number" D.string)
        (text "order")
        (text "customer")
        (text "language")
        (text "site")
        (text "due")
        (D.field "lines" (D.list noteLine))


noteLine : Decoder NoteLine
noteLine =
    D.map4 NoteLine
        (text "sku")
        (text "product")
        (D.field "quantity" D.int)
        (D.field "batches" (D.list (D.map2 Tuple.pair (D.field "batch" D.string) (D.field "quantity" D.int))))


type alias Released =
    { id : String, title : String, done : Bool, reason : String }


{-| One line per record of a bulk command (`P/orders/bulk/release`, `P/purchases/bulk/place`): done, or refused with the
server's reason; the other orders go through either way.
-}
releasedDecoder : Decoder (List Released)
releasedDecoder =
    D.field "results"
        (D.list
            (D.map4 Released
                (D.field "id" D.string)
                (D.field "title" D.string)
                (D.field "done" D.bool)
                (text "reason")
            )
        )


bulk : (String -> String) -> String -> String -> String -> List String -> (Result Failure (List Released) -> msg) -> Cmd msg
bulk scope kind action key ids toMsg =
    Api.command key
        (scope (kind ++ "/bulk/" ++ action))
        (E.object [ ( "id", E.string key ), ( "ids", E.list E.string ids ) ])
        releasedDecoder
        toMsg
