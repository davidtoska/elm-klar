module Copy.Admin exposing
    ( activate
    , activateText
    , active
    , cancel
    , colEmail
    , colLastLogin
    , colName
    , colRole
    , colStatus
    , deactivate
    , deactivateText
    , edit
    , emailLabel
    , inactive
    , lastAdminReason
    , lockedAdmin
    , matrixLabel
    , nameLabel
    , neverSignedIn
    , newUser
    , passwordHint
    , passwordLabel
    , permissionName
    , profile
    , profileCurrent
    , profileNew
    , profileSaved
    , roleLabel
    , rolesChanged
    , rolesChangedText
    , rolesGiven
    , rolesIntro
    , rolesSaveFailed
    , rolesSaved
    , rolesTaken
    , rolesTitle
    , save
    , selfReason
    , unsaved
    , userConflict
    , usersIntro
    , usersTitle
    )

{-| The texts of the administration screens (S22): users, roles and the profile.
-}

import Klar.Locale as Locale exposing (Locale)


usersTitle : Locale -> String
usersTitle locale =
    Locale.pick locale { nb = "Brukere", en = "Users" }


rolesTitle : Locale -> String
rolesTitle locale =
    Locale.pick locale { nb = "Roller", en = "Roles" }


profile : Locale -> String
profile locale =
    Locale.pick locale { nb = "Profil", en = "Profile" }


usersIntro : Locale -> String
usersIntro locale =
    Locale.pick locale { nb = "Hvem som kan logge inn, og hva de gjør. Siste administrator og din egen konto kan ikke deaktiveres.", en = "Who can sign in and what they do. The last administrator and your own account cannot be deactivated." }


rolesIntro : Locale -> String
rolesIntro locale =
    Locale.pick locale { nb = "Hva hver rolle kan gjøre. En endring gjelder fra neste forespørsel. Administratoren beholder alt.", en = "What each role may do. A change takes effect on the next request. The administrator keeps everything." }


newUser : Locale -> String
newUser locale =
    Locale.pick locale { nb = "Ny bruker", en = "New user" }


edit : Locale -> String
edit locale =
    Locale.pick locale { nb = "Rediger", en = "Edit" }


save : Locale -> String
save locale =
    Locale.pick locale { nb = "Lagre", en = "Save" }


cancel : Locale -> String
cancel locale =
    Locale.pick locale { nb = "Avbryt", en = "Cancel" }


deactivate : Locale -> String
deactivate locale =
    Locale.pick locale { nb = "Deaktiver", en = "Deactivate" }


activate : Locale -> String
activate locale =
    Locale.pick locale { nb = "Aktiver", en = "Activate" }


deactivateText : Locale -> String -> String
deactivateText locale name =
    Locale.pick locale { nb = name ++ " kan ikke lenger logge inn.", en = name ++ " will no longer be able to sign in." }


activateText : Locale -> String -> String
activateText locale name =
    Locale.pick locale { nb = name ++ " kan logge inn igjen.", en = name ++ " can sign in again." }


selfReason : Locale -> String
selfReason locale =
    Locale.pick locale { nb = "ikke deg selv", en = "not yourself" }


lastAdminReason : Locale -> String
lastAdminReason locale =
    Locale.pick locale { nb = "siste administrator", en = "last administrator" }


colName : Locale -> String
colName locale =
    Locale.pick locale { nb = "Navn", en = "Name" }


colEmail : Locale -> String
colEmail locale =
    Locale.pick locale { nb = "E-post", en = "Email" }


colRole : Locale -> String
colRole locale =
    Locale.pick locale { nb = "Rolle", en = "Role" }


colStatus : Locale -> String
colStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


colLastLogin : Locale -> String
colLastLogin locale =
    Locale.pick locale { nb = "Sist innlogget", en = "Last sign-in" }


active : Locale -> String
active locale =
    Locale.pick locale { nb = "Aktiv", en = "Active" }


inactive : Locale -> String
inactive locale =
    Locale.pick locale { nb = "Inaktiv", en = "Inactive" }


neverSignedIn : Locale -> String
neverSignedIn locale =
    Locale.pick locale { nb = "Aldri", en = "Never" }


nameLabel : Locale -> String
nameLabel locale =
    Locale.pick locale { nb = "Navn", en = "Name" }


emailLabel : Locale -> String
emailLabel locale =
    Locale.pick locale { nb = "E-post", en = "Email" }


roleLabel : Locale -> String
roleLabel locale =
    Locale.pick locale { nb = "Rolle", en = "Role" }


passwordLabel : Locale -> String
passwordLabel locale =
    Locale.pick locale { nb = "Passord", en = "Password" }


{-| A new user must have a password; for one that exists an empty field changes nothing.
-}
passwordHint : Locale -> Bool -> String
passwordHint locale isNew =
    if isNew then
        Locale.pick locale { nb = "Minst 10 tegn.", en = "At least 10 characters." }

    else
        Locale.pick locale { nb = "Minst 10 tegn. La stå tomt for å beholde det gamle.", en = "At least 10 characters. Leave empty to keep the old one." }


matrixLabel : Locale -> String
matrixLabel locale =
    Locale.pick locale { nb = "Tillatelser per rolle", en = "Permissions by role" }


lockedAdmin : Locale -> String
lockedAdmin locale =
    Locale.pick locale { nb = "Administratoren har alltid alt", en = "The administrator always has everything" }


unsaved : Locale -> Int -> String
unsaved locale n =
    if n == 1 then
        Locale.pick locale { nb = "1 endring er ikke lagret", en = "1 change is not saved" }

    else
        Locale.pick locale { nb = String.fromInt n ++ " endringer er ikke lagret", en = String.fromInt n ++ " changes are not saved" }


rolesSaved : Locale -> String
rolesSaved locale =
    Locale.pick locale { nb = "Rollene er lagret.", en = "The roles are saved." }


rolesSaveFailed : Locale -> String
rolesSaveFailed locale =
    Locale.pick locale { nb = "Rollene ble ikke lagret.", en = "The roles were not saved." }


rolesChanged : Locale -> String
rolesChanged locale =
    Locale.pick locale { nb = "Noen andre har endret rollene", en = "Someone else changed the roles" }


{-| What to do after a save that was refused because the roles had changed. `unsaved`: the person's own
changes say something the roles do not say already.
-}
rolesChangedText : Locale -> Bool -> String
rolesChangedText locale stillUnsaved =
    if stillUnsaved then
        Locale.pick locale
            { nb = "Ingenting er lagret ennå. Endringene deres er lagt inn i tabellen, og dine står der fortsatt. Se over og lagre igjen."
            , en = "Nothing is saved yet. Their changes are now in the table, and yours are still there. Look them over and save again."
            }

    else
        Locale.pick locale
            { nb = "Endringene deres er lagt inn i tabellen, og du har ingen flere å lagre."
            , en = "Their changes are now in the table, and you have none left to save."
            }


rolesGiven : Locale -> { role : String, permission : String } -> String
rolesGiven locale r =
    Locale.pick locale { nb = r.role ++ " har fått " ++ r.permission, en = r.role ++ " was given " ++ r.permission }


rolesTaken : Locale -> { role : String, permission : String } -> String
rolesTaken locale r =
    Locale.pick locale { nb = r.role ++ " har mistet " ++ r.permission, en = r.role ++ " lost " ++ r.permission }


permissionName : Locale -> String -> String
permissionName _ key =
    key


profileCurrent : Locale -> String
profileCurrent locale =
    Locale.pick locale { nb = "Nåværende passord", en = "Current password" }


profileNew : Locale -> String
profileNew locale =
    Locale.pick locale { nb = "Nytt passord", en = "New password" }


profileSaved : Locale -> String
profileSaved locale =
    Locale.pick locale { nb = "Lagret.", en = "Saved." }


userConflict : Locale -> String
userConflict locale =
    Locale.pick locale { nb = "Noen andre endret denne brukeren først", en = "Someone else changed this user first" }
