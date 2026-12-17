module Api.Budget exposing (Budget, Line, budgetDecoder, encodeSave)

{-| The budget of one fiscal year (S24b). Amounts are NOK minor units in the account's natural
direction (income credited, cost debited); a line carries its four quarters in order.
-}

import Api.Json exposing (andMap, req)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Money as Money exposing (Money)


type alias Line =
    { code : String
    , name : String
    , nameNb : String
    , kind : String
    , quarters : List Money
    }


type alias Budget =
    { year : Int
    , thisYear : Int
    , version : Int
    , exists : Bool
    , lines : List Line
    }


lineDecoder : Decoder Line
lineDecoder =
    let
        money name =
            Decode.field name (Money.minorDecoder Money.nok)
    in
    Decode.succeed Line
        |> req "code" Decode.string
        |> req "name" Decode.string
        |> req "nameNb" Decode.string
        |> req "kind" Decode.string
        |> andMap (Decode.map4 (\a b c d -> [ a, b, c, d ]) (money "q1") (money "q2") (money "q3") (money "q4"))


budgetDecoder : Decoder Budget
budgetDecoder =
    Decode.succeed Budget
        |> req "year" Decode.int
        |> req "thisYear" Decode.int
        |> req "version" Decode.int
        |> req "exists" Decode.bool
        |> req "lines" (Decode.list lineDecoder)


{-| The body of the PUT: the version read and a line per account code with its four quarters.
-}
encodeSave : Int -> List ( String, List Int ) -> Encode.Value
encodeSave version lines =
    let
        line ( code, quarters ) =
            Encode.object
                (( "account", Encode.string code )
                    :: List.indexedMap (\i v -> ( "q" ++ String.fromInt (i + 1), Encode.int v )) quarters
                )
    in
    Encode.object [ ( "version", Encode.int version ), ( "lines", Encode.list line lines ) ]
