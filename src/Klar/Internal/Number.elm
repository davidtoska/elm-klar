module Klar.Internal.Number exposing
    ( Failure(..)
    , Reading
    , Separators
    , failureText
    , read
    , readAmount
    , readAnyLanguage
    , separators
    )

{-| The one reader of numbers that people write: in a field, in a filter, in a
spreadsheet that was pasted. `read` gives a number in a language; `readAmount` gives
the sign and the digits of an amount as text, and turning those into minor units, and
saying whether there are too many decimals for a currency, is `Klar.Money`'s job.

Both read the separators the same way:

  - `,` and `.` are both a decimal separator when there is only one of them;
  - two kinds together (`1.234,56`, `1,234.56`) are read with the last as the decimal
    separator and the other as the thousands separator, which must then be well
    placed (groups of exactly three);
  - the same separator several times (`1.234.567`) is a thousands separator;
  - spaces, no-break spaces, thin spaces, tabs and apostrophes are ignored;
  - a lone comma before exactly three digits is a thousands separator in a language
    that groups with a comma (English), as in `1,234`;
  - a lone separator that is not the decimal separator of the language, before
    digits grouped like thousands (`10.000` in Norwegian), is refused as unclear: many
    people write ten thousand that way, others write ten, and the two readings are a
    thousand times apart. `10.5` and `0.500` are not grouped like thousands, so they
    are decimals.

A number may have one leading `+`, `-`, `−` (U+2212) or `–` (U+2013). An amount has
more things around it that a number has not: the currency (its code, its symbol, the
other ways it is written), parentheses for a negative amount, and the Norwegian ending
`,-`. Anything of another currency is not taken away, so it stays and the text is not
an amount.

Invariant: whatever `Klar.Format` writes in a language is read back by `read` in the
same language.

-}

import Klar.Locale as Locale exposing (Locale)


{-| What was read: `-` or not, the digits before the separator (without thousands
separators, possibly empty) and the digits after it (possibly empty).
-}
type alias Reading =
    { negative : Bool
    , whole : String
    , fraction : String
    }


{-| Why the text is not a number: it is empty, it is something else, or it has
separators that cannot be read with certainty. `UnclearGrouping` is the lone
separator of `10.000` in a language whose decimal separator is a comma.
-}
type Failure
    = Blank
    | NotAnAmount
    | UnclearSeparators
    | UnclearGrouping


{-| The separators of a language when they are a `,` or a `.`: the thousands
separator (a comma in English; `Nothing` in Norwegian, which groups with a space)
and the decimal separator (a point in English, a comma in Norwegian).
-}
type alias Separators =
    { grouping : Maybe Char
    , decimal : Maybe Char
    }


{-| The separators of a language, from `Klar.Locale`.
-}
separators : Locale -> Separators
separators locale =
    { grouping = separatorCharacter (Locale.thousandSeparator locale)
    , decimal = separatorCharacter (Locale.decimalSeparator locale)
    }


separatorCharacter : String -> Maybe Char
separatorCharacter separator =
    case String.uncons separator of
        Just ( c, "" ) ->
            if isSeparator c then
                Just c

            else
                Nothing

        _ ->
            Nothing


{-| Reads a number written in a language. It never rounds and never guesses: `-0`
is 0, and text that could be two numbers is an `Err`.

    read Locale.en "1,234.5" == Ok 1234.5

    read Locale.nb "1 234,5" == Ok 1234.5

    read Locale.nb "10.000" == Err UnclearGrouping

-}
read : Locale -> String -> Result Failure Float
read locale raw =
    let
        seps =
            separators locale
    in
    readWith { grouping = seps.grouping, decimal = seps.decimal, decimals = 0, marks = [], accounting = False } raw
        |> Result.andThen toNumber


{-| Reads a number without knowing the language it was written in: text that is
kept and read again later, by someone with another language (the operands of a
`Klar.Rule`). A lone `,` or `.` is a decimal separator, except before digits
grouped like thousands (`1,234`, `10.000`), which is ten thousand in one language
and ten in another, and is refused as `UnclearGrouping`. An exponent (`1e3`, and
the `1e-7` that `String.fromFloat` writes) is read too.

    readAnyLanguage "1 234,5" == Ok 1234.5

    readAnyLanguage "1,234.5" == Ok 1234.5

    readAnyLanguage "1,234" == Err UnclearGrouping

-}
readAnyLanguage : String -> Result Failure Float
readAnyLanguage raw =
    (if String.contains "e" (String.toLower raw) then
        Result.fromMaybe NotAnAmount (String.toFloat (String.trim raw))

     else
        readWith { grouping = Nothing, decimal = Nothing, decimals = 0, marks = [], accounting = False } raw
            |> Result.andThen toNumber
    )
        |> Result.andThen
            (\n ->
                if isNaN n || isInfinite n then
                    Err NotAnAmount

                else
                    Ok n
            )


toNumber : Reading -> Result Failure Float
toNumber reading =
    case String.toFloat (orZero reading.whole ++ "." ++ orZero reading.fraction) of
        Just magnitude ->
            if reading.negative && magnitude /= 0 then
                Ok (negate magnitude)

            else
                Ok magnitude

        Nothing ->
            Err NotAnAmount


{-| What to tell the user who wrote unclear separators, in a language that says how
to write the number instead; `Nothing` for the other failures, which each component
names in its own words ("Must be a number", "Not a number").
-}
failureText : Locale -> Failure -> Maybe String
failureText lang failure =
    case failure of
        UnclearGrouping ->
            Just
                (Locale.pick lang
                    { nb = "Uklart skilletegn: skriv tusener som 10" ++ Locale.thousandSeparator lang ++ "000 og desimaler som 10" ++ Locale.decimalSeparator lang ++ "50"
                    , en = "The separator is unclear: write thousands as 10" ++ Locale.thousandSeparator lang ++ "000 and decimals as 10" ++ Locale.decimalSeparator lang ++ "50"
                    }
                )

        UnclearSeparators ->
            Just
                (Locale.pick lang
                    { nb = "Uklare skilletegn: skriv tallet med ett desimalskilletegn"
                    , en = "The separators are unclear: write the number with one decimal separator"
                    }
                )

        _ ->
            Nothing


orZero : String -> String
orZero digits =
    if digits == "" then
        "0"

    else
        digits


{-| Reads the text of an amount.

  - `grouping` and `decimal` are the `separators` of the language.
  - `decimals` is the number of decimals of the currency. With three or more, the
    thousands separator of the language before exactly three digits (`1,234` in
    English) can be a thousands separator or a decimal one, and both are an amount,
    so the text is `UnclearSeparators`.
  - `marks` are the strings that may stand around the amount: the currency code, its
    symbols.

-}
readAmount : { grouping : Maybe Char, decimal : Maybe Char, decimals : Int, marks : List String } -> String -> Result Failure Reading
readAmount config raw =
    readWith { grouping = config.grouping, decimal = config.decimal, decimals = config.decimals, marks = config.marks, accounting = True } raw


type alias Config =
    { grouping : Maybe Char
    , decimal : Maybe Char
    , decimals : Int
    , marks : List String

    -- parentheses for a negative amount and the Norwegian `,-`
    , accounting : Bool
    }


readWith : Config -> String -> Result Failure Reading
readWith config raw =
    if String.trim raw == "" then
        Err Blank

    else
        case peel config { text = String.trim raw, signs = 0, negative = False, marked = False, noFraction = False } of
            Nothing ->
                Err NotAnAmount

            Just peeled ->
                let
                    body =
                        String.filter (\c -> not (isIgnored c)) peeled.text
                in
                if peeled.signs > 1 || not (String.all (\c -> Char.isDigit c || isSeparator c) body) || not (String.any Char.isDigit body) then
                    Err NotAnAmount

                else
                    splitDigits config peeled.noFraction body
                        |> Result.map
                            (\( whole, fraction ) ->
                                { negative = peeled.negative
                                , whole = whole
                                , fraction = fraction
                                }
                            )



-- AROUND THE AMOUNT


type alias Peeled =
    { text : String

    -- the number of signs and parentheses found; one is an amount with a sign,
    -- more than one is not an amount
    , signs : Int
    , negative : Bool

    -- a currency code or symbol has been taken away
    , marked : Bool

    -- the Norwegian `,-`: no decimals, so no separator is a decimal separator
    , noFraction : Bool
    }


{-| Takes away what stands around the amount, one thing at a time, until nothing is
left to take. `Nothing` when a currency mark is found twice. Parentheses and the
Norwegian `,-` are taken only from an amount (`accounting`).
-}
peel : Config -> Peeled -> Maybe Peeled
peel config state =
    let
        text =
            String.trim state.text

        sign negative rest =
            peel config { state | text = rest, signs = state.signs + 1, negative = state.negative || negative }
    in
    case String.uncons text of
        Just ( '+', rest ) ->
            sign False rest

        Just ( '-', rest ) ->
            sign True rest

        Just ( '−', rest ) ->
            sign True rest

        Just ( '–', rest ) ->
            sign True rest

        Just ( '(', rest ) ->
            if config.accounting && String.endsWith ")" rest then
                sign True (String.dropRight 1 rest)

            else
                Just { state | text = text }

        _ ->
            case ( dropMarkAtStart config.marks text, dropMarkAtEnd config.marks text ) of
                ( Just rest, _ ) ->
                    if state.marked then
                        Nothing

                    else
                        peel config { state | text = rest, marked = True }

                ( Nothing, Just rest ) ->
                    if state.marked then
                        Nothing

                    else
                        peel config { state | text = rest, marked = True }

                ( Nothing, Nothing ) ->
                    case
                        if config.accounting then
                            dropNoFraction text

                        else
                            Nothing
                    of
                        Just rest ->
                            peel config { state | text = rest, noFraction = True }

                        Nothing ->
                            Just { state | text = text }


dropMarkAtStart : List String -> String -> Maybe String
dropMarkAtStart marks text =
    let
        lowered =
            String.toLower text
    in
    marks
        |> List.filter (\mark -> String.startsWith (String.toLower mark) lowered)
        |> List.head
        |> Maybe.map (\mark -> String.dropLeft (String.length mark) text)


dropMarkAtEnd : List String -> String -> Maybe String
dropMarkAtEnd marks text =
    let
        lowered =
            String.toLower text
    in
    marks
        |> List.filter (\mark -> String.endsWith (String.toLower mark) lowered)
        |> List.head
        |> Maybe.map (\mark -> String.dropRight (String.length mark) text)


{-| The Norwegian way to write an amount without decimals: `1 234,-`.
-}
dropNoFraction : String -> Maybe String
dropNoFraction text =
    [ ",-", ".-", ",–", ".–", ",—" ]
        |> List.filter (\ending -> String.endsWith ending text)
        |> List.head
        |> Maybe.map (\ending -> String.dropRight (String.length ending) text)


isIgnored : Char -> Bool
isIgnored c =
    c == ' ' || c == '\u{00A0}' || c == '\u{202F}' || c == '\u{2009}' || c == '\t' || c == '\'' || c == '’'


isSeparator : Char -> Bool
isSeparator c =
    c == ',' || c == '.'



-- SEPARATORS


{-| The digits before and after the decimal separator, from a body that holds only
digits and separators.
-}
splitDigits : { a | grouping : Maybe Char, decimal : Maybe Char, decimals : Int } -> Bool -> String -> Result Failure ( String, String )
splitDigits config noFraction body =
    case List.reverse (List.filter isSeparator (String.toList body)) of
        [] ->
            Ok ( body, "" )

        lastSeparator :: earlier ->
            case uniqueChars earlier of
                [] ->
                    onlySeparator config noFraction lastSeparator body

                [ thousands ] ->
                    if noFraction then
                        if thousands == lastSeparator && wellGrouped thousands body then
                            Ok ( digitsOf body, "" )

                        else
                            Err UnclearSeparators

                    else if thousands /= lastSeparator then
                        let
                            ( whole, fraction ) =
                                splitAtLast lastSeparator body
                        in
                        if wellGrouped thousands whole then
                            Ok ( digitsOf whole, fraction )

                        else
                            Err UnclearSeparators

                    else if wellGrouped thousands body then
                        Ok ( digitsOf body, "" )

                    else
                        Err UnclearSeparators

                _ ->
                    Err UnclearSeparators


{-| One separator in the text: a decimal separator, unless the language groups
thousands with it and the digits are grouped by three (`1,234` in English, but not
`0,500`, which is a decimal comma in any language).

With three decimals or more `1,234` can be read both ways in such a language, and
both are an amount. It is refused rather than guessed: the guess could be wrong by a
factor of a thousand.

The same goes for a separator that is neither the decimal separator of the language
nor its thousands separator, before digits grouped like thousands: `10.000` in
Norwegian, where the decimal separator is a comma and thousands are grouped with a
space, is ten thousand to many people and ten to others. `10.5` and `0.500` are not
grouped like thousands, so they are decimals.

-}
onlySeparator : { a | grouping : Maybe Char, decimal : Maybe Char, decimals : Int } -> Bool -> Char -> String -> Result Failure ( String, String )
onlySeparator config noFraction separator body =
    let
        ( whole, fraction ) =
            splitAtLast separator body

        groupLike =
            wellGrouped separator body && not (String.startsWith "0" body)
    in
    if noFraction then
        if wellGrouped separator body then
            Ok ( digitsOf body, "" )

        else
            Err UnclearSeparators

    else if config.grouping == Just separator && groupLike then
        -- `1,234` in a language that groups with a comma. Where the currency has three
        -- decimals this is also a plausible 1.234, and the guess could be a thousand
        -- times wrong.
        if config.decimals >= 3 then
            Err UnclearSeparators

        else
            Ok ( digitsOf body, "" )

    else if config.decimal /= Just separator && groupLike then
        -- `10.000` in Norwegian: a thousand times apart, so neither is guessed
        Err UnclearGrouping

    else
        Ok ( whole, fraction )


digitsOf : String -> String
digitsOf text =
    String.filter Char.isDigit text


splitAtLast : Char -> String -> ( String, String )
splitAtLast separator text =
    case List.reverse (String.split (String.fromChar separator) text) of
        fraction :: wholeParts ->
            ( String.join (String.fromChar separator) (List.reverse wholeParts), fraction )

        [] ->
            ( text, "" )


{-| `1.234.567`: one to three digits, then groups of exactly three.
-}
wellGrouped : Char -> String -> Bool
wellGrouped separator text =
    case String.split (String.fromChar separator) text of
        first :: rest ->
            String.length first
                >= 1
                && String.length first
                <= 3
                && List.all (\group -> String.length group == 3) rest
                -- `0,234.5` and `01,234` are not thousands
                && (List.isEmpty rest || not (String.startsWith "0" first))

        [] ->
            False


uniqueChars : List Char -> List Char
uniqueChars chars =
    List.foldl
        (\c seen ->
            if List.member c seen then
                seen

            else
                seen ++ [ c ]
        )
        []
        chars
