module Copy.Chrome exposing
    ( goTo
    , groupGeneral
    , groupNavigation
    , helpTitle
    , openPalette
    , palettePlaceholder
    , showShortcuts
    , toastFailedBody
    , toastFailedTitle
    , toastSavedBody
    , toastSavedTitle
    )

{-| The texts of the command palette, the shortcut sheet and the toasts.
-}

import Klar.Locale as Locale exposing (Locale)


groupNavigation : Locale -> String
groupNavigation locale =
    Locale.pick locale { nb = "Navigasjon", en = "Navigation" }


groupGeneral : Locale -> String
groupGeneral locale =
    Locale.pick locale { nb = "Generelt", en = "General" }


goTo : Locale -> String -> String
goTo locale title =
    Locale.pick locale { nb = "Gå til " ++ String.toLower title, en = "Go to " ++ String.toLower title }


openPalette : Locale -> String
openPalette locale =
    Locale.pick locale { nb = "Åpne kommandopaletten", en = "Open the command palette" }


showShortcuts : Locale -> String
showShortcuts locale =
    Locale.pick locale { nb = "Vis hurtigtaster", en = "Show the keyboard shortcuts" }


helpTitle : Locale -> String
helpTitle locale =
    Locale.pick locale { nb = "Hurtigtaster", en = "Keyboard shortcuts" }


palettePlaceholder : Locale -> String
palettePlaceholder locale =
    Locale.pick locale { nb = "Søk etter sider og kommandoer", en = "Search pages and commands" }


toastSavedTitle : Locale -> String
toastSavedTitle locale =
    Locale.pick locale { nb = "Innstillinger lagret", en = "Settings saved" }


toastSavedBody : Locale -> String
toastSavedBody locale =
    Locale.pick locale { nb = "Valget ditt er lagret på serveren.", en = "Your choice is saved on the server." }


toastFailedTitle : Locale -> String
toastFailedTitle locale =
    Locale.pick locale { nb = "Kunne ikke lagre innstillingene", en = "Could not save the settings" }


toastFailedBody : Locale -> String
toastFailedBody locale =
    Locale.pick locale
        { nb = "Valget gjelder i denne nettleseren, men ikke på serveren."
        , en = "The choice holds in this browser but not on the server."
        }
