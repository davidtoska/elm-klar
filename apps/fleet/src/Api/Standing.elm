module Api.Standing exposing (Answer, Standing, answerDecoder, decoder, stopBody)

{-| Standing orders (`GET /api/standing-orders?customer=` and the answers of its writes): a delivery
that repeats, the days from today on that it covers, and how many orders it has made.
-}

import Json.Decode as D exposing (Decoder)
import Json.Encode as E


type alias Standing =
    { id : Int
    , addressId : Int
    , street : String
    , city : String
    , rrule : String
    , startOn : String
    , windowFromMin : Int
    , windowToMin : Int
    , weightG : Int
    , volumeL : Int
    , parcels : Int
    , cooled : Bool
    , priceMinor : Int
    , active : Bool
    , version : Int
    , dates : List String
    , orders : Int
    , due : Int
    }


{-| A save or a press on "Make the orders": the row, and the numbers of the orders it made.
-}
type alias Answer =
    { standing : Standing, made : List String }


with : String -> Decoder a -> Decoder (a -> b) -> Decoder b
with name field =
    D.map2 (|>) (D.field name field)


decoder : Decoder Standing
decoder =
    D.succeed Standing
        |> with "id" D.int
        |> with "addressId" D.int
        |> with "street" D.string
        |> with "city" D.string
        |> with "rrule" D.string
        |> with "startOn" D.string
        |> with "windowFromMin" D.int
        |> with "windowToMin" D.int
        |> with "weightG" D.int
        |> with "volumeL" D.int
        |> with "parcels" D.int
        |> with "cooled" D.bool
        |> with "priceMinor" D.int
        |> with "active" D.bool
        |> with "version" D.int
        |> with "dates" (D.list D.string)
        |> with "orders" D.int
        |> with "due" D.int


answerDecoder : Decoder Answer
answerDecoder =
    D.map2 Answer (D.field "standing" decoder) (D.field "made" (D.list D.string))


stopBody : Standing -> E.Value
stopBody s =
    E.object [ ( "version", E.int s.version ), ( "active", E.bool False ) ]
