module Copy.Members exposing
    ( actionLabel
    , actionMessage
    , actionQuestion
    , bulkAction
    , bulkDeactivateQuestion
    , bulkDone
    , bulkRoleLabel
    , deactivate
    , exportCsv
    , factEmail
    , factName
    , factRole
    , memberDone
    , noSessions
    , ownRole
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

import Copy.Count exposing (counted)
import Klar.Format as Format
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


{-| Under the role of the person who is signed in: the server refuses that change.
-}
ownRole : Locale -> String
ownRole locale =
    Locale.pick locale { nb = "Du kan ikke endre din egen rolle. Be en annen med tilgang om det.", en = "You cannot change your own role. Ask someone else who may." }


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


bulkDeactivateQuestion : Locale -> Int -> { question : String, message : String, consequences : List String, confirm : String }
bulkDeactivateQuestion locale count =
    let
        members =
            Locale.pick locale { nb = counted locale count "medlem" "medlemmer", en = counted locale count "member" "members" }
    in
    { question = Locale.pick locale { nb = "Deaktivere " ++ members ++ "?", en = "Deactivate " ++ members ++ "?" }
    , message =
        Locale.pick locale
            { nb = Format.plural locale count { one = "Medlemmet logges ut", other = "Medlemmene logges ut" } ++ " og kan ikke logge inn før de reaktiveres, hver på sin medlemsside."
            , en = Format.plural locale count { one = "The member is signed out", other = "The members are signed out" } ++ " and cannot sign in until reactivated, each on their own page."
            }
    , consequences = [ Locale.pick locale { nb = "Den siste eieren og du selv hoppes over.", en = "The last Owner and yourself are skipped." } ]
    , confirm = deactivate locale
    }


bulkDone : Locale -> { changed : Int, total : Int, skipped : Int } -> String
bulkDone locale result =
    let
        base =
            Locale.pick locale
                { nb = Format.int locale result.changed ++ " av " ++ Format.int locale result.total ++ " medlemmer endret."
                , en = Format.int locale result.changed ++ " of " ++ Format.int locale result.total ++ " members changed."
                }
    in
    if result.skipped > 0 then
        base ++ " " ++ Locale.pick locale { nb = Format.int locale result.skipped ++ " hoppet over (siste eier eller deg selv).", en = Format.int locale result.skipped ++ " skipped (the last Owner or yourself)." }

    else
        base


exportCsv : Locale -> String
exportCsv locale =
    Locale.pick locale { nb = "Eksporter CSV", en = "Export CSV" }
