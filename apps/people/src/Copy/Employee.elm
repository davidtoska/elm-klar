module Copy.Employee exposing
    ( activity
    , addContact
    , bankAccount
    , bankHint
    , cancelEdit
    , chainLabel
    , conflictLead
    , conflictTitle
    , contactItem
    , contacts
    , contactsHint
    , currentJob
    , datedFacts
    , directReports
    , editPersonal
    , groupName
    , jobAndPay
    , jobHistory
    , nationalId
    , noContacts
    , noReports
    , noScheduled
    , noViews
    , overview
    , payHistory
    , permissionName
    , privatePhone
    , recordFrom
    , recordReason
    , recordState
    , relation
    , restricted
    , restrictedNeeds
    , savedDetails
    , scheduledChanges
    , sectionBank
    , sectionContact
    , sectionHome
    , showInDirectory
    , todayFacts
    , trail
    , whoHasSeen
    , whoHasSeenHint
    )

{-| The texts of the employee record and the edit form, English and Norwegian. One
function per text, the locale last.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


overview : Locale -> String
overview l =
    pick l "Oversikt" "Overview"


jobAndPay : Locale -> String
jobAndPay l =
    pick l "Stilling og lønn" "Job and pay"


activity : Locale -> String
activity l =
    pick l "Aktivitet" "Activity"


chainLabel : Locale -> String
chainLabel l =
    pick l "Lederlinje" "Manager chain"


todayFacts : Locale -> String
todayFacts l =
    pick l "Som i dag" "As today"


datedFacts : Locale -> String
datedFacts l =
    pick l "Daterte endringer" "Dated changes"


restricted : Locale -> String
restricted l =
    pick l "Begrenset" "Restricted"


restrictedNeeds : String -> Locale -> String
restrictedNeeds permission l =
    pick l ("Krever: " ++ permission) ("Needs: " ++ permission)


{-| The name of a permission as a person reads it.
-}
permissionName : String -> Locale -> String
permissionName permission l =
    case permission of
        "personal.viewAll" ->
            pick l "Personopplysninger: se alle" "Personal details: view all"

        "personal.viewTeam" ->
            pick l "Personopplysninger: se eget team" "Personal details: view team"

        "employment.viewAll" ->
            pick l "Ansettelse: se alle" "Employment: view all"

        "compensation.viewTeam" ->
            pick l "Lønn: se eget team" "Pay: view team"

        "compensation.viewAll" ->
            pick l "Lønn: se alle" "Pay: view all"

        other ->
            other


groupName : String -> Locale -> String
groupName group l =
    case group of
        "personal" ->
            pick l "Personopplysninger" "Personal details"

        "employment" ->
            pick l "Ansettelse" "Employment"

        "compensation" ->
            pick l "Lønn" "Pay"

        other ->
            other


scheduledChanges : Locale -> String
scheduledChanges l =
    pick l "Planlagte endringer" "Scheduled changes"


noScheduled : Locale -> String
noScheduled l =
    pick l "Ingen planlagte endringer." "No changes are scheduled."


directReports : Locale -> String
directReports l =
    pick l "Direkte rapporter" "Direct reports"


noReports : Locale -> String
noReports l =
    pick l "Ingen direkte rapporter." "No direct reports."


showInDirectory : Locale -> String
showInDirectory l =
    pick l "Vis i katalogen" "Show in the Directory"


currentJob : Locale -> String
currentJob l =
    pick l "Gjeldende stilling" "Current job"


jobHistory : Locale -> String
jobHistory l =
    pick l "Stillingshistorikk" "Job records"


payHistory : Locale -> String
payHistory l =
    pick l "Lønnshistorikk" "Pay records"


recordFrom : Locale -> String
recordFrom l =
    pick l "Fra" "From"


recordReason : Locale -> String
recordReason l =
    pick l "Årsak" "Reason"


recordState : String -> Locale -> String
recordState state l =
    case state of
        "scheduled" ->
            pick l "Planlagt" "Scheduled"

        "current" ->
            pick l "Gjeldende" "Current"

        "cancelled" ->
            pick l "Kansellert" "Cancelled"

        _ ->
            pick l "Tidligere" "Past"


trail : Locale -> String
trail l =
    pick l "Historikk" "Trail"


whoHasSeen : Locale -> String
whoHasSeen l =
    pick l "Hvem har sett mine data" "Who has seen my data"


whoHasSeenHint : Locale -> String
whoHasSeenHint l =
    pick l "Hver lesing av lønnen din av en annen person, én linje per dag." "Each read of your pay by another person, one line per day."


noViews : Locale -> String
noViews l =
    pick l "Ingen andre har sett lønnen din." "Nobody else has read your pay."


editPersonal : Locale -> String
editPersonal l =
    pick l "Rediger personopplysninger" "Edit personal details"


sectionContact : Locale -> String
sectionContact l =
    pick l "Navn og kontakt" "Name and contact"


sectionHome : Locale -> String
sectionHome l =
    pick l "Hjemmeadresse" "Home address"


contacts : Locale -> String
contacts l =
    pick l "Pårørende" "Emergency contacts"


contactsHint : Locale -> String
contactsHint l =
    pick l "Opptil tre personer vi kan ringe i en nødsituasjon." "Up to three people we can call in an emergency."


contactItem : String
contactItem =
    "Contact"


addContact : Locale -> String
addContact l =
    pick l "Legg til pårørende" "Add contact"


noContacts : Locale -> String
noContacts l =
    pick l "Ingen pårørende registrert." "No emergency contacts."


relation : Locale -> String
relation l =
    pick l "Relasjon" "Relation"


sectionBank : Locale -> String
sectionBank l =
    pick l "Bank og identitet" "Bank and identity"


bankAccount : Locale -> String
bankAccount l =
    pick l "Bankkonto" "Bank account"


bankHint : Locale -> String
bankHint l =
    pick l "Lønnen utbetales til denne kontoen." "Pay is paid into this account."


nationalId : Locale -> String
nationalId l =
    pick l "Fødselsnummer" "National id"


privatePhone : Locale -> String
privatePhone l =
    pick l "Privat telefon" "Private phone"


conflictTitle : Locale -> String
conflictTitle l =
    pick l "Noen andre endret denne personen" "Someone else changed this employee"


conflictLead : Locale -> String
conflictLead l =
    pick l "Velg verdien som skal gjelde der dere begge har endret noe, og lagre den sammenslåtte versjonen." "Choose the value to keep where you both changed something, then save the merged version."


savedDetails : Locale -> String
savedDetails l =
    pick l "Personopplysningene er lagret." "The personal details are saved."


cancelEdit : Locale -> String
cancelEdit l =
    pick l "Avbryt" "Cancel"
