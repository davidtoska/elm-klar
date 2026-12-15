module Copy.Members exposing
    ( actionLabel
    , actionMessage
    , actionQuestion
    , bulkAction
    , bulkDone
    , bulkRoleLabel
    , cancel
    , deactivate
    , exportCsv
    , factEmail
    , factName
    , factRole
    , memberDone
    , noSessions
    , reactivate
    , revokeSessions
    , roleChanged
    , roleRestored
    , sessions
    , sessionsRevoked
    , trail
    )

{-| The texts of the Member page and of the bulk actions on Members, in both languages
(COMMON 1.13).
-}

import Klar.Locale as Locale exposing (Locale)


factName : Locale -> String
factName locale =
    Locale.pick locale { nb = "Navn", en = "Name" }


factEmail : Locale -> String
factEmail locale =
    Locale.pick locale { nb = "E-post", en = "Email" }


factRole : Locale -> String
factRole locale =
    Locale.pick locale { nb = "Rolle", en = "Role" }


sessions : Locale -> String
sessions locale =
    Locale.pick locale { nb = "Økter", en = "Sessions" }


noSessions : Locale -> String
noSessions locale =
    Locale.pick locale { nb = "Ingen aktive økter.", en = "No active sessions." }


trail : Locale -> String
trail locale =
    Locale.pick locale { nb = "Aktivitet", en = "Activity" }


deactivate : Locale -> String
deactivate locale =
    Locale.pick locale { nb = "Deaktiver", en = "Deactivate" }


reactivate : Locale -> String
reactivate locale =
    Locale.pick locale { nb = "Reaktiver", en = "Reactivate" }


revokeSessions : Locale -> String
revokeSessions locale =
    Locale.pick locale { nb = "Avslutt økter", en = "Revoke sessions" }


cancel : Locale -> String
cancel locale =
    Locale.pick locale { nb = "Avbryt", en = "Cancel" }


actionLabel : Locale -> String -> String
actionLabel locale action =
    case action of
        "deactivate" ->
            deactivate locale

        "reactivate" ->
            reactivate locale

        _ ->
            revokeSessions locale


actionQuestion : Locale -> String -> String -> String
actionQuestion locale action name =
    case action of
        "deactivate" ->
            Locale.pick locale { nb = "Deaktivere " ++ name ++ "?", en = "Deactivate " ++ name ++ "?" }

        "reactivate" ->
            Locale.pick locale { nb = "Reaktivere " ++ name ++ "?", en = "Reactivate " ++ name ++ "?" }

        _ ->
            Locale.pick locale { nb = "Avslutte øktene til " ++ name ++ "?", en = "End the sessions of " ++ name ++ "?" }


actionMessage : Locale -> String -> String
actionMessage locale action =
    case action of
        "deactivate" ->
            Locale.pick locale { nb = "Medlemmet logges ut og kan ikke logge inn før det reaktiveres.", en = "The member is signed out and cannot sign in until reactivated." }

        "reactivate" ->
            Locale.pick locale { nb = "Medlemmet kan logge inn igjen og tar en av plassene.", en = "The member can sign in again and takes one of the seats." }

        _ ->
            Locale.pick locale { nb = "Medlemmet må logge inn på nytt på alle enheter.", en = "The member has to sign in again on every device." }


memberDone : Locale -> String -> String
memberDone locale action =
    case action of
        "deactivate" ->
            Locale.pick locale { nb = "Medlemmet er deaktivert.", en = "The member is deactivated." }

        "reactivate" ->
            Locale.pick locale { nb = "Medlemmet er reaktivert.", en = "The member is reactivated." }

        _ ->
            sessionsRevoked locale


sessionsRevoked : Locale -> String
sessionsRevoked locale =
    Locale.pick locale { nb = "Øktene er avsluttet.", en = "The sessions are ended." }


roleChanged : Locale -> String -> String -> String
roleChanged locale name role =
    Locale.pick locale { nb = "Rollen til " ++ name ++ " er " ++ role ++ ".", en = name ++ " is now " ++ role ++ "." }


roleRestored : Locale -> String
roleRestored locale =
    Locale.pick locale { nb = "Forrige rolle er satt tilbake.", en = "The previous role is back." }


bulkAction : Locale -> String -> String
bulkAction locale action =
    case action of
        "deactivate" ->
            deactivate locale

        _ ->
            Locale.pick locale { nb = "Sett rolle", en = "Set role" }


bulkRoleLabel : Locale -> String
bulkRoleLabel locale =
    Locale.pick locale { nb = "Rolle for valgte medlemmer", en = "Role for the chosen members" }


bulkDone : Locale -> { changed : Int, total : Int, skipped : Int } -> String
bulkDone locale result =
    let
        base =
            Locale.pick locale
                { nb = String.fromInt result.changed ++ " av " ++ String.fromInt result.total ++ " medlemmer endret."
                , en = String.fromInt result.changed ++ " of " ++ String.fromInt result.total ++ " members changed."
                }
    in
    if result.skipped > 0 then
        base ++ " " ++ Locale.pick locale { nb = String.fromInt result.skipped ++ " hoppet over (siste eier eller deg selv).", en = String.fromInt result.skipped ++ " skipped (the last Owner or yourself)." }

    else
        base


exportCsv : Locale -> String
exportCsv locale =
    Locale.pick locale { nb = "Eksporter CSV", en = "Export CSV" }
