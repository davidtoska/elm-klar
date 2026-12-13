module Klar.RecurrencePicker.Text exposing (Strings, anchorLabel, everyWords, strings)

{-| The words of `Klar.RecurrencePicker`, in English and Norwegian Bokmål.

Not for application code.

-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)
import Klar.Recurrence.Words as Words
import Klar.RecurrencePicker.Types exposing (Anchor(..), Frequency(..))


type alias Strings =
    { repeat : String
    , frequency : String
    , once : String
    , daily : String
    , weekly : String
    , monthly : String
    , yearly : String
    , repeatEvery : String
    , repeatOn : String
    , ends : String
    , never : String
    , afterCount : String
    , onDate : String
    , afterPrefix : String
    , endDate : String
    , count : String
    , nextDates : String
    , firstDates : String
    , andMore : String
    , noDates : String
    , skipped : String
    , removeAll : String
    }


strings : Locale -> Strings
strings lang =
    Locale.pick lang
        { nb =
            { repeat = "Gjenta"
            , frequency = "Hvor ofte"
            , once = "Gjentas ikke"
            , daily = "Daglig"
            , weekly = "Ukentlig"
            , monthly = "Månedlig"
            , yearly = "Årlig"
            , repeatEvery = "Gjenta hver"
            , repeatOn = "Gjenta på"
            , ends = "Slutter"
            , never = "Aldri"
            , afterCount = "Etter et antall ganger"
            , onDate = "På en dato"
            , afterPrefix = "Etter"
            , endDate = "Sluttdato"
            , count = "Antall ganger"
            , nextDates = "Neste datoer"
            , firstDates = "Første datoer"
            , andMore = "og flere"
            , noDates = "Ingen datoer passer til regelen."
            , skipped = "Datoer som hoppes over"
            , removeAll = "Fjern alle"
            }
        , en =
            { repeat = "Repeat"
            , frequency = "Frequency"
            , once = "Does not repeat"
            , daily = "Daily"
            , weekly = "Weekly"
            , monthly = "Monthly"
            , yearly = "Yearly"
            , repeatEvery = "Repeat every"
            , repeatOn = "Repeat on"
            , ends = "Ends"
            , never = "Never"
            , afterCount = "After a number of times"
            , onDate = "On a date"
            , afterPrefix = "After"
            , endDate = "End date"
            , count = "Number of times"
            , nextDates = "Next dates"
            , firstDates = "First dates"
            , andMore = "and more"
            , noDates = "No dates match the rule."
            , skipped = "Skipped dates"
            , removeAll = "Remove all"
            }
        }


{-| "Every" and "weeks", with the right forms for the number.
-}
everyWords : Locale -> Frequency -> Maybe Float -> { prefix : String, unit : String }
everyWords lang frequency number =
    let
        n =
            number |> Maybe.map round |> Maybe.withDefault 2

        pick one other =
            Format.plural lang n { one = one, other = other }

        -- Norwegian counts with an ordinal: hver 2. uke
        nth unit =
            if n == 1 then
                unit

            else
                ". " ++ unit
    in
    case frequency of
        Daily ->
            Locale.pick lang
                { nb = { prefix = "Hver", unit = nth "dag" }
                , en = { prefix = "Every", unit = pick "day" "days" }
                }

        Weekly ->
            Locale.pick lang
                { nb = { prefix = "Hver", unit = nth "uke" }
                , en = { prefix = "Every", unit = pick "week" "weeks" }
                }

        Monthly ->
            Locale.pick lang
                { nb = { prefix = "Hver", unit = nth "måned" }
                , en = { prefix = "Every", unit = pick "month" "months" }
                }

        _ ->
            Locale.pick lang
                { nb = { prefix = "Hvert", unit = nth "år" }
                , en = { prefix = "Every", unit = pick "year" "years" }
                }


{-| The words of one choice of the day of a monthly or yearly rule.
-}
anchorLabel : Locale -> Frequency -> Anchor -> String
anchorLabel lang frequency anchor =
    case anchor of
        AnchorDay month day ->
            Locale.pick lang
                { nb =
                    if frequency == Yearly then
                        "Den " ++ String.fromInt day ++ ". " ++ Locale.monthLong lang month

                    else
                        "Den " ++ String.fromInt day ++ ". i måneden"
                , en =
                    if frequency == Yearly then
                        "On " ++ String.fromInt day ++ " " ++ Locale.monthLong lang month

                    else
                        "On day " ++ String.fromInt day ++ " of the month"
                }

        AnchorNth ordinal weekday month ->
            let
                phrase =
                    Words.ordinalDay lang ordinal weekday
            in
            Locale.pick lang
                { nb =
                    if frequency == Yearly then
                        "Den " ++ phrase ++ " i " ++ Locale.monthLong lang month

                    else
                        "Den " ++ phrase ++ " i måneden"
                , en =
                    if frequency == Yearly then
                        "On the " ++ phrase ++ " of " ++ Locale.monthLong lang month

                    else
                        "On the " ++ phrase ++ " of the month"
                }

        AnchorLastDay month ->
            Locale.pick lang
                { nb =
                    if frequency == Yearly then
                        "Den siste dagen i " ++ Locale.monthLong lang month

                    else
                        "Den siste dagen i måneden"
                , en =
                    if frequency == Yearly then
                        "On the last day of " ++ Locale.monthLong lang month

                    else
                        "On the last day of the month"
                }
