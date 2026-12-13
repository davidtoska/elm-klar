module Klar.Rule.Match exposing
    ( Prepared
    , Value(..)
    , dayCount
    , numberWords
    , parseNumber
    , prepare
    , test
    , usableOperand
    )

{-| Reading the operands of a condition once and testing the values of rows
against them. No tree and no fields: `Klar.Rule` looks those up and hands over
the kind, the operator tag and the operands.

Internal to the rules group.

-}

import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Internal.Number as Number
import Klar.Locale exposing (Locale)
import Klar.Rule.Op as Op exposing (Op(..))
import Klar.Rule.Vocabulary as Vocabulary exposing (FieldKind(..))
import Klar.Search as Search
import Set exposing (Set)


{-| What a field reads from one row.
-}
type Value
    = VText String
    | VNumber Float
    | VDate Date
    | VBool Bool
    | VChoice String
    | VMissing


{-| Reads a number the way people type it.
-}
parseNumber : String -> Maybe Float
parseNumber text =
    Result.toMaybe (Number.readAnyLanguage text)


{-| A whole number of days that is not negative ("30", "1 000"). A fraction of a
day is not a day count: the rule would have to round it behind the user's back.
-}
dayCount : String -> Maybe Int
dayCount text =
    parseNumber text
        |> Maybe.andThen
            (\n ->
                if n >= 0 && n < 10000000 && toFloat (round n) == n then
                    Just (round n)

                else
                    Nothing
            )


usableOperand : FieldKind -> Op -> String -> Bool
usableOperand kind op text =
    case kind of
        NumberKind ->
            parseNumber text /= Nothing

        DateKind ->
            if Op.isDayCount op then
                dayCount text /= Nothing

            else if op == InPeriod then
                Vocabulary.isPeriod text

            else
                Date.fromIso text /= Nothing

        _ ->
            String.trim text /= ""


{-| A number operand as it was read, in the format of the locale: "1 234,5" is
"1,234.5" in English. The user sees how the rule understood what was typed.
-}
numberWords : Locale -> String -> String
numberWords locale text =
    case parseNumber text of
        Just number ->
            let
                plain =
                    String.fromFloat number

                decimals =
                    case String.split "." plain of
                        [ _, fraction ] ->
                            String.length fraction

                        _ ->
                            0
            in
            if String.contains "e" plain then
                String.trim text

            else
                Format.decimal locale (min 20 decimals) number

        Nothing ->
            text


{-| The operands of a complete condition, read once.
-}
type alias Prepared =
    { operator : Op
    , text : String
    , choice : String
    , choices : Set String
    , number : Maybe Float
    , bounds : Maybe { low : Float, high : Float }
    , day : Maybe Int
    , days : Maybe { first : Int, last : Int }
    , count : Maybe Int
    , today : Int
    }


prepare : Date -> FieldKind -> Op -> List String -> Prepared
prepare today kind op values =
    let
        first =
            List.head values |> Maybe.withDefault ""

        second =
            values |> List.drop 1 |> List.head |> Maybe.withDefault ""

        todayDays =
            Date.toEpochDay today

        epochDay text =
            Date.fromIso text |> Maybe.map Date.toEpochDay

        count =
            dayCount first
    in
    { operator = op
    , text =
        if kind == TextKind then
            Search.normalize (String.trim first)

        else
            first
    , choice = first
    , choices = Set.fromList values
    , number = parseNumber first
    , bounds =
        Maybe.map2 (\a b -> { low = min a b, high = max a b }) (parseNumber first) (parseNumber second)
    , day = epochDay first
    , days =
        case op of
            InLastDays ->
                Maybe.map (\n -> { first = todayDays - n, last = todayDays }) count

            InNextDays ->
                Maybe.map (\n -> { first = todayDays, last = todayDays + n }) count

            InPeriod ->
                Vocabulary.periodRange today first

            _ ->
                Maybe.map2 (\a b -> { first = min a b, last = max a b }) (epochDay first) (epochDay second)
    , count = count
    , today = todayDays
    }


test : Prepared -> Value -> Bool
test p value =
    case value of
        VMissing ->
            case p.operator of
                IsEmpty ->
                    True

                IsNot ->
                    True

                NotContains ->
                    True

                NotBetween ->
                    True

                IsNoneOf ->
                    True

                _ ->
                    False

        VText text ->
            let
                normalized =
                    Search.normalize (String.trim text)
            in
            case p.operator of
                Is ->
                    normalized == p.text

                IsNot ->
                    normalized /= p.text

                Contains ->
                    String.contains p.text normalized

                NotContains ->
                    not (String.contains p.text normalized)

                StartsWith ->
                    String.startsWith p.text normalized

                EndsWith ->
                    String.endsWith p.text normalized

                IsEmpty ->
                    normalized == ""

                IsNotEmpty ->
                    normalized /= ""

                _ ->
                    False

        VNumber number ->
            let
                inside =
                    p.bounds |> Maybe.map (\b -> number >= b.low && number <= b.high)
            in
            case p.operator of
                IsNotEmpty ->
                    True

                IsEmpty ->
                    False

                Between ->
                    inside |> Maybe.withDefault True

                NotBetween ->
                    inside |> Maybe.map not |> Maybe.withDefault True

                _ ->
                    case p.number of
                        Nothing ->
                            True

                        Just operand ->
                            case p.operator of
                                Is ->
                                    number == operand

                                IsNot ->
                                    number /= operand

                                LessThan ->
                                    number < operand

                                LessOrEqual ->
                                    number <= operand

                                GreaterThan ->
                                    number > operand

                                GreaterOrEqual ->
                                    number >= operand

                                _ ->
                                    False

        VDate date ->
            let
                days =
                    Date.toEpochDay date

                within =
                    p.days |> Maybe.map (\span -> days >= span.first && days <= span.last)

                compared check =
                    p.day |> Maybe.map check |> Maybe.withDefault True
            in
            case p.operator of
                IsNotEmpty ->
                    True

                IsEmpty ->
                    False

                Between ->
                    within |> Maybe.withDefault True

                NotBetween ->
                    within |> Maybe.map not |> Maybe.withDefault True

                InLastDays ->
                    within |> Maybe.withDefault True

                InNextDays ->
                    within |> Maybe.withDefault True

                InPeriod ->
                    within |> Maybe.withDefault True

                MoreThanDaysAgo ->
                    p.count |> Maybe.map (\n -> days < p.today - n) |> Maybe.withDefault True

                MoreThanDaysAhead ->
                    p.count |> Maybe.map (\n -> days > p.today + n) |> Maybe.withDefault True

                Is ->
                    compared (\other -> days == other)

                IsNot ->
                    compared (\other -> days /= other)

                Before ->
                    compared (\other -> days < other)

                After ->
                    compared (\other -> days > other)

                OnOrBefore ->
                    compared (\other -> days <= other)

                OnOrAfter ->
                    compared (\other -> days >= other)

                _ ->
                    False

        VBool flag ->
            case p.operator of
                IsTrue ->
                    flag

                IsFalse ->
                    not flag

                _ ->
                    False

        VChoice choice ->
            case p.operator of
                Is ->
                    choice == p.choice

                IsNot ->
                    choice /= p.choice

                IsAnyOf ->
                    Set.member choice p.choices

                IsNoneOf ->
                    not (Set.member choice p.choices)

                IsEmpty ->
                    False

                IsNotEmpty ->
                    True

                _ ->
                    False
