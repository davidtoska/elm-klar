module Api.Report exposing (Aged, Data(..), Delivery, Lost, Month, OnTime, Receivables, Sales, SalesRow, decoder)

{-| The three reports (H23): the headline and the rows of one answer, amounts in minor units of NOK.
-}

import Api.Reports exposing (Point, pointDecoder)
import Json.Decode as D exposing (Decoder)


type Data
    = SalesData Sales
    | DeliveryData Delivery
    | ReceivablesData Receivables


type alias Sales =
    { from : String
    , to : String
    , group : String
    , revenue : Int
    , margin : Maybe Int
    , orders : Int
    , rows : List SalesRow
    , months : List Month
    , lost : List Lost
    }


type alias SalesRow =
    { key : String, label : String, orders : Int, revenue : Int, margin : Maybe Int, kind : String, query : String }


type alias Month =
    { month : String, answered : Int, won : Int }


type alias Lost =
    { reason : String, count : Int, value : Int, query : String }


type alias Delivery =
    { from : String, to : String, due : Int, onTime : Int, weeks : List OnTime, reasons : List Point, suppliers : List OnTime }


type alias OnTime =
    { key : String, label : String, due : Int, onTime : Int, kind : String, query : String }


type alias Receivables =
    { date : String, names : List String, buckets : List Int, total : Int, overdue : Int, rows : List Aged }


type alias Aged =
    { customer : String, name : String, invoices : Int, buckets : List Int, total : Int, overdue : Int, query : String }


decoder : String -> Decoder Data
decoder report =
    case report of
        "sales" ->
            D.map SalesData salesDecoder

        "delivery" ->
            D.map DeliveryData deliveryDecoder

        _ ->
            D.map ReceivablesData receivablesDecoder


salesDecoder : Decoder Sales
salesDecoder =
    D.map8 (\from to group revenue margin orders rows ( months, lost ) -> Sales from to group revenue margin orders rows months lost)
        (D.field "from" D.string)
        (D.field "to" D.string)
        (D.field "group" D.string)
        (D.field "revenue" D.int)
        (D.field "margin" (D.nullable D.int))
        (D.field "orders" D.int)
        (D.field "rows"
            (D.list
                (D.map7 SalesRow
                    (D.field "key" D.string)
                    (D.field "label" D.string)
                    (D.field "orders" D.int)
                    (D.field "revenue" D.int)
                    (D.field "margin" (D.nullable D.int))
                    (D.field "kind" D.string)
                    (D.field "query" D.string)
                )
            )
        )
        (D.map2 Tuple.pair
            (D.field "conversion" (D.list (D.map3 Month (D.field "month" D.string) (D.field "answered" D.int) (D.field "won" D.int))))
            (D.field "lost" (D.list (D.map4 Lost (D.field "reason" D.string) (D.field "count" D.int) (D.field "value" D.int) (D.field "query" D.string))))
        )


deliveryDecoder : Decoder Delivery
deliveryDecoder =
    D.map7 Delivery
        (D.field "from" D.string)
        (D.field "to" D.string)
        (D.field "due" D.int)
        (D.field "onTime" D.int)
        (D.field "rows" (D.list onTimeDecoder))
        (D.field "reasons" (D.list pointDecoder))
        (D.field "suppliers" (D.list onTimeDecoder))


onTimeDecoder : Decoder OnTime
onTimeDecoder =
    D.map6 OnTime
        (D.field "key" D.string)
        (D.field "label" D.string)
        (D.field "due" D.int)
        (D.field "onTime" D.int)
        (D.field "kind" D.string)
        (D.field "query" D.string)


receivablesDecoder : Decoder Receivables
receivablesDecoder =
    D.map6 Receivables
        (D.field "date" D.string)
        (D.field "names" (D.list D.string))
        (D.field "buckets" (D.list D.int))
        (D.field "total" D.int)
        (D.field "overdue" D.int)
        (D.field "rows"
            (D.list
                (D.map7 Aged
                    (D.field "customer" D.string)
                    (D.field "name" D.string)
                    (D.field "invoices" D.int)
                    (D.field "buckets" (D.list D.int))
                    (D.field "total" D.int)
                    (D.field "overdue" D.int)
                    (D.field "query" D.string)
                )
            )
        )
