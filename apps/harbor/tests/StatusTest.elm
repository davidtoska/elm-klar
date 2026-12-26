module StatusTest exposing (suite)

import Copy.Recovery
import Copy.Status as Status
import Expect
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Copy.Status"
        [ test "the holds of an order are words in both languages, never the code (harbor-g1-6)" <|
            \_ ->
                List.concatMap (\locale -> List.map (Status.name locale) [ "hold", "credit" ]) [ Locale.en, Locale.nb ]
                    |> Expect.equal [ "quality hold", "credit hold", "kvalitetssperre", "kredittstopp" ]
        , test "the recovery page knows the same exceptions" <|
            \_ ->
                List.map (Copy.Recovery.exceptionName Locale.nb) [ "hold", "credit" ]
                    |> List.member "hold"
                    |> Expect.equal False
        ]
