module Api.WorkOrders exposing (Detail, Line, Row, bookHref, detailDecoder, rowDecoder)

{-| What the work order screens (plan screen 24) ask the server for: the list rows, and one
order with its lines, its trail and the status changes the server allows from its status.
-}

import Json.Decode as D exposing (Decoder)
import Url


type alias Row =
    { id : Int
    , number : String
    , vehicleId : Int
    , plate : String
    , planId : Maybe Int
    , kind : String
    , title : String
    , status : String
    , dueOn : String
    , fromOn : Maybe String
    , toOn : Maybe String
    , workshop : String
    , totalMinor : Int
    , currency : String
    , version : Int
    }


type alias Line =
    { description : String
    , qtyX100 : Int
    , unitMinor : Int
    , totalMinor : Int
    }


type alias Detail =
    { row : Row
    , planTitle : Maybe String
    , odometerKm : Maybe Int
    , vehicleKm : Int
    , labourMinor : Int
    , partsMinor : Int
    , note : String
    , completedAt : Maybe String
    , lines : List Line
    , actions : List String
    , opened : List String
    }


required : String -> Decoder a -> Decoder (a -> b) -> Decoder b
required name decoder =
    D.map2 (|>) (D.field name decoder)


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> required "id" D.int
        |> required "number" D.string
        |> required "vehicleId" D.int
        |> required "plate" D.string
        |> required "planId" (D.nullable D.int)
        |> required "kind" D.string
        |> required "title" D.string
        |> required "status" D.string
        |> required "dueOn" D.string
        |> required "fromOn" (D.nullable D.string)
        |> required "toOn" (D.nullable D.string)
        |> required "workshop" D.string
        |> required "totalMinor" D.int
        |> required "currency" D.string
        |> required "version" D.int


lineDecoder : Decoder Line
lineDecoder =
    D.map4 Line
        (D.field "description" D.string)
        (D.field "qtyX100" D.int)
        (D.field "unitMinor" D.int)
        (D.field "totalMinor" D.int)


detailDecoder : Decoder Detail
detailDecoder =
    D.succeed Detail
        |> D.map2 (|>) rowDecoder
        |> required "planTitle" (D.nullable D.string)
        |> required "odometerKm" (D.nullable D.int)
        |> required "vehicleKm" D.int
        |> required "labourMinor" D.int
        |> required "partsMinor" D.int
        |> required "note" D.string
        |> required "completedAt" (D.nullable D.string)
        |> required "lines" (D.list lineDecoder)
        |> required "actions" (D.list D.string)
        |> required "opened" (D.list D.string)


{-| "Book workshop" from a plan: the work order form with the vehicle, the plan and the plan's title filled in.
-}
bookHref : Int -> Int -> String -> String
bookHref vehicleId planId title =
    "/work-orders/new?vehicle=" ++ String.fromInt vehicleId ++ "&plan=" ++ String.fromInt planId ++ "&title=" ++ Url.percentEncode title
