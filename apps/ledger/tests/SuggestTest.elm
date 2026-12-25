module SuggestTest exposing (suite)

{-| Which line is selected after a key or an action, and what accepting a suggestion sends.
-}

import Api.Reconcile exposing (Part(..), Suggestion)
import Expect
import Klar.Money as Money exposing (Money)
import Ledger.Suggest as Suggest
import Test exposing (Test, describe, test)


nok : Int -> Money
nok minor =
    Money.fromMinor Money.nok minor |> Maybe.withDefault (Money.zero Money.nok)


suggestion : String -> Bool -> List Int -> Suggestion
suggestion kind acceptable invoiceIds =
    { score = 100
    , kind = kind
    , badge = "kid"
    , invoices = List.map (\id -> { id = id, number = "INV-" ++ String.fromInt id, customerName = "A", dueDate = "2026-12-01", outstanding = nok 500, apply = nok 400, invoiceCurrency = "" }) invoiceIds
    , entryId = 77
    , entryNumber = "JE-000077"
    , entryDate = "2026-12-01"
    , entryMemo = ""
    , entryMemoNb = ""
    , difference = nok 0
    , acceptable = acceptable
    , otherLineId = 0
    , otherDate = ""
    , otherText = ""
    , otherAccount = ""
    , impliedRatePpm = 0
    , billId = 12
    , billNumber = "BL-000012"
    , supplierName = "S"
    , supplierRef = "F-1"
    , billDue = "2026-12-20"
    , ruleId = 0
    , ruleName = ""
    , accountCode = ""
    , vatCode = ""
    }


suite : Test
suite =
    describe "Ledger.Suggest"
        [ describe "afterRemoval"
            [ test "the line that followed it" <|
                \_ -> Suggest.afterRemoval 2 [ 1, 2, 3 ] |> Expect.equal (Just 3)
            , test "the one before when it was last" <|
                \_ -> Suggest.afterRemoval 3 [ 1, 2, 3 ] |> Expect.equal (Just 2)
            , test "nothing when it was alone" <|
                \_ -> Suggest.afterRemoval 1 [ 1 ] |> Expect.equal Nothing
            ]
        , describe "move"
            [ test "down one" <|
                \_ -> Suggest.move 1 [ 4, 5, 6 ] (Just 4) |> Expect.equal (Just 5)
            , test "stays at the end" <|
                \_ -> Suggest.move 1 [ 4, 5, 6 ] (Just 6) |> Expect.equal (Just 6)
            , test "stays at the start" <|
                \_ -> Suggest.move -1 [ 4, 5, 6 ] (Just 4) |> Expect.equal (Just 4)
            , test "the first when nothing is selected" <|
                \_ -> Suggest.move 1 [ 4, 5, 6 ] Nothing |> Expect.equal (Just 4)
            ]
        , describe "retarget"
            [ test "keeps a line that is still there" <|
                \_ -> Suggest.retarget [ 1, 2 ] (Just 2) |> Expect.equal (Just 2)
            , test "takes the first otherwise" <|
                \_ -> Suggest.retarget [ 1, 2 ] (Just 9) |> Expect.equal (Just 1)
            ]
        , describe "nth"
            [ test "counts from one" <|
                \_ ->
                    Suggest.nth 2 [ suggestion "invoices" True [ 1 ], suggestion "invoices" True [ 2 ] ]
                        |> Maybe.map (\s -> List.map .id s.invoices)
                        |> Expect.equal (Just [ 2 ])
            , test "refuses a suggestion that cannot be accepted as it stands" <|
                \_ -> Suggest.nth 1 [ suggestion "invoices" False [ 1 ] ] |> Expect.equal Nothing
            , test "nothing past the end" <|
                \_ -> Suggest.nth 3 [ suggestion "invoices" True [ 1 ] ] |> Expect.equal Nothing
            ]
        , describe "parts"
            [ test "a payment per invoice, by what is applied" <|
                \_ -> Suggest.parts 800 (suggestion "invoices" True [ 1, 2 ]) |> Expect.equal [ Pay 1 400, Pay 2 400 ]
            , test "a bill is paid with the whole line" <|
                \_ -> Suggest.parts -800 (suggestion "bill" True []) |> Expect.equal [ PayBill 12 -800 ]
            , test "a link to the entry that is already in the ledger, for the whole line" <|
                \_ -> Suggest.parts 800 (suggestion "existing" True []) |> Expect.equal [ Link 77 800 ]
            , test "a bank rule posts the whole line to its account and names the rule" <|
                \_ ->
                    let
                        s =
                            suggestion "rule" True []
                    in
                    Suggest.parts -800 { s | ruleId = 3, accountCode = "6900", vatCode = "1", entryMemo = "Telenor" }
                        |> Expect.equal [ ToAccount { code = "6900", vat = "1", memo = "Telenor", rule = 3 } -800 ]
            ]
        ]
