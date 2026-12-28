module TableFilterCoreTest exposing (suite)

import Expect
import Fuzz
import Klar.Locale as Locale
import Klar.Table.Filter as Filter
import Klar.Table.Texts as Texts
import Klar.Table.Types exposing (Bound(..), Draft(..), Filter(..))
import Test exposing (Test, describe, fuzz, test)


typedEn : String -> Bound
typedEn =
    Typed Locale.en


typedNb : String -> Bound
typedNb =
    Typed Locale.nb


suite : Test
suite =
    describe "Pure table filter input"
        [ test "a reversed typed range retains both bounds in ascending order" <|
            \_ ->
                Expect.equal (Just (Between (Just 20) (Just 80))) (Filter.toFilter (RangeDraft (typedEn "80") (typedEn "20")))
        , test "localized input accepts Unicode minus but refuses a non-finite number" <|
            \_ ->
                Expect.equal [ Just -1234.5, Nothing ] (List.map (Filter.parseNumber Locale.nb) [ "−1 234,5", "1e999" ])
        , test "a bound is read in the language it was typed in" <|
            \_ ->
                Expect.equal
                    [ Just 1234, Just 1.234, Nothing, Just 10.5, Just 10.5 ]
                    (List.map Filter.boundValue [ typedEn "1,234", typedNb "1,234", typedNb "10.000", typedNb "10.5", typedEn "10,5" ])
        , test "an unclear bound does not filter and says why in the language of the table" <|
            \_ ->
                Expect.all
                    [ \_ -> Expect.equal Nothing (Filter.toFilter (RangeDraft (typedNb "10.000") (typedNb "")))
                    , \_ ->
                        Expect.equal
                            (Just "Uklart skilletegn: skriv tusener som 10\u{00A0}000 og desimaler som 10,50")
                            (Filter.boundProblem (Texts.texts Locale.nb) Locale.nb (typedNb "10.000"))
                    , \_ -> Expect.equal (Just "Not a number") (Filter.boundProblem (Texts.texts Locale.en) Locale.en (typedEn "ten"))
                    , \_ -> Expect.equal Nothing (Filter.boundProblem (Texts.texts Locale.en) Locale.en (typedEn "  "))
                    ]
                    ()
        , test "a stored bound is written in the language of the table" <|
            \_ ->
                Expect.equal
                    [ "10,125", "10.125", "-3", "" ]
                    [ Filter.boundText Locale.nb (Stored 10.125)
                    , Filter.boundText Locale.en (Stored 10.125)
                    , Filter.boundText Locale.nb (Stored -3)
                    , Filter.boundText Locale.nb (Typed Locale.en "")
                    ]
        , test "a filter set by the application comes back unchanged" <|
            \_ ->
                let
                    stored =
                        Between (Just 10.125) Nothing
                in
                Expect.equal (Just stored) (Filter.toFilter (Filter.toDraft stored))
        , fuzz Fuzz.niceFloat "a stored number written in a language reads back as the same number when it is edited" <|
            \n ->
                Expect.equal
                    [ Just n, Just n ]
                    [ Filter.boundValue (typedNb (Filter.boundText Locale.nb (Stored n)))
                    , Filter.boundValue (typedEn (Filter.boundText Locale.en (Stored n)))
                    ]
        ]
