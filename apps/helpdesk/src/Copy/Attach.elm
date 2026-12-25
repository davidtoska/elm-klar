module Copy.Attach exposing (attach, label, notAdded, sizeOf, stillFailed, stillUploading)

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


{-| Chosen files that wait in the list because another file of the same choice was refused.
-}
notAdded : Locale -> { waiting : List String, refused : List String } -> String
notAdded l { waiting, refused } =
    let
        list =
            String.join ", " waiting

        -- The button is off as long as a refused file is among the chosen ones.
        ( firstNb, firstEn ) =
            if List.isEmpty refused then
                ( "Trykk", "Press" )

            else
                ( "Fjern " ++ String.join ", " refused ++ ", og trykk", "Remove " ++ String.join ", " refused ++ " and press" )

        add =
            -- The words of the button itself.
            if List.length waiting == 1 then
                p l "Legg filen i køen" "Add file to queue"

            else
                p l "Legg filer i køen" "Add files to queue"
    in
    p l
        ("Ikke lagt til ennå: " ++ list ++ ". " ++ firstNb ++ " «" ++ add ++ "», eller tøm valget.")
        ("Not added yet: " ++ list ++ ". " ++ firstEn ++ " \"" ++ add ++ "\", or clear the selection.")


stillFailed : Locale -> String
stillFailed l =
    p l "En fil ble ikke lastet opp. Prøv igjen eller fjern den." "A file was not uploaded. Try again or remove it."
