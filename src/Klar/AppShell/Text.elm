module Klar.AppShell.Text exposing (Texts, texts)

{-| The built-in text of `Klar.AppShell` in English and Norwegian Bokmål. Not exposed.
-}

import Klar.Locale as Locale exposing (Locale)


type alias Texts =
    { skip : String
    , search : String
    , searchLabel : String
    , collapse : String
    , expand : String
    , menu : String
    , sidebar : String
    , content : String
    }


texts : Locale -> Texts
texts locale_ =
    Locale.pick locale_
        { nb =
            { skip = "Hopp til hovedinnhold"
            , search = "Søk ..."
            , searchLabel = "Søk"
            , collapse = "Skjul sidemenyen"
            , expand = "Vis sidemenyen"
            , menu = "Meny"
            , sidebar = "Sidepanel"
            , content = "Innhold"
            }
        , en =
            { skip = "Skip to main content"
            , search = "Search ..."
            , searchLabel = "Search"
            , collapse = "Hide the sidebar"
            , expand = "Show the sidebar"
            , menu = "Menu"
            , sidebar = "Sidebar"
            , content = "Content"
            }
        }
