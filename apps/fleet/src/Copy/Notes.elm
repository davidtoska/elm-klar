module Copy.Notes exposing (none, title)

{-| The texts of the internal notes (D6), in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


title : Locale -> String
title locale =
    pick locale "Interne notater" "Internal notes"


none : Locale -> String
none locale =
    pick locale "Ingen notater." "No notes."
