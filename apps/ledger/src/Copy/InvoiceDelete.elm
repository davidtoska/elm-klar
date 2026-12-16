module Copy.InvoiceDelete exposing (body, cancel, confirm, deleteDraft, failedTitle, title)

{-| The words of "Delete draft" on the invoice page.
-}

import Klar.Locale as Locale exposing (Locale)


deleteDraft : Locale -> String
deleteDraft locale =
    Locale.pick locale { nb = "Slett kladd", en = "Delete draft" }


title : Locale -> String
title locale =
    Locale.pick locale { nb = "Slette kladden?", en = "Delete the draft?" }


body : Locale -> String
body locale =
    Locale.pick locale
        { nb = "Kladden og linjene fjernes. Ingenting er bokført, og et fakturanummer er ikke brukt. Dette kan ikke angres."
        , en = "The draft and its lines are removed. Nothing has been posted and no invoice number has been used. This cannot be undone."
        }


confirm : Locale -> String
confirm locale =
    Locale.pick locale { nb = "Slett", en = "Delete" }


cancel : Locale -> String
cancel locale =
    Locale.pick locale { nb = "Avbryt", en = "Cancel" }


failedTitle : Locale -> String
failedTitle locale =
    Locale.pick locale { nb = "Kladden kunne ikke slettes", en = "The draft could not be deleted" }
