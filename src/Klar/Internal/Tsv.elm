module Klar.Internal.Tsv exposing (parseTsv, toTsv)

{-| Tab-separated text as spreadsheets put it on the clipboard: rows end with a line
break (`\n`, `\r\n` or `\r`), fields are separated by a tab, and a field that holds a
tab, a line break or a quote is written in quotes with the quote doubled (the rule of
Excel and Google Sheets). Pure, so the paste and copy of `Klar.DataGrid` can be
tested without a browser.

@docs parseTsv, toTsv

-}


{-| The rows of a text, each a list of fields. One trailing line break (every
spreadsheet ends its text with one) does not make an empty last row; the empty text
has no rows. A quote starts a quoted field only at the start of a field; elsewhere it
is an ordinary character, and text after the closing quote is kept as it is.
-}
parseTsv : String -> List (List String)
parseTsv text =
    parseChars (String.toList text) fresh []


type alias Parsing =
    { field : List Char
    , row : List String

    -- anything read of the current row yet (a trailing line break starts no row)
    , touched : Bool
    , quoted : Bool
    }


fresh : Parsing
fresh =
    { field = [], row = [], touched = False, quoted = False }


parseChars : List Char -> Parsing -> List (List String) -> List (List String)
parseChars chars p rows =
    case chars of
        [] ->
            if p.touched then
                List.reverse (finishRow p :: rows)

            else
                List.reverse rows

        c :: rest ->
            if p.quoted then
                case ( c, rest ) of
                    ( '"', '"' :: more ) ->
                        parseChars more { p | field = '"' :: p.field } rows

                    ( '"', _ ) ->
                        parseChars rest { p | quoted = False } rows

                    _ ->
                        parseChars rest { p | field = c :: p.field } rows

            else
                case c of
                    '\t' ->
                        parseChars rest { p | field = [], row = fieldOf p :: p.row, touched = True } rows

                    '\n' ->
                        parseChars rest fresh (finishRow p :: rows)

                    '\u{000D}' ->
                        parseChars (dropLineFeed rest) fresh (finishRow p :: rows)

                    '"' ->
                        if p.field == [] then
                            if opensQuotedField rest then
                                parseChars rest { p | quoted = True, touched = True } rows

                            else
                                parseChars rest { p | field = [ c ], touched = True } rows

                        else
                            parseChars rest { p | field = c :: p.field, touched = True } rows

                    _ ->
                        parseChars rest { p | field = c :: p.field, touched = True } rows


{-| Excel's rule for a quote that starts a field (the characters after it are given): it
opens a quoted field only when its closing quote is followed by a tab, a line break or the
end of the input. Otherwise (`"Quoted" title`, a lone `"`) the field is read literally, the
quote included. A quote that is never closed still runs to the end of the input, unless it
is the whole field (a tab, a line break or the end follows at once).
-}
opensQuotedField : List Char -> Bool
opensQuotedField after =
    case closingQuote after of
        Just next ->
            endsField next

        Nothing ->
            not (endsField after)


endsField : List Char -> Bool
endsField chars =
    case chars of
        [] ->
            True

        c :: _ ->
            c == '\t' || c == '\n' || c == '\u{000D}'


{-| The characters after the first closing (not doubled) quote.
-}
closingQuote : List Char -> Maybe (List Char)
closingQuote chars =
    case chars of
        '"' :: '"' :: more ->
            closingQuote more

        '"' :: after ->
            Just after

        _ :: more ->
            closingQuote more

        [] ->
            Nothing


dropLineFeed : List Char -> List Char
dropLineFeed chars =
    case chars of
        '\n' :: rest ->
            rest

        _ ->
            chars


fieldOf : Parsing -> String
fieldOf p =
    String.fromList (List.reverse p.field)


finishRow : Parsing -> List String
finishRow p =
    List.reverse (fieldOf p :: p.row)


{-| The text of rows of fields, rows joined by `\n` with no line break at the end.
A field is quoted when it holds a tab, a line break or a quote; a row of one empty
field is written `""`, so that it is not lost as a trailing empty line.
-}
toTsv : List (List String) -> String
toTsv rows =
    rows
        |> List.map
            (\row ->
                case row of
                    [ "" ] ->
                        "\"\""

                    _ ->
                        String.join "\t" (List.map field row)
            )
        |> String.join "\n"


field : String -> String
field value =
    if String.any (\c -> c == '\t' || c == '\n' || c == '\u{000D}' || c == '"') value then
        "\"" ++ String.replace "\"" "\"\"" value ++ "\""

    else
        value
