module Api.Import exposing (Batch, Detail, Row, batchesDecoder, detailDecoder, encodeRow, fromNumber, toNumber)

{-| The CSV import: the batches and the rows of one. A cell is the text the file had, because the
server reads the file's own way of writing numbers and dates and says what it could not read.
-}

import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E


type alias Batch =
    { id : Int
    , filename : String
    , customerId : Int
    , customerName : String
    , status : String
    , rows : Int
    , problems : Int
    , newAddresses : Int
    , orders : Int
    , createdBy : String
    , createdAt : String
    , version : Int
    }


type alias Row =
    { line : Int
    , recipientName : String
    , recipientPhone : String
    , street : String
    , postalCode : String
    , dueOn : String
    , windowFrom : String
    , windowTo : String
    , weight : String
    , volume : String
    , parcels : String
    , cooled : String
    , price : String
    , reference : String
    , instructions : String
    , newAddress : Bool
    , problems : Dict String String
    , orderId : Maybe Int
    }


type alias Detail =
    { batch : Batch, rows : List Row }


with : String -> Decoder a -> Decoder (a -> b) -> Decoder b
with name decoder =
    D.map2 (|>) (D.field name decoder)


batchDecoder : Decoder Batch
batchDecoder =
    D.succeed Batch
        |> with "id" D.int
        |> with "filename" D.string
        |> with "customerId" D.int
        |> with "customerName" D.string
        |> with "status" D.string
        |> with "rows" D.int
        |> with "problems" D.int
        |> with "newAddresses" D.int
        |> with "orders" D.int
        |> with "createdBy" D.string
        |> with "createdAt" D.string
        |> with "version" D.int


batchesDecoder : Decoder (List Batch)
batchesDecoder =
    D.field "items" (D.list batchDecoder)


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> with "line" D.int
        |> with "recipientName" D.string
        |> with "recipientPhone" D.string
        |> with "street" D.string
        |> with "postalCode" D.string
        |> with "dueOn" D.string
        |> with "windowFrom" D.string
        |> with "windowTo" D.string
        |> with "weight" D.string
        |> with "volume" D.string
        |> with "parcels" D.string
        |> with "cooled" D.string
        |> with "price" D.string
        |> with "reference" D.string
        |> with "instructions" D.string
        |> with "newAddress" D.bool
        |> with "problems" (D.dict D.string)
        |> with "orderId" (D.nullable D.int)


detailDecoder : Decoder Detail
detailDecoder =
    D.map2 Detail (D.field "batch" batchDecoder) (D.field "items" (D.list rowDecoder))


encodeRow : Row -> E.Value
encodeRow row =
    E.object
        [ ( "line", E.int row.line )
        , ( "recipientName", E.string row.recipientName )
        , ( "recipientPhone", E.string row.recipientPhone )
        , ( "street", E.string row.street )
        , ( "postalCode", E.string row.postalCode )
        , ( "dueOn", E.string row.dueOn )
        , ( "windowFrom", E.string row.windowFrom )
        , ( "windowTo", E.string row.windowTo )
        , ( "weight", E.string row.weight )
        , ( "volume", E.string row.volume )
        , ( "parcels", E.string row.parcels )
        , ( "cooled", E.string row.cooled )
        , ( "price", E.string row.price )
        , ( "reference", E.string row.reference )
        , ( "instructions", E.string row.instructions )
        ]


{-| The number a file's text means, `Nothing` when it is none or unclear: three digits after a
single separator may be thousands or decimals, and the server refuses it too.
-}
toNumber : String -> Maybe Float
toNumber text =
    let
        plain =
            text |> String.filter (\c -> c /= ' ' && c /= '\u{00A0}') |> String.replace "," "."
    in
    case String.split "." plain of
        [ whole, decimals ] ->
            if String.length decimals == 3 && String.length whole <= 3 && not (String.startsWith "0" whole) then
                Nothing

            else
                String.toFloat plain

        _ ->
            String.toFloat plain


{-| The text of a number typed in the grid, never one the server reads as unclear: 1.234 is
written 1.2340.
-}
fromNumber : Maybe Float -> String
fromNumber value =
    case value of
        Nothing ->
            ""

        Just number ->
            let
                text =
                    String.fromFloat number
            in
            if String.contains "." text then
                text ++ "0"

            else
                text
