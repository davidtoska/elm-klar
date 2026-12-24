module Copy.Settings exposing (word)

{-| The texts of the settings page beyond language, mode and density, in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "profile" ->
            pick locale "Profil" "Profile"

        "profileHint" ->
            pick locale "En administrator endrer navn, rolle og depoter." "An administrator changes the name, role and depots."

        "name" ->
            pick locale "Navn" "Name"

        "email" ->
            pick locale "E-post" "Email"

        "role" ->
            pick locale "Rolle" "Role"

        "depots" ->
            pick locale "Depoter" "Depots"

        "allDepots" ->
            pick locale "Alle depoter" "All depots"

        "password" ->
            pick locale "Passord" "Password"

        "passwordHint" ->
            pick locale "Du logges ut av andre nettlesere." "You are signed out of other browsers."

        "current" ->
            pick locale "Nåværende passord" "Current password"

        "new" ->
            pick locale "Nytt passord" "New password"

        "repeat" ->
            pick locale "Gjenta nytt passord" "Repeat the new password"

        "differs" ->
            pick locale "Passordene er ikke like." "The passwords are not the same."

        "atLeast" ->
            pick locale "Minst 10 tegn." "At least 10 characters."

        "change" ->
            pick locale "Bytt passord" "Change password"

        "changed" ->
            pick locale "Passordet er byttet." "The password is changed."

        "preview" ->
            pick locale "Forhåndsvisning" "Preview"

        "previewHint" ->
            pick locale "Slik ser siden ut med valgene ovenfor." "How the pages look with the choices above."

        "primary" ->
            pick locale "Lagre rute" "Save route"

        "secondary" ->
            pick locale "Avbryt" "Cancel"

        "late" ->
            pick locale "Forsinket" "Late"

        "onTime" ->
            pick locale "I rute" "On time"

        "failed" ->
            pick locale "Mislykket" "Failed"

        "previewNote" ->
            pick locale "Rute OSL-01 er publisert." "Route OSL-01 is published."

        "system" ->
            pick locale "Følg systemet" "System"

        _ ->
            key
