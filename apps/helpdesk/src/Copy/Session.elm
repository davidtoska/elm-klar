module Copy.Session exposing (..)

{-| The texts of signing in and out, the demo users and the role names.
-}

import Copy exposing (p)
import Copy.Names as Names
import Klar.Locale exposing (Locale)


signIn : Locale -> String
signIn l =
    p l "Logg inn" "Sign in"


signingIn : Locale -> String
signingIn l =
    p l "Logger inn ..." "Signing in ..."


signOut : Locale -> String
signOut l =
    p l "Logg ut" "Sign out"


stillSignedIn : Locale -> String
stillSignedIn l =
    p l "Du er fortsatt innlogget." "You are still signed in."


email : Locale -> String
email l =
    p l "E-post" "Email"


password : Locale -> String
password l =
    p l "Passord" "Password"


signInFailed : Locale -> String
signInFailed l =
    p l "Innloggingen mislyktes" "Sign-in failed"


demoHint : Locale -> String
demoHint l =
    p l "Demobrukere (kun syntetiske data):" "Demo users (synthetic data only):"


signInAs : Locale -> String -> String -> String
signInAs l name role =
    p l ("Logg inn som " ++ name ++ " (" ++ roleName l role ++ ")") ("Sign in as " ++ name ++ " (" ++ roleName l role ++ ")")


switchDemo : Locale -> String -> String -> String
switchDemo l name role =
    p l ("Bytt demobruker: " ++ name ++ " (" ++ roleName l role ++ ")") ("Switch demo user: " ++ name ++ " (" ++ roleName l role ++ ")")


signInLead : Locale -> String
signInLead l =
    p l "Logg inn for å jobbe med kundesaker." "Sign in to work on customer tickets."


signedOutNotice : Locale -> String
signedOutNotice l =
    p l "Du er logget ut. Logg inn igjen." "You are signed out. Sign in again."


roleName : Locale -> String -> String
roleName l role =
    case role of
        "observer" ->
            p l "observatør (lesetilgang)" "observer (read-only)"

        "editor" ->
            p l "redaktør" "editor"

        "agent" ->
            p l "agent" "agent"

        "lead" ->
            p l "teamleder" "team lead"

        "admin" ->
            p l "administrator" "administrator"

        other ->
            other


{-| The reason a control is disabled: the permission the role lacks.
-}
needsPermission : Locale -> String -> String
needsPermission l permission =
    p l ("Krever tillatelsen «" ++ Names.permission l permission ++ "».") ("Needs the permission \"" ++ Names.permission l permission ++ "\".")


{-| The reason a control is disabled: the ticket's queue is not one of the person's.
-}
notQueueMember : Locale -> String -> String
notQueueMember l queue =
    p l ("Du er ikke medlem av " ++ queue ++ ".") ("You are not a member of " ++ queue ++ ".")


noAccessTitle : Locale -> String
noAccessTitle l =
    p l "Ingen tilgang" "No access"


noAccessText : Locale -> String -> String
noAccessText l permission =
    p l ("Denne siden krever tilgangen " ++ Names.permission l permission ++ ", som rollen din ikke har.") ("This page needs the permission " ++ Names.permission l permission ++ ", which your role does not have.")
