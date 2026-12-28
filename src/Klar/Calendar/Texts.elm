module Klar.Calendar.Texts exposing (..)

{-| The calendar's built-in texts and the spoken labels. Unexposed.
-}

import Klar.Calendar.Types exposing (..)
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)


strings : Locale -> Strings
strings lang =
    Locale.pick lang
        { nb =
            { calendar = "Kalender"
            , previousMonth = "Forrige måned"
            , nextMonth = "Neste måned"
            , previousYear = "Forrige år"
            , nextYear = "Neste år"
            , previousYears = "Forrige 20 år"
            , nextYears = "Neste 20 år"
            , chooseMonth = "Velg måned og år"
            , chooseYear = "Velg år"
            , week = "Uke"
            , weekNumber = "Ukenummer"
            , today = "I dag"
            , loading = "Laster"
            , retry = "Prøv igjen"
            , selected = \day -> "Valgt: " ++ day
            , started = \day -> "Start: " ++ day ++ ". Velg sluttdato."
            , period = \from to -> "Valgt periode: " ++ from ++ " til " ++ to
            }
        , en =
            { calendar = "Calendar"
            , previousMonth = "Previous month"
            , nextMonth = "Next month"
            , previousYear = "Previous year"
            , nextYear = "Next year"
            , previousYears = "Previous 20 years"
            , nextYears = "Next 20 years"
            , chooseMonth = "Choose month and year"
            , chooseYear = "Choose year"
            , week = "Wk"
            , weekNumber = "Week number"
            , today = "Today"
            , loading = "Loading"
            , retry = "Try again"
            , selected = \day -> "Selected: " ++ day
            , started = \day -> "Start: " ++ day ++ ". Choose the end date."
            , period = \from to -> "Selected period: " ++ from ++ " to " ++ to
            }
        }


{-| What a screen reader hears when the selection changes: the chosen day, the
first day of a period with the hint to choose the end, or the whole period.
-}
announcement : Locale -> Strings -> Inner -> String
announcement lang text s =
    case s.selection of
        SingleSelection (Just day) ->
            text.selected (dayLabel lang day)

        SingleSelection Nothing ->
            ""

        RangeSelection (RangeChoosing begin) ->
            text.started (dayLabel lang begin)

        RangeSelection (RangeDone from to) ->
            text.period (Format.dateLong lang from) (Format.dateLong lang to)

        RangeSelection RangeNone ->
            ""


boolString : Bool -> String
boolString flag =
    if flag then
        "true"

    else
        "false"


capitalize : String -> String
capitalize text =
    case String.uncons text of
        Just ( first, rest ) ->
            String.cons (Char.toUpper first) rest

        Nothing ->
            text


{-| The heading of a month, such as "October 2026".
-}
heading : Locale -> Int -> Int -> String
heading lang year month =
    Date.fromParts year month 1
        |> Maybe.map (Format.monthYear lang)
        |> Maybe.withDefault ""


{-| The texts of the marks of one day, for its spoken label and its tooltip, in
the order they were given. The same text given several times is said once with
how many there are ("Order due (3)"), so a backend that sends one mark per
order does not make the label a long repetition. A `count` without a text says
its number, as the day shows it; a `dot` without a text says nothing.
-}
markTexts : List Marker -> List String
markTexts marks =
    let
        texts =
            List.filterMap
                (\(Marker _ kind text) ->
                    case ( Internal.nonEmpty text, kind ) of
                        ( Just given, _ ) ->
                            Just given

                        ( Nothing, Count n ) ->
                            Just (String.fromInt n)

                        ( Nothing, Dot _ ) ->
                            Nothing
                )
                marks

        times text =
            List.length (List.filter ((==) text) texts)

        firsts =
            List.foldl
                (\text seen ->
                    if List.member text seen then
                        seen

                    else
                        text :: seen
                )
                []
                texts
                |> List.reverse
    in
    List.map
        (\text ->
            case times text of
                1 ->
                    text

                n ->
                    text ++ " (" ++ String.fromInt n ++ ")"
        )
        firsts


{-| The spoken label of a day, such as "Tuesday 20 October 2026".
-}
dayLabel : Locale -> Date -> String
dayLabel lang day =
    Locale.weekdayLong lang (Date.weekday day) ++ " " ++ Format.dateLong lang day
