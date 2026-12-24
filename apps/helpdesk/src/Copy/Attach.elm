module Copy.Attach exposing (attach, label, sizeOf, stillFailed, stillUploading)

{-| The texts of the files on a reply and on a new ticket (S41).
-}

import Copy exposing (p)
import Klar.Format as Format
import Klar.Locale exposing (Locale)


attach : Locale -> String
attach l =
    p l "Legg ved filer" "Attach files"


label : Locale -> String
label l =
    p l "Vedlegg" "Attachments"


sizeOf : Locale -> Int -> String
sizeOf =
    Format.bytes


stillUploading : Locale -> String
stillUploading l =
    p l "Vent til filene er lastet opp." "Wait until the files are uploaded."


stillFailed : Locale -> String
stillFailed l =
    p l "En fil ble ikke lastet opp. Prøv igjen eller fjern den." "A file was not uploaded. Try again or remove it."
