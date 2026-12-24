module Copy.Files exposing
    ( addedBy
    , choose
    , deleteFile
    , deleteQuestion
    , deleteWarning
    , none
    , title
    )

{-| The words of an issue's attachments, English first.
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


title : Locale -> Int -> String
title l count =
    pick l "Attachments" "Vedlegg" ++ " (" ++ Format.int l count ++ ")"


none : Locale -> String
none l =
    pick l "No attachments." "Ingen vedlegg."


choose : Locale -> String
choose l =
    pick l "Attach files" "Legg ved filer"


addedBy : Locale -> String -> String -> String
addedBy l name time =
    pick l ("Added by " ++ name ++ " " ++ time) ("Lagt til av " ++ name ++ " " ++ time)


deleteFile : Locale -> String -> String
deleteFile l name =
    pick l ("Delete " ++ name) ("Slett " ++ name)


deleteQuestion : Locale -> String -> String
deleteQuestion l name =
    pick l ("Delete " ++ name ++ "?") ("Slette " ++ name ++ "?")


deleteWarning : Locale -> String
deleteWarning l =
    pick l
        "The file cannot be brought back. The history still says that it was here."
        "Filen kan ikke hentes tilbake. Historikken sier fortsatt at den var her."
