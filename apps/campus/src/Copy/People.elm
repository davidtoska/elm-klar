module Copy.People exposing
    ( absentTitle
    , actionText
    , addFirst
    , allYears
    , bulkApply
    , bulkDone
    , bulkFailed
    , bulkGroupLabel
    , bulkMessage
    , bulkMove
    , bulkSetActive
    , bulkSetLeave
    , bulkTitle
    , childCard
    , childrenIntro
    , dateOfBirth
    , email
    , enrolledOn
    , exportAll
    , fieldName
    , filterGroup
    , filterStatus
    , filterYear
    , groupLabel
    , history
    , leftOn
    , limitedNote
    , matchingNote
    , medicalMarker
    , medicalNote
    , myDay
    , myDayEmpty
    , name
    , noChildren
    , noMatch
    , noStudents
    , notes
    , number
    , overview
    , phone
    , portalIntro
    , postal
    , primaryGuardian
    , relationName
    , savedViewsLabel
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
import Plural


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


{-| What a guardian is to the student.
-}
relationName : Locale -> String -> String
relationName locale relation =
    case relation of
        "mother" ->
            Locale.pick locale { nb = "Mor", en = "Mother" }

        "father" ->
            Locale.pick locale { nb = "Far", en = "Father" }

        "guardian" ->
            Locale.pick locale { nb = "Foresatt", en = "Guardian" }

        _ ->
            Locale.pick locale { nb = "Annen", en = "Other" }


{-| Why a student page is short: a teacher does not have this student, another role never sees the rest.
-}
limitedNote : Locale -> String -> String
limitedNote locale role =
    if role == "teacher" then
        Locale.pick locale
            { nb = "Du underviser ikke denne eleven. Kontaktopplysninger, fravær og karakterer vises ikke."
            , en = "You do not teach this student. Contact details, attendance and grades are not shown."
            }

    else
        Locale.pick locale
            { nb = "Rollen din ser ikke kontaktopplysninger, fravær og karakterer."
            , en = "Your role does not see contact details, attendance and grades."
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


history : Locale -> String
history locale =
    Locale.pick locale { nb = "Historikk", en = "History" }


{-| The label of a field in the history of a record.
-}
fieldName : Locale -> String -> String
fieldName locale field =
    case field of
        "number" ->
            number locale

        "firstName" ->
            Locale.pick locale { nb = "Fornavn", en = "First name" }

        "lastName" ->
            Locale.pick locale { nb = "Etternavn", en = "Last name" }

        "dateOfBirth" ->
            dateOfBirth locale

        "yearLevel" ->
            yearLabel locale

        "groupId" ->
            groupLabel locale

        "status" ->
            filterStatus locale

        "enrolledOn" ->
            enrolledOn locale

        "leftOn" ->
            leftOn locale

        "email" ->
            email locale

        "phone" ->
            phone locale

        "address" ->
            Locale.pick locale { nb = "Adresse", en = "Address" }

        "postalCode" ->
            Locale.pick locale { nb = "Postnummer", en = "Postal code" }

        "city" ->
            Locale.pick locale { nb = "Sted", en = "City" }

        "notes" ->
            notes locale

        "medicalNote" ->
            medicalNote locale

        "language" ->
            Locale.pick locale { nb = "Språk", en = "Language" }

        other ->
            other


bulkMove : Locale -> String
bulkMove locale =
    Locale.pick locale { nb = "Flytt til klasse", en = "Move to group" }


bulkSetLeave : Locale -> String
bulkSetLeave locale =
    Locale.pick locale { nb = "Sett i permisjon", en = "Set on leave" }


bulkSetActive : Locale -> String
bulkSetActive locale =
    Locale.pick locale { nb = "Sett aktiv", en = "Set active" }


bulkGroupLabel : Locale -> String
bulkGroupLabel locale =
    Locale.pick locale { nb = "Klasse for flytting", en = "Group to move to" }


bulkApply : Locale -> String
bulkApply locale =
    Locale.pick locale { nb = "Utfør", en = "Apply" }


{-| The text of a bulk action, with the group's name when it is a move.
-}
actionText : Locale -> String -> String
actionText locale action =
    case action of
        "leave" ->
            bulkSetLeave locale

        "active" ->
            bulkSetActive locale

        group ->
            bulkMove locale ++ " " ++ group


bulkTitle : Locale -> Int -> String
bulkTitle locale n =
    Locale.pick locale
        { nb = "Endre ", en = "Change " }
        ++ Plural.count locale n { nb = ( "elev?", "elever?" ), en = ( "student?", "students?" ) }


bulkMessage : Locale -> String -> Int -> String
bulkMessage locale action n =
    action
        ++ ": "
        ++ Plural.count locale n { nb = ( "elev blir endret.", "elever blir endret." ), en = ( "student will be changed.", "students will be changed." ) }


matchingNote : Locale -> String -> String
matchingNote locale filter =
    Locale.pick locale { nb = "Alle som treffer: ", en = "Everyone matching: " }
        ++ (if String.isEmpty filter then
                Locale.pick locale { nb = "ingen filter", en = "no filter" }

            else
                filter
           )


bulkDone : Locale -> Int -> String
bulkDone locale n =
    Plural.count locale n { nb = ( "elev endret.", "elever endret." ), en = ( "student changed.", "students changed." ) }


bulkFailed : Locale -> String
bulkFailed locale =
    Locale.pick locale { nb = "Endringen ble ikke utført", en = "The change was not made" }


exportAll : Locale -> String
exportAll locale =
    Locale.pick locale { nb = "Eksporter alle (CSV)", en = "Export all matching (CSV)" }


savedViewsLabel : Locale -> String
savedViewsLabel locale =
    Locale.pick locale { nb = "Visninger", en = "Views" }


noMatch : Locale -> String
noMatch locale =
    Locale.pick locale { nb = "Ingen elever treffer", en = "No students match" }


noStudents : Locale -> String
noStudents locale =
    Locale.pick locale { nb = "Ingen elever ennå", en = "No students yet" }


addFirst : Locale -> String
addFirst locale =
    Locale.pick locale { nb = "Legg til den første eleven", en = "Add the first student" }
