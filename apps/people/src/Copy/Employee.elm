module Copy.Employee exposing
    ( actions
    , activity
    , addContact
    , bankAccount
    , bankHint
    , cancelAndContinue
    , cancelChangeFrom
    , cancelEdit
    , chainLabel
    , changeJobPay
    , chooseKindToSee
    , conflictLead
    , conflictTitle
    , contactItem
    , contacts
    , contactsHint
    , currentJob
    , datedFacts
    , directReports
    , editPersonal
    , endEmployment
    , groupName
    , historyCompare
    , jobAndPay
    , jobChangeScheduled
    , jobHistory
    , jobSection
    , lastDaySet
    , level
    , nationalId
    , noContacts
    , noReports
    , noScheduled
    , noViews
    , none
    , noteSection
    , overview
    , payChangeScheduled
    , payChangeShort
    , payHistory
    , paySection
    , paySectionHint
    , permissionName
    , privatePhone
    , recordFrom
    , recordReason
    , recordState
    , relation
    , restricted
    , restrictedNeeds
    , savedDetails
    , scheduledCancelled
    , scheduledChanges
    , sectionBank
    , sectionContact
    , sectionHome
    , showInDirectory
    , theChange
    , theChangeHint
    , todayFacts
    , trail
    , whatWillChange
    , whoHasSeen
    , whoHasSeenHint
    , willBeCancelled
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
    pick l "Direkte medarbeidere" "Direct reports"


noReports : Locale -> String
noReports l =
    pick l "Ingen direkte medarbeidere." "No direct reports."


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
            pick l "Avlyst" "Cancelled"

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


contactItem : Locale -> String
contactItem l =
    pick l "Pårørende" "Contact"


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
    pick l "Lønnen utbetales til denne kontoen. Endrer du din egen konto, må Lønn godkjenne den før den tas i bruk." "Pay is paid into this account. When you change your own account, Payroll approves it before it is used."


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


actions : Locale -> String
actions l =
    pick l "Handlinger" "Actions"


changeJobPay : Locale -> String
changeJobPay l =
    pick l "Endre stilling eller lønn" "Change job or pay"


historyCompare : Locale -> String
historyCompare l =
    pick l "Historikk og sammenligning" "History and compare"


endEmployment : Locale -> String
endEmployment l =
    pick l "Avslutt ansettelsen" "End employment"


lastDaySet : Locale -> String
lastDaySet l =
    pick l "Siste arbeidsdag er satt." "The last day is set."


scheduledCancelled : Locale -> String
scheduledCancelled l =
    pick l "Den planlagte endringen er avbrutt." "The scheduled change is cancelled."


cancelChangeFrom : String -> Locale -> String
cancelChangeFrom from l =
    pick l ("Avbryt endringen fra " ++ from) ("Cancel the change from " ++ from)


cancelAndContinue : Locale -> String
cancelAndContinue l =
    pick l "Avbryt den og fortsett" "Cancel it and continue"


jobChangeScheduled : String -> String -> Locale -> String
jobChangeScheduled from title l =
    pick l
        ("En stillingsendring er planlagt fra " ++ from ++ ": " ++ title ++ ". En ny endring må vente.")
        ("A job change is already scheduled from " ++ from ++ ": " ++ title ++ ". A new change has to wait.")


payChangeScheduled : String -> Locale -> String
payChangeScheduled from l =
    pick l
        ("En lønnsendring er planlagt fra " ++ from ++ ". En ny endring må vente.")
        ("A pay change is already scheduled from " ++ from ++ ". A new change has to wait.")


level : Locale -> String
level l =
    pick l "Nivå" "Level"


theChange : Locale -> String
theChange l =
    pick l "Endringen" "The change"


theChangeHint : Locale -> String
theChangeHint l =
    pick l "Velg type og dato. Bare feltene for typen vises." "Choose the kind and the date. Only the fields of that kind are shown."


jobSection : Locale -> String
jobSection l =
    pick l "Stilling" "Job"


paySection : Locale -> String
paySection l =
    pick l "Lønn" "Pay"


paySectionHint : Locale -> String
paySectionHint l =
    pick l "Årslønn ved 100 % stilling, i hele enheter av valutaen." "Annual salary at 100 % FTE, in whole units of the currency."


noteSection : Locale -> String
noteSection l =
    pick l "Merknad" "Note"


whatWillChange : Locale -> String
whatWillChange l =
    pick l "Dette endres" "What will change"


chooseKindToSee : Locale -> String
chooseKindToSee l =
    pick l "Velg en type for å se endringen." "Choose a kind to see the change."


payChangeShort : Locale -> String
payChangeShort l =
    pick l "lønnsendring" "pay change"


willBeCancelled : Locale -> String
willBeCancelled l =
    pick l "Disse planlagte endringene avbrytes:" "These scheduled changes will be cancelled:"


none : Locale -> String
none l =
    pick l "Ingen." "None."
