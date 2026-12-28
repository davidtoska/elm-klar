module TsvTest exposing (suite)

import Expect
import Fuzz exposing (Fuzzer)
import Klar.Internal.Tsv as Tsv
import Test exposing (Test, describe, fuzz, test)


{-| A field made of the characters that make trouble: tab, line breaks, quotes, unicode.
-}
fieldFuzzer : Fuzzer String
fieldFuzzer =
    Fuzz.list (Fuzz.oneOfValues [ 'a', 'b', ' ', '\t', '\n', '\u{000D}', '"', '"', 'æ', 'Å', '€', '漢', '😀', '1', ',' ])
        |> Fuzz.map String.fromList


gridFuzzer : Fuzzer (List (List String))
gridFuzzer =
    Fuzz.listOfLengthBetween 1 5 (Fuzz.listOfLengthBetween 1 4 fieldFuzzer)


suite : Test
suite =
    describe "Klar.Internal.Tsv"
        [ describe "parseTsv"
            [ test "empty input has no rows" <|
                \_ -> Tsv.parseTsv "" |> Expect.equal []
            , test "one field" <|
                \_ -> Tsv.parseTsv "a" |> Expect.equal [ [ "a" ] ]
            , test "tabs split fields and newlines rows" <|
                \_ -> Tsv.parseTsv "a\tb\nc\td" |> Expect.equal [ [ "a", "b" ], [ "c", "d" ] ]
            , test "CRLF and a lone CR end a row" <|
                \_ -> Tsv.parseTsv "a\u{000D}\nb\u{000D}c" |> Expect.equal [ [ "a" ], [ "b" ], [ "c" ] ]
            , test "one trailing newline makes no empty row" <|
                \_ -> Tsv.parseTsv "a\tb\n" |> Expect.equal [ [ "a", "b" ] ]
            , test "a trailing CRLF makes no empty row" <|
                \_ -> Tsv.parseTsv "a\u{000D}\n" |> Expect.equal [ [ "a" ] ]
            , test "two trailing newlines keep one empty row" <|
                \_ -> Tsv.parseTsv "a\n\n" |> Expect.equal [ [ "a" ], [ "" ] ]
            , test "a blank line in the middle is a row of one empty field" <|
                \_ -> Tsv.parseTsv "a\n\nb" |> Expect.equal [ [ "a" ], [ "" ], [ "b" ] ]
            , test "empty fields are kept, also at the ends" <|
                \_ -> Tsv.parseTsv "\ta\t\n" |> Expect.equal [ [ "", "a", "" ] ]
            , test "a quoted field holds tabs and newlines" <|
                \_ -> Tsv.parseTsv "\"a\tb\nc\"\td" |> Expect.equal [ [ "a\tb\nc", "d" ] ]
            , test "a doubled quote inside quotes is one quote" <|
                \_ -> Tsv.parseTsv "\"say \"\"hi\"\"\"" |> Expect.equal [ [ "say \"hi\"" ] ]
            , test "a quoted empty field is an empty field" <|
                \_ -> Tsv.parseTsv "\"\"\tx" |> Expect.equal [ [ "", "x" ] ]
            , test "a quote in the middle of a field is an ordinary character" <|
                \_ -> Tsv.parseTsv "5\" pipe\tb" |> Expect.equal [ [ "5\" pipe", "b" ] ]
            , test "a leading quote whose closing quote is not at the end of the field is literal (Excel)" <|
                \_ -> Tsv.parseTsv "\"Quoted\" title\tb" |> Expect.equal [ [ "\"Quoted\" title", "b" ] ]
            , test "a field ending in a quote is literal" <|
                \_ -> Tsv.parseTsv "12\"\tb" |> Expect.equal [ [ "12\"", "b" ] ]
            , test "a field that is only a quote is that quote" <|
                \_ -> Tsv.parseTsv "a\t\"\nb\tc" |> Expect.equal [ [ "a", "\"" ], [ "b", "c" ] ]
            , test "a quoted field closed before a line break or the end still is quoted" <|
                \_ -> Tsv.parseTsv "\"a\nb\"\n\"c\"" |> Expect.equal [ [ "a\nb" ], [ "c" ] ]
            , test "an unclosed quote runs to the end" <|
                \_ -> Tsv.parseTsv "\"abc\tdef" |> Expect.equal [ [ "abc\tdef" ] ]
            , test "unicode passes through" <|
                \_ -> Tsv.parseTsv "æøå\t漢字\t😀" |> Expect.equal [ [ "æøå", "漢字", "😀" ] ]
            , test "spaces are not trimmed" <|
                \_ -> Tsv.parseTsv " a \t b " |> Expect.equal [ [ " a ", " b " ] ]
            ]
        , describe "toTsv"
            [ test "no rows is the empty text" <|
                \_ -> Tsv.toTsv [] |> Expect.equal ""
            , test "plain fields are joined by tabs and newlines, with no trailing newline" <|
                \_ -> Tsv.toTsv [ [ "a", "b" ], [ "c", "d" ] ] |> Expect.equal "a\tb\nc\td"
            , test "a field with a tab, a newline or a quote is quoted" <|
                \_ ->
                    Tsv.toTsv [ [ "a\tb", "c\nd", "say \"hi\"" ] ]
                        |> Expect.equal "\"a\tb\"\t\"c\nd\"\t\"say \"\"hi\"\"\""
            , test "a row of one empty field is quoted so it survives" <|
                \_ -> Tsv.toTsv [ [ "a" ], [ "" ] ] |> Expect.equal "a\n\"\""
            , test "unicode is not quoted" <|
                \_ -> Tsv.toTsv [ [ "æøå", "😀" ] ] |> Expect.equal "æøå\t😀"
            ]
        , describe "round trip"
            [ fuzz gridFuzzer "parseTsv (toTsv grid) == grid" <|
                \grid -> Tsv.parseTsv (Tsv.toTsv grid) |> Expect.equal grid
            , test "a row of no cells is written empty and does not come back (documented loss)" <|
                \_ -> ( Tsv.toTsv [ [] ], Tsv.parseTsv (Tsv.toTsv [ [] ]) ) |> Expect.equal ( "", [] )
            , test "a lone empty cell" <|
                \_ -> Tsv.parseTsv (Tsv.toTsv [ [ "" ] ]) |> Expect.equal [ [ "" ] ]
            ]
        ]
