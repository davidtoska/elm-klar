module Klar.DateRangePicker.Text exposing (..)

{-| The built-in text of `Klar.DateRangePicker`, English and Norwegian Bokmål. Not exposed.
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


type alias Strings =
    { placeholder : String
    , fromDate : String
    , toDate : String
    , openCalendar : String
    , dialog : String
    , presets : String
    , pickStart : String
    , pickEnd : String
    , clear : String
    }


strings : Locale -> Strings
strings lang =
    Locale.pick lang
        { nb =
            { placeholder = "dd.mm.åååå"
            , fromDate = "fra dato"
            , toDate = "til dato"
            , openCalendar = "Åpne kalender"
            , dialog = "Velg periode"
            , presets = "Hurtigvalg"
            , pickStart = "Velg startdato"
            , pickEnd = "Velg sluttdato"
            , clear = "Tøm feltet"
            }
        , en =
            { placeholder = "yyyy-mm-dd"
            , fromDate = "from date"
            , toDate = "to date"
            , openCalendar = "Open calendar"
            , dialog = "Choose period"
            , presets = "Quick choices"
            , pickStart = "Choose the start date"
            , pickEnd = "Choose the end date"
            , clear = "Clear field"
            }
        }


daysText : Locale -> Int -> String
daysText lang n =
    String.fromInt n
        ++ " "
        ++ Format.plural lang n (Locale.pick lang { nb = { one = "dag", other = "dager" }, en = { one = "day", other = "days" } })
