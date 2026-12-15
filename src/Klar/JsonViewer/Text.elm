module Klar.JsonViewer.Text exposing (texts)

{-| The built-in text of `Klar.JsonViewer`, in English and Norwegian Bokmål. Not exposed.
-}

import Klar.Format as Format
import Klar.JsonViewer.Types exposing (Texts)
import Klar.Locale as Locale exposing (Locale)


texts : Locale -> Texts
texts loc =
    let
        pick nb en =
            Locale.pick loc { nb = nb, en = en }
    in
    { expandAll = pick "Utvid alle" "Expand all"
    , collapseAll = pick "Skjul alle" "Collapse all"
    , key = \n -> Format.int loc n ++ " " ++ Format.plural loc n { one = pick "nøkkel" "key", other = pick "nøkler" "keys" }
    , item = \n -> Format.int loc n ++ " " ++ Format.plural loc n { one = pick "element" "item", other = pick "elementer" "items" }
    , showMore = \n -> pick ("Vis " ++ Format.int loc n ++ " flere") ("Show " ++ Format.int loc n ++ " more")
    , cannotShow = pick "Verdien kan ikke vises." "The value cannot be shown."
    , tooDeep = pick "for dypt til å vises" "too deep to show"
    , json = "JSON"
    , showAll = pick "Vis alt" "Show all"
    , showLess = pick "Vis mindre" "Show less"
    , findLabel = pick "Finn i JSON" "Find in JSON"
    , previousMatch = pick "Forrige treff" "Previous match"
    , nextMatch = pick "Neste treff" "Next match"
    , matchCount = \n total -> Format.int loc n ++ pick " av " " of " ++ Format.int loc total
    , matchSpoken = \n total at -> Format.int loc n ++ pick " av " " of " ++ Format.int loc total ++ pick " treff: " " matches: " ++ at
    , noMatches = pick "Ingen treff" "No matches"
    }
