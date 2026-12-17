module RuleManyRowsTest exposing (suite)

{-| Guards for the slow start of the website (run 41): the Rules gallery counted
3 000 orders with `Rule.matches today fields rule order` inside a lambda, which
prepares the rule (reads every operand with `parseNumber`) once per row.

  - A rule prepared once filters 100 000 rows; the test would time out if each
    row read the operands again with a slow reader.
  - `parseNumber` ends, and refuses, on odd and long text: many separators,
    signs, parentheses, exponents without digits.

-}

import Expect
import Klar.Date as Date exposing (Date)
import Klar.Internal.Number as Number exposing (Failure(..))
import Klar.Rule as Rule exposing (Operator(..))
import Test exposing (Test, describe, test)


today : Date
today =
    Date.fromParts 2026 10 20 |> Maybe.withDefault (Date.fromEpochDay 0)


type alias Row =
    { name : String
    , total : Maybe Float
    }


fields : List (Rule.Field Row)
fields =
    [ Rule.textField "name" "Name" .name
    , Rule.numberField "total" "Total" .total
    ]


rows : List Row
rows =
    List.range 1 100000
        |> List.map (\i -> { name = "row " ++ String.fromInt i, total = Just (toFloat (modBy 2000 i)) })


oddInputs : List String
oddInputs =
    [ ""
    , "   "
    , ","
    , "."
    , ",.,.,."
    , String.repeat 5000 ","
    , String.repeat 5000 ". "
    , String.repeat 2000 "1,"
    , "+-+-1"
    , "−−1"
    , "((1))"
    , "("
    , ")"
    , "e"
    , "1e"
    , "e1"
    , "1e1e1"
    , "--"
    , "1'234'567,-"
    , String.repeat 3000 "9" ++ ".5"
    ]


suite : Test
suite =
    describe "Rule over many rows and parseNumber on odd input"
        [ test "a numeric rule prepared once filters 100 000 rows" <|
            \_ ->
                let
                    keeps =
                        Rule.matches today fields (Rule.allOf [ Rule.when "total" GreaterOrEqual [ "1 000,5" ] ])
                in
                List.foldl
                    (\row n ->
                        if keeps row then
                            n + 1

                        else
                            n
                    )
                    0
                    rows
                    |> Expect.equal 49950
        , test "a Between rule with a decimal comma over 100 000 rows" <|
            \_ ->
                rows
                    |> List.filter (Rule.matches today fields (Rule.allOf [ Rule.when "total" Between [ "10,5", "20" ] ]))
                    |> List.length
                    |> Expect.equal 500
        , describe "parseNumber ends on odd text and reads none of it"
            (List.indexedMap
                (\i text ->
                    test ("odd input " ++ String.fromInt i ++ ": " ++ String.left 20 text) <|
                        \_ -> Rule.parseNumber text |> Expect.equal Nothing
                )
                oddInputs
            )
        , test "readAnyLanguage reads a long, well-grouped number" <|
            \_ ->
                Number.readAnyLanguage ("1" ++ String.repeat 4 " 000" ++ ",25")
                    |> Expect.equal (Ok 1000000000000.25)
        , test "readAnyLanguage refuses a well-grouped number too large for a Float" <|
            \_ ->
                Number.readAnyLanguage ("1" ++ String.repeat 2000 ".000" ++ ",5")
                    |> Expect.equal (Err NotAnAmount)
        ]
