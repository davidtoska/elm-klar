module Copy.Delegates exposing
    ( actFor
    , actForHelp
    , add
    , added
    , choose
    , endConfirm
    , endHelp
    , endTitle
    , ended
    , help
    , inbox
    , inboxHelp
    , listLabel
    , myOwn
    , none
    , person
    , remove
    , stepDown
    , stepDownConfirm
    , stepDownHelp
    , stepDownTitle
    , title
    , whose
    )

{-| The texts of delegates (E5), in English and Norwegian.
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb l =
    Locale.pick l { en = en, nb = nb }


title : Locale -> String
title =
    t "Delegates" "Stedfortredere"


help : Locale -> String
help =
    t "A delegate sees all of your calendar, private events too, plans in it and answers your invitations. Everybody sees who did it for you."
        "En stedfortreder ser hele kalenderen din, også private hendelser, planlegger i den og svarer på invitasjonene dine. Alle ser hvem som gjorde det for deg."


person : Locale -> String
person =
    t "Person" "Person"


choose : Locale -> String
choose =
    t "Type a name" "Skriv et navn"


add : Locale -> String
add =
    t "Add delegate" "Legg til stedfortreder"


listLabel : Locale -> String
listLabel =
    t "Your delegates" "Dine stedfortredere"


none : Locale -> String
none =
    t "Nobody keeps your calendar for you." "Ingen passer på kalenderen din for deg."


remove : String -> Locale -> String
remove name =
    t ("Remove " ++ name) ("Fjern " ++ name)


endTitle : String -> Locale -> String
endTitle name =
    t ("Remove " ++ name ++ " as your delegate?") ("Fjerne " ++ name ++ " som stedfortreder?")


endHelp : String -> Locale -> String
endHelp name =
    t (name ++ " stops seeing your private events at once, and can no longer plan or answer for you. What is planned and answered already stays.")
        (name ++ " slutter å se de private hendelsene dine med en gang, og kan ikke lenger planlegge eller svare for deg. Det som alt er planlagt og besvart, står.")


endConfirm : Locale -> String
endConfirm =
    t "Remove" "Fjern"


added : String -> Locale -> String
added name =
    t (name ++ " is your delegate now.") (name ++ " er stedfortrederen din nå.")


ended : String -> Locale -> String
ended name =
    t ("The delegation with " ++ name ++ " has ended.") ("Avtalen med " ++ name ++ " er avsluttet.")


actFor : Locale -> String
actFor =
    t "You act for" "Du er stedfortreder for"


actForHelp : Locale -> String
actForHelp =
    t "Their calendars are on your list, and you answer their invitations from the invitations page."
        "Kalenderne deres er på listen din, og du svarer på invitasjonene deres fra invitasjonssiden."


stepDown : String -> Locale -> String
stepDown name =
    t ("Stop acting for " ++ name) ("Slutt som stedfortreder for " ++ name)


stepDownTitle : String -> Locale -> String
stepDownTitle name =
    t ("Stop acting for " ++ name ++ "?") ("Slutte som stedfortreder for " ++ name ++ "?")


stepDownHelp : String -> Locale -> String
stepDownHelp name =
    t ("You no longer plan or answer for " ++ name ++ ". Only " ++ name ++ " can name you again.")
        ("Du planlegger og svarer ikke lenger for " ++ name ++ ". Bare " ++ name ++ " kan velge deg igjen.")


stepDownConfirm : Locale -> String
stepDownConfirm =
    t "Stop" "Slutt"



-- THE INVITATIONS PAGE


whose : Locale -> String
whose =
    t "Whose invitations" "Hvem sine invitasjoner"


myOwn : Locale -> String
myOwn =
    t "My own" "Mine egne"


inbox : Locale -> String
inbox =
    t "Invitations" "Invitasjoner"


inboxHelp : String -> Locale -> String
inboxHelp name =
    t ("You answer for " ++ name ++ ", and the organiser sees that it was you.") ("Du svarer for " ++ name ++ ", og arrangøren ser at det var deg.")
