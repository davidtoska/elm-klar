module Klar.SavedViews.Text exposing (texts)

{-| The built-in text of `Klar.SavedViews`, in both languages. Not exposed.
-}

import Klar.Locale as Locale exposing (Locale)
import Klar.SavedViews.Types exposing (Texts)


texts : Locale -> Texts
texts lang =
    Locale.pick lang
        { nb =
            { views = "Visninger"
            , title = "Lagrede visninger"
            , activeView = "Aktiv visning"
            , noViews = "Ingen lagrede visninger ennå. Lagre filteret du har nå for å finne det igjen."
            , defaultBadge = "Standard"
            , sharedBadge = "Delt"
            , modified = "endret"
            , defaultView = "Standardvisning"
            , rename = "Gi nytt navn"
            , delete = "Slett"
            , deleteQuestion = \name -> "Slette «" ++ name ++ "»?"
            , saveCurrent = "Lagre gjeldende visning ..."
            , updateView = \name -> "Oppdater «" ++ name ++ "» med endringene"
            , reset = "Tilbakestill"
            , noFilters = "ingen filtre"
            , name = "Navn på visningen"
            , newName = "Nytt navn"
            , namePlaceholder = "For eksempel «Forfalt i Oslo»"
            , note = "Merknad"
            , optional = "(valgfritt)"
            , save = "Lagre"
            , cancel = "Avbryt"
            , missing = "Skriv inn et navn."
            , taken = "Det finnes allerede en visning med dette navnet."
            , loading = "Laster lagrede visninger …"
            , retry = "Prøv igjen"
            , locked = "Låst: kan ikke gis nytt navn eller slettes"
            }
        , en =
            { views = "Views"
            , title = "Saved views"
            , activeView = "Active view"
            , noViews = "No saved views yet. Save the current filter to find it again."
            , defaultBadge = "Default"
            , sharedBadge = "Shared"
            , modified = "modified"
            , defaultView = "Default view"
            , rename = "Rename"
            , delete = "Delete"
            , deleteQuestion = \name -> "Delete “" ++ name ++ "”?"
            , saveCurrent = "Save current view ..."
            , updateView = \name -> "Update “" ++ name ++ "” with the changes"
            , reset = "Reset"
            , noFilters = "no filters"
            , name = "Name of the view"
            , newName = "New name"
            , namePlaceholder = "For example “Overdue in Oslo”"
            , note = "Note"
            , optional = "(optional)"
            , save = "Save"
            , cancel = "Cancel"
            , missing = "Enter a name."
            , taken = "There is already a view with this name."
            , loading = "Loading saved views …"
            , retry = "Try again"
            , locked = "Locked: cannot be renamed or deleted"
            }
        }
