module Copy.Admin exposing
    ( account
    , accountCreated
    , accountLost
    , active
    , cancel
    , compareLabel
    , createAccount
    , discard
    , edit
    , editAccount
    , email
    , emailHint
    , employee
    , inactive
    , lastSignIn
    , lockedAdmin
    , matrixLabel
    , never
    , noPreview
    , nothingToCompare
    , onlyDifferences
    , passwordReset
    , pickEmployee
    , previewHelp
    , previewTitle
    , reload
    , resetConfirm
    , resetConsequences
    , resetLost
    , resetPassword
    , resetTitle
    , restricted
    , role
    , roleTitle
    , roles
    , save
    , saveFailed
    , saved
    , searchAccounts
    , searchEmployee
    , status
    , unsaved
    , usersLabel
    , usersTitle
    )

{-| The texts of the Users and Roles screens, one function per text, Norwegian first.
-}

import Klar.Locale as Locale exposing (Locale)


pick : String -> String -> Locale -> String
pick nb en locale =
    Locale.pick locale { nb = nb, en = en }


usersTitle : Locale -> String
usersTitle =
    pick "Brukere" "Users"


usersLabel : Locale -> String
usersLabel =
    pick "Brukerkontoer" "User accounts"


roleTitle : Locale -> String
roleTitle =
    pick "Roller og tillatelser" "Roles and permissions"


roles : Locale -> String
roles =
    pick "Roller" "Roles"


matrixLabel : Locale -> String
matrixLabel =
    pick "Tillatelser per rolle" "Permissions by role"


account : Locale -> String
account =
    pick "Konto" "Account"


employee : Locale -> String
employee =
    pick "Ansatt" "Employee"


email : Locale -> String
email =
    pick "E-post" "Email"


emailHint : Locale -> String
emailHint =
    pick "Tom: arbeids-e-posten til den ansatte." "Empty: the employee's work email."


role : Locale -> String
role =
    pick "Rolle" "Role"


status : Locale -> String
status =
    pick "Status" "Status"


active : Locale -> String
active =
    pick "Aktiv" "Active"


inactive : Locale -> String
inactive =
    pick "Deaktivert" "Deactivated"


lastSignIn : Locale -> String
lastSignIn =
    pick "Sist innlogget" "Last sign-in"


never : Locale -> String
never =
    pick "Aldri" "Never"


createAccount : Locale -> String
createAccount =
    pick "Opprett konto" "Create account"


editAccount : Locale -> String
editAccount =
    pick "Endre konto" "Change account"


edit : Locale -> String
edit =
    pick "Endre" "Change"


cancel : Locale -> String
cancel =
    pick "Avbryt" "Cancel"


save : Locale -> String
save =
    pick "Lagre" "Save"


discard : Locale -> String
discard =
    pick "Forkast" "Discard"


reload : Locale -> String
reload =
    pick "Last på nytt" "Reload"


searchAccounts : Locale -> String
searchAccounts =
    pick "Søk i navn, e-post og nummer" "Search name, email and number"


searchEmployee : Locale -> String
searchEmployee =
    pick "Søk etter ansatt uten konto" "Search an employee without an account"


accountCreated : String -> String -> Locale -> String
accountCreated name password =
    pick ("Kontoen til " ++ name ++ " er opprettet. " ++ onceNb password)
        ("The account of " ++ name ++ " is created. " ++ onceEn password)


{-| The answer with the password was lost, and nobody can see it again.
-}
accountLost : Locale -> String
accountLost =
    pick "Kontoen ble opprettet første gang du trykket, men svaret med engangspassordet kom ikke fram. Lag et nytt med nøkkelen på raden til kontoen."
        "The account was created the first time you pressed, but the answer with its one-time password was lost. Make a new one with the key in the row of the account."


resetLost : Locale -> String
resetLost =
    pick "Et nytt passord ble laget første gang du trykket, men svaret som viste det, kom ikke fram. Trykk en gang til for å lage et nytt."
        "A new password was made the first time you pressed, but the answer that showed it was lost. Press once more to make another."


passwordReset : String -> String -> Locale -> String
passwordReset name password =
    pick (name ++ " har fått et nytt passord. " ++ onceNb password)
        (name ++ " has a new password. " ++ onceEn password)


onceNb : String -> String
onceNb password =
    "Personen velger sitt eget passord ved første innlogging. Engangspassord (vises bare nå): " ++ password


onceEn : String -> String
onceEn password =
    "The person chooses their own password at the first sign-in. One-time password (shown only now): " ++ password


resetPassword : String -> Locale -> String
resetPassword name =
    pick ("Nytt engangspassord til " ++ name) ("New one-time password for " ++ name)


resetTitle : Locale -> String
resetTitle =
    pick "Lage et nytt engangspassord?" "Make a new one-time password?"


resetConsequences : String -> Locale -> List String
resetConsequences name locale =
    [ pick (name ++ " blir logget ut overalt, og passordet i bruk slutter å virke.") (name ++ " is signed out everywhere, and the password in use stops working.") locale
    , pick "Du ser engangspassordet én gang og gir det videre." "You see the one-time password once and pass it on." locale
    ]


resetConfirm : Locale -> String
resetConfirm =
    pick "Lag engangspassord" "Make a one-time password"


saved : Locale -> String
saved =
    pick "Tillatelsene er lagret." "The permissions are saved."


saveFailed : Locale -> String
saveFailed =
    pick "Tillatelsene ble ikke lagret. Cellene beholder endringene dine." "The permissions were not saved. The cells keep your changes."


unsaved : Int -> Locale -> String
unsaved n =
    if n == 1 then
        pick "1 ulagret endring" "1 unsaved change"

    else
        pick (String.fromInt n ++ " ulagrede endringer") (String.fromInt n ++ " unsaved changes")


lockedAdmin : Locale -> String
lockedAdmin =
    pick "Administratoren har alltid alle tillatelser" "The administrator always has every permission"


previewTitle : Locale -> String
previewTitle =
    pick "Forhåndsvis tilgang" "Preview access"


previewHelp : Locale -> String
previewHelp =
    pick "Velg en ansatt og se hva hver rolle ville sett. Ulagrede celler i matrisen er med." "Pick an employee and see what each role would see. Unsaved cells of the matrix count."


pickEmployee : Locale -> String
pickEmployee =
    pick "Ansatt" "Employee"


noPreview : Locale -> String
noPreview =
    pick "Velg en ansatt for å se hva hver rolle ville sett." "Pick an employee to see what each role would see."


compareLabel : Locale -> String
compareLabel =
    pick "Tilgang per rolle for den valgte ansatte" "Access by role for the chosen employee"


onlyDifferences : Locale -> String
onlyDifferences =
    pick "Bare forskjeller" "Show only differences"


nothingToCompare : Locale -> String
nothingToCompare =
    pick "Ingen kontoer å sammenligne" "No accounts to compare"


restricted : String -> Locale -> String
restricted permission =
    pick ("Begrenset: " ++ permission) ("Restricted: " ++ permission)
