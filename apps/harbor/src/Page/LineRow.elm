module Page.LineRow exposing (Row, amounts, cells, encodeRow, rowDecoder, sameLines)

{-| One line of a sales document as the grid of `Page.Lines` holds it: how it is read and sent, the
values a person can change, and what it comes to.
-}

import Availability
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Date as Date
import Lines


type alias Row =
    { id : String
    , product : String
    , productTitle : String
    , site : Maybe String
    , quantity : Maybe Float
    , price : Maybe Int
    , discount : Maybe Float
    , due : Maybe Date.Date
    , priceList : String
    , priceFrom : String
    , cost : Int
    , vatBp : Int
    , availability : Maybe Availability.Line
    }


amounts : Row -> Maybe Lines.Amounts
amounts row =
    Maybe.map2 (\q p -> { quantity = round q, price = p, discountBp = Lines.percentToBasisPoints (Maybe.withDefault 0 row.discount), vatBp = row.vatBp, cost = row.cost })
        row.quantity
        row.price


{-| The values of a row that a person can change, for `Lines.replay` and the list of their changes.
-}
cells : List (Lines.Cell Row)
cells =
    [ { name = "site", text = .site >> Maybe.withDefault "", copy = \from to -> { to | site = from.site } }
    , { name = "quantity", text = .quantity >> Maybe.map String.fromFloat >> Maybe.withDefault "", copy = \from to -> { to | quantity = from.quantity } }
    , { name = "price", text = .price >> Maybe.map String.fromInt >> Maybe.withDefault "", copy = \from to -> { to | price = from.price } }
    , { name = "discount", text = .discount >> Maybe.map String.fromFloat >> Maybe.withDefault "", copy = \from to -> { to | discount = from.discount } }
    , { name = "due", text = .due >> Maybe.map Date.toIso >> Maybe.withDefault "", copy = \from to -> { to | due = from.due } }
    ]


{-| What a person can change is the same in both.
-}
sameLines : List Row -> List Row -> Bool
sameLines a b =
    let
        typed row =
            row.id :: row.product :: List.map (\cell -> cell.text row) cells
    in
    List.map typed a == List.map typed b


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> field "id" D.string
        |> field "product" D.string
        |> field "productTitle" D.string
        |> field "site" (D.map Just D.string)
        |> field "quantity" (D.map (toFloat >> Just) D.int)
        |> field "price" (D.map Just D.int)
        |> field "discount" (D.map (\bp -> Just (Lines.basisPointsToPercent bp)) D.int)
        |> optional "due" (D.map Date.fromIso D.string) Nothing
        |> optional "priceList" D.string ""
        |> optional "priceFrom" D.string ""
        -- A role without margin.read is told no cost.
        |> optional "cost" D.int 0
        |> field "vatBp" D.int
        |> optional "availability" (D.map Just Availability.decoder) Nothing


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)


optional : String -> Decoder a -> a -> Decoder (a -> b) -> Decoder b
optional name decoder fallback =
    D.map2 (|>) (D.oneOf [ D.field name decoder, D.succeed fallback ])


encodeRow : Row -> E.Value
encodeRow row =
    E.object
        [ ( "id", E.string row.id )
        , ( "product", E.string row.product )
        , ( "site", E.string (Maybe.withDefault "" row.site) )
        , ( "quantity", E.int (Maybe.map round row.quantity |> Maybe.withDefault 0) )
        , ( "price", E.int (Maybe.withDefault 0 row.price) )
        , ( "discount", E.int (Lines.percentToBasisPoints (Maybe.withDefault 0 row.discount)) )
        , ( "due", E.string (Maybe.map Date.toIso row.due |> Maybe.withDefault "") )
        ]
