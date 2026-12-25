module CopyTest exposing (suite)

import Copy.Dashboard
import Copy.Frame
import Copy.Period
import Copy.Reconcile
import Copy.ReconcileParts
import Expect
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "The words around a value"
        [ test "the note of a period has its prefix in the reader's language, and the reason as it was written" <|
            \_ ->
                [ "Rejected: Glemt bilag", "Reopened: Wrong code", "ready", "" ]
                    |> List.map (Copy.Period.note Locale.nb)
                    |> Expect.equal [ "Avvist: Glemt bilag", "Gjenåpnet: Wrong code", "ready", "" ]
        , test "one period waits, two wait" <|
            \_ ->
                [ 1, 2 ]
                    |> List.map (Copy.Dashboard.forYouApprovals Locale.en)
                    |> Expect.equal [ "1 period waits for your approval", "2 periods wait for your approval" ]
        , test "one exact match, two exact matches" <|
            \_ ->
                [ 1, 2 ]
                    |> List.map (\n -> Copy.Reconcile.acceptExactButton Locale.en n "NOK 5.00")
                    |> Expect.equal [ "Accept 1 exact match (NOK 5.00)", "Accept 2 exact matches (NOK 5.00)" ]
        , test "a search result names its kind in the reader's language" <|
            \_ ->
                [ "journal", "bank", "account" ]
                    |> List.map (Copy.Frame.kindLabel Locale.nb)
                    |> Expect.equal [ "Bilag", "Banklinje", "Konto" ]
        , test "a split that adds up says so, any other says what is left" <|
            \_ ->
                [ Nothing, Just "NOK 2,350.00" ]
                    |> List.map (Copy.ReconcileParts.differenceText Locale.en)
                    |> Expect.equal [ "The rows add up to the line.", "Difference from the bank line: NOK 2,350.00" ]
        ]
