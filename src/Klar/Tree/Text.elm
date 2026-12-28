module Klar.Tree.Text exposing (..)

{-| The texts of `Klar.Tree`. Not exposed.
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)
import Klar.Tree.Types exposing (..)


texts : Locale -> Texts
texts loc =
    let
        pick nb en =
            Locale.pick loc { nb = nb, en = en }
    in
    { filterLabel = pick "Filtrer treet" "Filter the tree"
    , filterPlaceholder = pick "Søk i treet ..." "Search the tree ..."
    , loading = pick "Henter ..." "Loading ..."
    , loadingNode = \name -> pick ("Henter " ++ name ++ " ...") ("Loading " ++ name ++ " ...")
    , load = pick "Last inn" "Load"
    , retry = pick "Prøv igjen" "Try again"
    , retryNode = \name -> pick ("Prøv igjen: " ++ name) ("Try again: " ++ name)
    , emptyBranch = pick "Ingen elementer" "No items"
    , noMatches = pick "Ingen treff" "No matches"
    , matches = \n -> Format.int loc n ++ " " ++ Format.plural loc n { one = pick "treff" "match", other = pick "treff" "matches" }
    , showMore = \n -> pick ("Vis " ++ Format.int loc n ++ " flere") ("Show " ++ Format.int loc n ++ " more")
    , noNodes = pick "Ingen noder" "No nodes"
    }
