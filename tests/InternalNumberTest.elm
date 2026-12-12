module InternalNumberTest exposing (suite)

{-| The one reader of written numbers (`Klar.Internal.Number`): what each language
reads, what it refuses as unclear, and that whatever `Klar.Format` writes is read
back.
-}

import Expect
import Klar.Format as Format
import Klar.Internal.Number as Number exposing (Failure(..))
import Klar.Locale as Locale exposing (Locale)
import Test exposing (Test, describe, test)


reads : Locale -> String -> Float -> Test
reads locale text expected =
    test ("reads [" ++ text ++ "]") <|
        \_ -> Number.read locale text |> Expect.equal (Ok expected)


refuses : Locale -> String -> Failure -> Test
refuses locale text failure =
    test ("refuses [" ++ text ++ "]") <|
        \_ -> Number.read locale text |> Expect.equal (Err failure)


suite : Test
suite =
    describe "Klar.Internal.Number"
        [ describe "English"
            [ reads Locale.en "1234" 1234
            , reads Locale.en "1,234" 1234
            , reads Locale.en "1,234.5" 1234.5
            , reads Locale.en "1.234,56" 1234.56
            , reads Locale.en "1,234,567" 1234567
            , reads Locale.en "1.234.567" 1234567
            , reads Locale.en "1,5" 1.5
            , reads Locale.en "12,34" 12.34
            , reads Locale.en "0,500" 0.5
            , reads Locale.en "10.000" 10
            , reads Locale.en "12.25" 12.25
            , reads Locale.en ".5" 0.5
            , reads Locale.en "5." 5
            , reads Locale.en "1 234" 1234
            , reads Locale.en "1'234.5" 1234.5
            , reads Locale.en "1’234.5" 1234.5
            , reads Locale.en "1\u{00A0}234" 1234
            , reads Locale.en "1\u{202F}234" 1234
            , reads Locale.en "  42  " 42
            , reads Locale.en "-5" -5
            , reads Locale.en "−5" -5
            , reads Locale.en "–5" -5
            , reads Locale.en "- 5" -5
            , reads Locale.en "+5" 5
            , reads Locale.en "-0" 0
            , refuses Locale.en "" Blank
            , refuses Locale.en "   " Blank
            , refuses Locale.en "twelve" NotAnAmount
            , refuses Locale.en "," NotAnAmount
            , refuses Locale.en "-" NotAnAmount
            , refuses Locale.en "--5" NotAnAmount
            , refuses Locale.en "+-5" NotAnAmount
            , refuses Locale.en "5-" NotAnAmount
            , refuses Locale.en "1e5" NotAnAmount
            , refuses Locale.en "$5" NotAnAmount
            , refuses Locale.en "(100)" NotAnAmount
            , refuses Locale.en "100,-" NotAnAmount
            , refuses Locale.en "1.2.3" UnclearSeparators
            , refuses Locale.en "1,23,456" UnclearSeparators
            , refuses Locale.en "1,234.567.8" UnclearSeparators
            , refuses Locale.en "12,34.5" UnclearSeparators
            ]
        , describe "Norwegian"
            [ reads Locale.nb "1234" 1234
            , reads Locale.nb "1 234,5" 1234.5
            , reads Locale.nb "1234,5" 1234.5
            , reads Locale.nb "1,234" 1.234
            , reads Locale.nb "1,5" 1.5
            , reads Locale.nb "1.5" 1.5
            , reads Locale.nb "12.25" 12.25
            , reads Locale.nb "0.500" 0.5
            , reads Locale.nb "1.234,56" 1234.56
            , reads Locale.nb "1,234.56" 1234.56
            , reads Locale.nb "10.000,00" 10000
            , reads Locale.nb "1.234.567" 1234567
            , reads Locale.nb "1\u{00A0}234\u{00A0}567,89" 1234567.89
            , reads Locale.nb "−1 234,5" -1234.5
            , refuses Locale.nb "10.000" UnclearGrouping
            , refuses Locale.nb "1.234" UnclearGrouping
            , refuses Locale.nb "-100.000" UnclearGrouping
            , refuses Locale.nb "1,2,3" UnclearSeparators
            , refuses Locale.nb "(100)" NotAnAmount
            , refuses Locale.nb "100,-" NotAnAmount
            , refuses Locale.nb "tolv" NotAnAmount
            , refuses Locale.nb "" Blank
            ]
        , describe "reads back what Klar.Format writes"
            (List.map
                (\( name, locale ) ->
                    describe name
                        (List.map
                            (\value ->
                                test (Format.decimal locale 2 value) <|
                                    \_ ->
                                        Number.read locale (Format.decimal locale 2 value)
                                            |> Expect.equal (Ok value)
                            )
                            [ 0, 1.5, 12.25, 999, 1234.56, -1234.5, 10000, 1234567.89, -0.01 ]
                            ++ List.map
                                (\value ->
                                    test (Format.int locale value) <|
                                        \_ ->
                                            Number.read locale (Format.int locale value)
                                                |> Expect.equal (Ok (toFloat value))
                                )
                                [ 7, 1234, -1234, 10000, 1234567 ]
                        )
                )
                [ ( "English", Locale.en ), ( "Norwegian", Locale.nb ) ]
            )
        , describe "a thousands group never starts with zero"
            [ refuses Locale.en "0,234.5" UnclearSeparators
            , refuses Locale.nb "01.234,5" UnclearSeparators
            , reads Locale.en "0,500" 0.5
            ]
        , describe "in any language"
            (List.map
                (\( text, expected ) ->
                    test ("[" ++ text ++ "]") <|
                        \_ -> Number.readAnyLanguage text |> Expect.equal expected
                )
                [ ( "1 234,5", Ok 1234.5 )
                , ( "1,234.5", Ok 1234.5 )
                , ( "1.234,5", Ok 1234.5 )
                , ( "1.234.567", Ok 1234567 )
                , ( "12,5", Ok 12.5 )
                , ( "12.5", Ok 12.5 )
                , ( "0.125", Ok 0.125 )
                , ( "1234.567", Ok 1234.567 )
                , ( "−3", Ok -3 )
                , ( "1e3", Ok 1000 )
                , ( "1e-7", Ok 1.0e-7 )
                , ( "1,234", Err UnclearGrouping )
                , ( "10.000", Err UnclearGrouping )
                , ( "1e999", Err NotAnAmount )
                , ( "ten", Err NotAnAmount )
                , ( "", Err Blank )
                ]
            )
        , test "a number too large for a Float is refused in any language" <|
            \_ -> Number.readAnyLanguage (String.repeat 400 "9") |> Expect.equal (Err NotAnAmount)
        , describe "unclear separators are explained in the language"
            [ test "Norwegian" <|
                \_ ->
                    Number.failureText Locale.nb UnclearGrouping
                        |> Expect.equal (Just "Uklart skilletegn: skriv tusener som 10\u{00A0}000 og desimaler som 10,50")
            , test "other failures are named by the component" <|
                \_ -> Number.failureText Locale.en NotAnAmount |> Expect.equal Nothing
            ]
        , describe "separators"
            [ test "English groups with a comma, decimals with a point" <|
                \_ -> Number.separators Locale.en |> Expect.equal { grouping = Just ',', decimal = Just '.' }
            , test "Norwegian groups with a space, decimals with a comma" <|
                \_ -> Number.separators Locale.nb |> Expect.equal { grouping = Nothing, decimal = Just ',' }
            ]
        ]
