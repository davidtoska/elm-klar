module Klar.CommandPalette.Text exposing (..)

{-| The built-in text of a `Klar.CommandPalette`. Not exposed.
-}

import Klar.Locale as Locale exposing (Locale)


texts : Locale -> { placeholder : String, label : String, noResults : String, recent : String, retry : String, clear : String, navigate : String, select : String, close : String, searching : String }
texts language =
    { placeholder = Locale.pick language { nb = "Søk etter kommandoer og innhold ...", en = "Search commands and content ..." }
    , label = Locale.pick language { nb = "Kommandopalett", en = "Command palette" }
    , noResults = Locale.pick language { nb = "Ingen treff", en = "No results" }
    , recent = Locale.pick language { nb = "Nylig brukt", en = "Recent" }
    , retry = Locale.pick language { nb = "Prøv igjen", en = "Try again" }
    , clear = Locale.pick language { nb = "Tøm søket", en = "Clear search" }
    , navigate = Locale.pick language { nb = "Naviger", en = "Navigate" }
    , select = Locale.pick language { nb = "Velg", en = "Select" }
    , close = Locale.pick language { nb = "Lukk", en = "Close" }
    , searching = Locale.pick language { nb = "Søker ...", en = "Searching ..." }
    }


resultCountText : Locale -> Int -> String
resultCountText language count =
    Locale.pick language
        { nb = String.fromInt count ++ " treff"
        , en =
            if count == 1 then
                "1 result"

            else
                String.fromInt count ++ " results"
        }
