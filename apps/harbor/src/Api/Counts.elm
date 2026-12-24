module Api.Counts exposing (Count, CountRow, Line, Posted, decoder, enter, row)

{-| A cycle count (H38): the page's `view` block and the command that saves the sheet. `expected`,
`variance` and `value` are missing while the server keeps the count blind for the reader.
-}

import Api exposing (Failure)
import Api.Records exposing (Action, Event, Outcome)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E


{-| `value` is minor units of NOK. `by` is the name of the person who counted the line.
-}
type alias Line =
    { batch : String, number : String, product : String, sku : String, title : String, bin : String, counted : Maybe Int, by : String, expected : Maybe Int, variance : Maybe Int, value : Maybe Int, over : Bool }


{-| What a count from before the line-by-line counts posted.
-}
type alias Posted =
    { batch : String, sku : String, title : String, bin : String, quantity : Int }


{-| `date` is the due day.
-}
type alias CountRow =
    { id : String, number : String, title : String, status : String, date : String, by : String, counted : Int, size : Int, differences : Int }


type alias Count =
    { id : String
    , title : String
    , status : String
    , revision : Int
    , actions : List Action
    , warehouse : String
    , aisle : String
    , due : String
    , by : String
    , approvedBy : String
    , recountReason : String
    , blind : Bool
    , ownCount : Bool
    , size : Int
    , counted : Int
    , differences : Int
    , over : Int
    , lines : List Line
    , posted : List Posted
    , history : List Event
    }


enter : (String -> String) -> { key : String, id : String, revision : Int, lines : List ( String, Maybe Int ) } -> (Result Failure Outcome -> msg) -> Cmd msg
enter scope command toMsg =
    let
        line ( batch, counted ) =
            E.object [ ( "batch", E.string batch ), ( "counted", Maybe.map E.int counted |> Maybe.withDefault E.null ) ]
    in
    Api.command command.key
        (scope ("counts/" ++ command.id ++ "/commands"))
        (E.object
            [ ( "id", E.string command.key )
            , ( "action", E.string "enter" )
            , ( "revision", E.int command.revision )
            , ( "fields", E.object [ ( "lines", E.string (E.encode 0 (E.list line command.lines)) ) ] )
            ]
        )
        Api.Records.outcomeDecoder
        toMsg


row : Decoder CountRow
row =
    D.succeed CountRow
        |> andMap (D.field "id" D.string)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "date" D.string)
        |> andMap (D.field "by" D.string)
        |> andMap (D.field "counted" D.int)
        |> andMap (D.field "size" D.int)
        |> andMap (D.field "differences" D.int)


decoder : Decoder Count
decoder =
    D.succeed Count
        |> andMap (D.at [ "record", "id" ] D.string)
        |> andMap (D.map2 (\number title -> number ++ " · " ++ (String.split " · " title |> List.drop 1 |> String.join " · " |> orElse title)) (D.at [ "view", "number" ] D.string) (D.at [ "record", "title" ] D.string))
        |> andMap (D.at [ "record", "status" ] D.string)
        |> andMap (D.at [ "record", "revision" ] D.int)
        |> andMap (D.field "actions" (D.list Api.Records.actionDecoder))
        |> inView "warehouseTitle" D.string
        |> inView "aisle" D.string
        |> inView "due" D.string
        |> inView "by" D.string
        |> inView "approvedBy" D.string
        |> inView "recountReason" D.string
        |> inView "blind" D.bool
        |> inView "ownCount" D.bool
        |> inView "size" D.int
        |> inView "counted" D.int
        |> inView "differences" D.int
        |> inView "over" D.int
        |> inView "lines" (D.list lineDecoder)
        |> inView "posted"
            (D.list
                (D.map5 Posted
                    (D.field "batch" D.string)
                    (D.field "sku" D.string)
                    (D.field "title" D.string)
                    (D.field "bin" D.string)
                    (D.field "quantity" D.int)
                )
            )
        |> andMap (D.oneOf [ D.field "history" (D.list Api.Records.eventDecoder), D.succeed [] ])


orElse : String -> String -> String
orElse other text =
    if text == "" then
        other

    else
        text


lineDecoder : Decoder Line
lineDecoder =
    let
        optional key =
            andMap (D.maybe (D.field key D.int))
    in
    D.succeed Line
        |> andMap (D.field "batch" D.string)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "product" D.string)
        |> andMap (D.field "sku" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "bin" D.string)
        |> optional "counted"
        |> andMap (D.field "by" D.string)
        |> optional "expected"
        |> optional "variance"
        |> optional "value"
        |> andMap (D.field "over" D.bool)


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


inView : String -> Decoder a -> Decoder (a -> b) -> Decoder b
inView key decode =
    andMap (D.at [ "view", key ] decode)
