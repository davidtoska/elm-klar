module Copy.People exposing
    ( absentTitle
    , allYears
    , childCard
    , childrenIntro
    , dateOfBirth
    , email
    , enrolledOn
    , filterGroup
    , filterStatus
    , filterYear
    , groupLabel
    , leftOn
    , limitedNote
    , medicalMarker
    , medicalNote
    , myDay
    , myDayEmpty
    , name
    , noChildren
    , notes
    , number
    , overview
    , phone
    , portalIntro
    , postal
    , primaryGuardian
    , search
    , startIntro
    , studentsIntro
    , studentsLabel
    , teacherSections
    , tileSections
    , tileSectionsFull
    , tileStudents
    , waitingForYou
    , waitingNothing
    , yearLabel
    , yearShort
    )

{-| The texts of the students, the start page and the guardian's home.
-}

import Klar.Locale as Locale exposing (Locale)


studentsIntro : Locale -> String
studentsIntro locale =
    Locale.pick locale
        { nb = "Alle elevene ved skolen. Søk, filtrer og åpne en elev."
        , en = "Every student at the school. Search, filter and open a student."
        }


studentsLabel : Locale -> String
studentsLabel locale =
    Locale.pick locale { nb = "Elevliste", en = "Student list" }


search : Locale -> String
search locale =
    Locale.pick locale { nb = "Søk etter navn eller elevnummer", en = "Search by name or student number" }


number : Locale -> String
number locale =
    Locale.pick locale { nb = "Elevnummer", en = "Student number" }


name : Locale -> String
name locale =
    Locale.pick locale { nb = "Navn", en = "Name" }


yearLabel : Locale -> String
yearLabel locale =
    Locale.pick locale { nb = "Årstrinn", en = "Year" }


yearShort : Locale -> Int -> String
yearShort locale year =
    Locale.pick locale { nb = String.fromInt year ++ ". trinn", en = "Year " ++ String.fromInt year }


groupLabel : Locale -> String
groupLabel locale =
    Locale.pick locale { nb = "Klasse", en = "Group" }


filterYear : Locale -> String
filterYear locale =
    Locale.pick locale { nb = "Årstrinn", en = "Year level" }


filterGroup : Locale -> String
filterGroup locale =
    Locale.pick locale { nb = "Klasse", en = "Homeroom group" }


filterStatus : Locale -> String
filterStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


allYears : Locale -> String
allYears locale =
    Locale.pick locale { nb = "Alle", en = "All" }



-- THE STUDENT


overview : Locale -> String
overview locale =
    Locale.pick locale { nb = "Oversikt", en = "Overview" }


email : Locale -> String
email locale =
    Locale.pick locale { nb = "E-post", en = "Email" }


phone : Locale -> String
phone locale =
    Locale.pick locale { nb = "Telefon", en = "Phone" }


dateOfBirth : Locale -> String
dateOfBirth locale =
    Locale.pick locale { nb = "Fødselsdato", en = "Date of birth" }


enrolledOn : Locale -> String
enrolledOn locale =
    Locale.pick locale { nb = "Startet", en = "Enrolled on" }


leftOn : Locale -> String
leftOn locale =
    Locale.pick locale { nb = "Sluttet", en = "Left on" }


postal : Locale -> String
postal locale =
    Locale.pick locale { nb = "Adresse", en = "Address" }


notes : Locale -> String
notes locale =
    Locale.pick locale { nb = "Merknader", en = "Notes" }


medicalNote : Locale -> String
medicalNote locale =
    Locale.pick locale { nb = "Medisinsk merknad", en = "Medical note" }


medicalMarker : Locale -> String
medicalMarker locale =
    Locale.pick locale { nb = "Medisinsk merknad", en = "Medical note" }


primaryGuardian : Locale -> String
primaryGuardian locale =
    Locale.pick locale { nb = "Hovedkontakt", en = "Primary contact" }


limitedNote : Locale -> String
limitedNote locale =
    Locale.pick locale
        { nb = "Du underviser ikke denne eleven. Kontaktopplysninger og merknader vises ikke."
        , en = "You do not teach this student. Contact details and notes are not shown."
        }



-- START


startIntro : Locale -> String -> String
startIntro locale day =
    Locale.pick locale { nb = "I dag er det " ++ day ++ ".", en = "Today is " ++ day ++ "." }


tileStudents : Locale -> String
tileStudents locale =
    Locale.pick locale { nb = "Elever", en = "Students enrolled" }


tileSections : Locale -> String
tileSections locale =
    Locale.pick locale { nb = "Undervisningsgrupper denne terminen", en = "Sections this term" }


tileSectionsFull : Locale -> String
tileSectionsFull locale =
    Locale.pick locale { nb = "Fulle grupper", en = "Sections full" }


waitingForYou : Locale -> String
waitingForYou locale =
    Locale.pick locale { nb = "Venter på deg", en = "Waiting for you" }


waitingNothing : Locale -> String
waitingNothing locale =
    Locale.pick locale { nb = "Ingenting venter på deg ennå.", en = "Nothing is waiting for you yet." }


teacherSections : Locale -> String
teacherSections locale =
    Locale.pick locale { nb = "Dine undervisningsgrupper", en = "Your sections" }


myDay : Locale -> String
myDay locale =
    Locale.pick locale { nb = "Min dag", en = "My day" }


myDayEmpty : Locale -> String
myDayEmpty locale =
    Locale.pick locale { nb = "Du har ingen undervisningsgrupper denne terminen.", en = "You have no sections this term." }


absentTitle : Locale -> String
absentTitle locale =
    Locale.pick locale { nb = "Fravær", en = "Absence" }



-- PORTAL


portalIntro : Locale -> String
portalIntro locale =
    Locale.pick locale
        { nb = "Barna dine ved Solbakken International School."
        , en = "Your children at Solbakken International School."
        }


childrenIntro : Locale -> String
childrenIntro locale =
    Locale.pick locale { nb = "Dine barn", en = "Your children" }


noChildren : Locale -> String
noChildren locale =
    Locale.pick locale
        { nb = "Ingen barn er knyttet til kontoen din med portaltilgang."
        , en = "No children are linked to your account with portal access."
        }


childCard : Locale -> Int -> String -> String
childCard locale year group =
    yearShort locale year ++ ", " ++ Locale.pick locale { nb = "klasse ", en = "group " } ++ group
