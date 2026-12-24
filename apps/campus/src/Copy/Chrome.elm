module Copy.Chrome exposing
    ( goTo
    , goToNotices
    , groupForms
    , groupGeneral
    , groupNavigation
    , groupTimetable
    , helpTitle
    , keyNext
    , keyPrevious
    , keyToday
    , newStudent
    , openPalette
    , palettePlaceholder
    , saveForm
    , showShortcuts
    , studentSaved
    , toastFailedBody
    , toastFailedTitle
    , toastSavedBody
    , toastSavedTitle
    , undo
    , undone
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


newStudent : Locale -> String
newStudent locale =
    Locale.pick locale { nb = "Ny elev", en = "New student" }


saveForm : Locale -> String
saveForm locale =
    Locale.pick locale { nb = "Lagre skjemaet", en = "Save the form" }


studentSaved : Locale -> String
studentSaved locale =
    Locale.pick locale { nb = "Eleven er lagret", en = "Student saved" }


groupForms : Locale -> String
groupForms locale =
    Locale.pick locale { nb = "Skjema", en = "Forms" }


goTo : Locale -> String -> String
goTo locale title =
    Locale.pick locale { nb = "Gå til " ++ String.toLower title, en = "Go to " ++ String.toLower title }


goToNotices : Locale -> String
goToNotices locale =
    Locale.pick locale { nb = "Gå til varslene i hjørnet", en = "Go to the messages in the corner" }


undo : Locale -> String
undo locale =
    Locale.pick locale { nb = "Angre", en = "Undo" }


undone : Locale -> Int -> String
undone locale count =
    Locale.pick locale { nb = "Angret: " ++ String.fromInt count ++ " fravær er slik de var.", en = "Undone: " ++ String.fromInt count ++ " marks are what they were." }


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


groupTimetable : Locale -> String
groupTimetable locale =
    Locale.pick locale { nb = "Timeplan", en = "Timetable" }


keyToday : Locale -> String
keyToday locale =
    Locale.pick locale { nb = "Gå til i dag", en = "Go to today" }


keyPrevious : Locale -> String
keyPrevious locale =
    Locale.pick locale { nb = "Forrige dag eller uke", en = "Previous day or week" }


keyNext : Locale -> String
keyNext locale =
    Locale.pick locale { nb = "Neste dag eller uke", en = "Next day or week" }
