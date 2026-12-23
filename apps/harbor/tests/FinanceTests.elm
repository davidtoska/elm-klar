module FinanceTests exposing (suite)

{-| The invoice answer and the queue's list (H20), as the server writes them.
-}

import Api.Finance as Finance
import Expect
import Json.Decode as D
import Klar.Money as Money
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Api.Finance"
        [ test "a queue item reads its difference and the duplicate from the flags" <|
            \_ ->
                D.decodeString Finance.queueDecoder """{"items":[{"id":"a","number":"SINV-1","party":"Nordvik","status":"issued","date":"2027-01-01","currency":"EUR","amount":12345,"flags":["dir:supplier","var:price","dup"]}]}"""
                    |> Result.map (List.map (\item -> ( item.variance, item.duplicate, Money.toMinor item.amount )))
                    |> Expect.equal (Ok [ ( "price", True, 12345 ) ])
        , test "an item without flags agrees" <|
            \_ ->
                D.decodeString Finance.queueDecoder """{"items":[{"id":"a","number":"SINV-1","currency":"NOK","amount":1,"flags":[]}]}"""
                    |> Result.map (List.map (\item -> ( item.variance, item.duplicate )))
                    |> Expect.equal (Ok [ ( "", False ) ])
        , test "an unknown currency is still an amount, in kroner" <|
            \_ ->
                Finance.money "???" 100 |> Money.toMinor |> Expect.equal 100
        , test "the queue asks for issued and disputed supplier invoices only" <|
            \_ ->
                ( String.contains "status=issued&status=disputed" Finance.queuePath, String.contains "dir%3Asupplier" Finance.queuePath )
                    |> Expect.equal ( True, True )
        ]
