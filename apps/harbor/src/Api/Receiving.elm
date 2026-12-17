module Api.Receiving exposing (Item, Line, Posted, itemsDecoder, receive, receiveTransfer)

{-| The receiving desk's data (H18): what is expected (`P/receiving`) and the two commands, the
purchase's `receive-lines` and the transfer's `receive`.
-}

import Api exposing (Failure)
import Api.Records exposing (Outcome)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E


type alias Line =
    { id : String
    , product : String
    , title : String
    , sku : String
    , ean : String
    , expected : Int
    , due : String
    }


type alias Item =
    { id : String
    , kind : String
    , title : String
    , status : String
    , revision : Int
    , supplier : String
    , warehouse : String
    , warehouseTitle : String
    , due : String
    , bucket : String
    , open : Int
    , lines : List Line
    }


type alias Posted =
    { line : String, received : Int, damaged : Int, bin : String }


itemsDecoder : Decoder (List Item)
itemsDecoder =
    D.field "items" (D.list item)


item : Decoder Item
item =
    D.succeed Item
        |> andMap (D.field "id" D.string)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "revision" D.int)
        |> andMap (text "supplierTitle")
        |> andMap (text "warehouse")
        |> andMap (text "warehouseTitle")
        |> andMap (text "due")
        |> andMap (text "bucket")
        |> andMap (D.field "open" D.int)
        |> andMap (D.field "lines" (D.list line))


line : Decoder Line
line =
    D.succeed Line
        |> andMap (D.field "id" D.string)
        |> andMap (text "product")
        |> andMap (text "title")
        |> andMap (text "sku")
        |> andMap (text "ean")
        |> andMap (D.field "expected" D.int)
        |> andMap (text "due")


text : String -> Decoder String
text key =
    D.oneOf [ D.field key D.string, D.succeed "" ]


{-| `receive-lines`: the typed rows, the ids of the files staged on the purchase as evidence, the
bin of the whole receipt and the note (a manager's reason above the tolerance).
-}
receive : (String -> String) -> String -> Item -> { rows : List Posted, evidence : List String, bin : String, note : String } -> (Result Failure Outcome -> msg) -> Cmd msg
receive scope key purchase input toMsg =
    let
        row r =
            E.object [ ( "line", E.string r.line ), ( "received", E.int r.received ), ( "damaged", E.int r.damaged ), ( "bin", E.string r.bin ) ]

        body =
            E.object
                [ ( "id", E.string key )
                , ( "action", E.string "receive-lines" )
                , ( "revision", E.int purchase.revision )
                , ( "fields"
                  , E.object
                        [ ( "lines", E.string (E.encode 0 (E.list row input.rows)) )
                        , ( "evidence", E.string (E.encode 0 (E.list E.string input.evidence)) )
                        , ( "bin", E.string input.bin )
                        , ( "reason", E.string input.note )
                        , ( "warehouse", E.string purchase.warehouse )
                        ]
                  )
                ]
    in
    Api.command key (scope ("purchases/" ++ purchase.id ++ "/commands")) body Api.Records.outcomeDecoder toMsg


receiveTransfer : (String -> String) -> String -> Item -> (Result Failure Outcome -> msg) -> Cmd msg
receiveTransfer scope key transfer toMsg =
    let
        body =
            E.object
                [ ( "id", E.string key )
                , ( "action", E.string "receive" )
                , ( "revision", E.int transfer.revision )
                , ( "fields", E.object [ ( "reason", E.string "Received at the receiving desk" ) ] )
                ]
    in
    Api.command key (scope ("transfers/" ++ transfer.id ++ "/commands")) body Api.Records.outcomeDecoder toMsg


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)
