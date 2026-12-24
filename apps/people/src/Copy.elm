module Copy exposing (address, allStatuses, appName, back, birthDate, bonus, cancel, cancelRequest, costCenter, currency, dashboardCompany, dashboardTeam, days, daysPending, daysRemaining, daysUsed, decisionComment, demoHint, demoUsers, densityComfortable, densityCompact, densityNormal, departmentHead, departmentName, dueOn, editEmployee, email, emergencyName, emergencyPhone, emergencyRelation, employmentType, endBeforeStart, entitlement, firstDay, firstName, formCompensationHint, formEmergencyHint, formJobHint, formPersonalHint, headcount, hidden, hiddenReason, hired, historyBy, historyField, historyNew, historyOld, historyWhen, jobTitle, lastDay, lastName, leaveCancelled, leaveKind, leaveRequested, leaveYear, loading, location, manager, membersCount, membersTitle, myRequests, name, navDashboard, navDirectory, navLeave, navReviews, navSettings, newEmployee, newLeave, newReview, noEmployees, noEmployeesHint, noHistory, noLeave, noLeaveHint, noMembers, noOnboarding, noReviews, noSubDepartments, notFoundHint, notFoundTitle, number, onLeaveToday, onboardingOpen, onboardingProgress, openReviews, password, pendingApprovals, periodHint, phone, rating, reason, reasonHint, reloadCurrent, retry, reviewCreated, reviewEmployee, reviewPeriod, reviewReviewer, reviewSubmitted, reviewsAll, reviewsMine, reviewsScope, reviewsTeam, salary, save, saveDraft, saved, search, searchEmployees, sectionCompensation, sectionDepartment, sectionEmergency, sectionHistory, sectionJob, sectionOnboarding, sectionPersonal, sendRequest, sessionExpired, settingsDensity, settingsLanguage, settingsSaveFailed, settingsSaved, settingsTheme, showingRange, signInLabel, signInLead, signInTitle, signOutLabel, signedInAs, skipHint, status, subDepartments, submitReviewLabel, summary, themeDark, themeLight, themeSystem, useUser, versionConflict)

{-| All texts of the application, English and Norwegian. One function per text, the
locale last, so that `t Copy.name` and `Copy.name lang` both read well; a missing
translation cannot compile and no constructor collides with a `Msg`.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


appName : Locale -> String
appName locale =
    "People"


navDashboard : Locale -> String
navDashboard locale =
    pick locale "Oversikt" "Home"


navDirectory : Locale -> String
navDirectory locale =
    pick locale "Ansatte" "Directory"


navSettings : Locale -> String
navSettings locale =
    pick locale "Innstillinger" "Settings"


signInTitle : Locale -> String
signInTitle locale =
    pick locale "Logg inn" "Sign in"


signInLead : Locale -> String
signInLead locale =
    pick locale "HR for hele selskapet: ansatte, fravær, vurderinger og opplæring." "HR for the whole company: people, leave, reviews and onboarding."


email : Locale -> String
email locale =
    pick locale "E-post" "Email"


password : Locale -> String
password locale =
    pick locale "Passord" "Password"


signInLabel : Locale -> String
signInLabel locale =
    pick locale "Logg inn" "Sign in"


signOutLabel : Locale -> String
signOutLabel locale =
    pick locale "Logg ut" "Sign out"


demoUsers : Locale -> String
demoUsers locale =
    pick locale "Demobrukere" "Demo users"


demoHint : Locale -> String
demoHint locale =
    pick locale "Alle personer og data er fiktive. Velg en rolle for å fylle inn skjemaet." "All people and data are fictional. Pick a role to fill in the form."


useUser : String -> Locale -> String
useUser a locale =
    pick locale ("Bruk " ++ a) ("Use " ++ a)


search : Locale -> String
search locale =
    pick locale "Søk" "Search"


searchEmployees : Locale -> String
searchEmployees locale =
    pick locale "Søk etter navn, e-post, nummer eller stilling" "Search by name, email, number or title"


name : Locale -> String
name locale =
    pick locale "Navn" "Name"


jobTitle : Locale -> String
jobTitle locale =
    pick locale "Stilling" "Job title"


departmentName : Locale -> String
departmentName locale =
    pick locale "Avdeling" "Department"


manager : Locale -> String
manager locale =
    pick locale "Leder" "Manager"


status : Locale -> String
status locale =
    pick locale "Status" "Status"


location : Locale -> String
location locale =
    pick locale "Sted" "Location"


hired : Locale -> String
hired locale =
    pick locale "Ansatt fra" "Hired"


phone : Locale -> String
phone locale =
    pick locale "Telefon" "Phone"


number : Locale -> String
number locale =
    pick locale "Nummer" "Number"


retry : Locale -> String
retry locale =
    pick locale "Prøv igjen" "Try again"


noEmployees : Locale -> String
noEmployees locale =
    pick locale "Ingen ansatte funnet" "No employees found"


noEmployeesHint : Locale -> String
noEmployeesHint locale =
    pick locale "Prøv et annet søk eller fjern filtre." "Try another search or clear the filters."


showingRange : Int -> Int -> Int -> Locale -> String
showingRange a b c locale =
    pick locale (String.fromInt a ++ "–" ++ String.fromInt b ++ " av " ++ String.fromInt c) (String.fromInt a ++ "–" ++ String.fromInt b ++ " of " ++ String.fromInt c)


back : Locale -> String
back locale =
    pick locale "Tilbake" "Back"


sectionPersonal : Locale -> String
sectionPersonal locale =
    pick locale "Personlig" "Personal"


sectionJob : Locale -> String
sectionJob locale =
    pick locale "Stilling" "Job"


sectionCompensation : Locale -> String
sectionCompensation locale =
    pick locale "Lønn" "Compensation"


sectionEmergency : Locale -> String
sectionEmergency locale =
    pick locale "Nærmeste pårørende" "Emergency contact"


sectionHistory : Locale -> String
sectionHistory locale =
    pick locale "Endringshistorikk" "Change history"


birthDate : Locale -> String
birthDate locale =
    pick locale "Fødselsdato" "Date of birth"


address : Locale -> String
address locale =
    pick locale "Adresse" "Address"


employmentType : Locale -> String
employmentType locale =
    pick locale "Ansettelsesform" "Employment type"


salary : Locale -> String
salary locale =
    pick locale "Årslønn" "Annual salary"


bonus : Locale -> String
bonus locale =
    pick locale "Bonus" "Bonus"


emergencyName : Locale -> String
emergencyName locale =
    pick locale "Navn" "Name"


emergencyPhone : Locale -> String
emergencyPhone locale =
    pick locale "Telefon" "Phone"


emergencyRelation : Locale -> String
emergencyRelation locale =
    pick locale "Relasjon" "Relation"


hidden : Locale -> String
hidden locale =
    pick locale "Skjult" "Hidden"


hiddenReason : Locale -> String
hiddenReason locale =
    pick locale "Du har ikke tilgang til denne delen av ansattkortet." "You do not have access to this section of the record."


historyField : Locale -> String
historyField locale =
    pick locale "Felt" "Field"


historyOld : Locale -> String
historyOld locale =
    pick locale "Før" "Before"


historyNew : Locale -> String
historyNew locale =
    pick locale "Etter" "After"


historyBy : Locale -> String
historyBy locale =
    pick locale "Av" "By"


historyWhen : Locale -> String
historyWhen locale =
    pick locale "Tidspunkt" "When"


noHistory : Locale -> String
noHistory locale =
    pick locale "Ingen endringer registrert." "No changes recorded."


headcount : Locale -> String
headcount locale =
    pick locale "Ansatte" "Headcount"


onLeaveToday : Locale -> String
onLeaveToday locale =
    pick locale "Borte i dag" "Away today"


pendingApprovals : Locale -> String
pendingApprovals locale =
    pick locale "Ventende fraværssøknader" "Pending leave requests"


openReviews : Locale -> String
openReviews locale =
    pick locale "Åpne vurderinger" "Open reviews"


onboardingOpen : Locale -> String
onboardingOpen locale =
    pick locale "Under opplæring" "In onboarding"


dashboardTeam : Locale -> String
dashboardTeam locale =
    pick locale "Tall for ditt team" "Figures for your team"


dashboardCompany : Locale -> String
dashboardCompany locale =
    pick locale "Tall for hele selskapet" "Figures for the whole company"


settingsLanguage : Locale -> String
settingsLanguage locale =
    pick locale "Språk" "Language"


settingsTheme : Locale -> String
settingsTheme locale =
    pick locale "Utseende" "Appearance"


settingsDensity : Locale -> String
settingsDensity locale =
    pick locale "Tetthet" "Density"


themeLight : Locale -> String
themeLight locale =
    pick locale "Lyst" "Light"


themeDark : Locale -> String
themeDark locale =
    pick locale "Mørkt" "Dark"


themeSystem : Locale -> String
themeSystem locale =
    pick locale "Følg systemet" "Follow the system"


densityComfortable : Locale -> String
densityComfortable locale =
    pick locale "Luftig" "Comfortable"


densityNormal : Locale -> String
densityNormal locale =
    pick locale "Normal" "Normal"


densityCompact : Locale -> String
densityCompact locale =
    pick locale "Kompakt" "Compact"


settingsSaved : Locale -> String
settingsSaved locale =
    pick locale "Innstillingene er lagret." "Your settings were saved."


settingsSaveFailed : Locale -> String
settingsSaveFailed locale =
    pick locale "Innstillingene ble ikke lagret på serveren. De gjelder til du laster siden på nytt." "Your settings could not be saved on the server. They apply until you reload."


signedInAs : String -> Locale -> String
signedInAs a locale =
    pick locale ("Innlogget som " ++ a) ("Signed in as " ++ a)


sessionExpired : Locale -> String
sessionExpired locale =
    pick locale "Økten din er utløpt. Logg inn igjen." "Your session has expired. Sign in again."


notFoundTitle : Locale -> String
notFoundTitle locale =
    pick locale "Siden finnes ikke" "Page not found"


notFoundHint : Locale -> String
notFoundHint locale =
    pick locale "Adressen peker ikke til noen side i People." "This address does not point to a page in People."


allStatuses : Locale -> String
allStatuses locale =
    pick locale "Alle" "All"


loading : Locale -> String
loading locale =
    pick locale "Laster" "Loading"


skipHint : Locale -> String
skipHint locale =
    pick locale "Hopp til innholdet" "Skip to content"


navLeave : Locale -> String
navLeave locale =
    pick locale "Fravær" "Leave"


navReviews : Locale -> String
navReviews locale =
    pick locale "Vurderinger" "Reviews"


editEmployee : Locale -> String
editEmployee locale =
    pick locale "Rediger" "Edit"


newEmployee : Locale -> String
newEmployee locale =
    pick locale "Ny ansatt" "New employee"


firstName : Locale -> String
firstName locale =
    pick locale "Fornavn" "First name"


lastName : Locale -> String
lastName locale =
    pick locale "Etternavn" "Last name"


currency : Locale -> String
currency locale =
    pick locale "Valuta" "Currency"


cancel : Locale -> String
cancel locale =
    pick locale "Avbryt" "Cancel"


save : Locale -> String
save locale =
    pick locale "Lagre" "Save"


saved : Locale -> String
saved locale =
    pick locale "Lagret." "Saved."


reloadCurrent : Locale -> String
reloadCurrent locale =
    pick locale "Hent gjeldende verdier" "Load current values"


versionConflict : Locale -> String
versionConflict locale =
    pick locale "Noen andre har endret denne ansatte. Hent gjeldende verdier og lagre på nytt. Endringene dine i skjemaet går tapt." "Someone else changed this employee. Load the current values and save again. Your edits in the form are lost."


formPersonalHint : Locale -> String
formPersonalHint locale =
    pick locale "Kontaktinformasjon og personopplysninger." "Contact details and personal data."


formJobHint : Locale -> String
formJobHint locale =
    pick locale "Stilling, avdeling og leder. Bare HR kan endre dette." "Position, department and manager. Only HR can change these."


formCompensationHint : Locale -> String
formCompensationHint locale =
    pick locale "Lønn og bonus. Bare HR kan endre dette." "Salary and bonus. Only HR can change these."


formEmergencyHint : Locale -> String
formEmergencyHint locale =
    pick locale "Hvem som skal kontaktes i en nødssituasjon." "Whom to contact in an emergency."


sectionOnboarding : Locale -> String
sectionOnboarding locale =
    pick locale "Opplæring" "Onboarding"


noOnboarding : Locale -> String
noOnboarding locale =
    pick locale "Ingen oppgaver i opplæringslisten." "No tasks in the onboarding checklist."


sectionDepartment : Locale -> String
sectionDepartment locale =
    pick locale "Avdeling" "Department"


departmentHead : Locale -> String
departmentHead locale =
    pick locale "Avdelingsleder" "Head of department"


costCenter : Locale -> String
costCenter locale =
    pick locale "Kostnadssted" "Cost center"


membersTitle : Locale -> String
membersTitle locale =
    pick locale "Medlemmer" "Members"


subDepartments : Locale -> String
subDepartments locale =
    pick locale "Underavdelinger" "Sub-departments"


noSubDepartments : Locale -> String
noSubDepartments locale =
    pick locale "Ingen underavdelinger." "No sub-departments."


noMembers : Locale -> String
noMembers locale =
    pick locale "Ingen ansatte i denne avdelingen." "No employees in this department."


leaveKind : Locale -> String
leaveKind locale =
    pick locale "Type fravær" "Kind of leave"


firstDay : Locale -> String
firstDay locale =
    pick locale "Første dag" "First day"


lastDay : Locale -> String
lastDay locale =
    pick locale "Siste dag" "Last day"


reason : Locale -> String
reason locale =
    pick locale "Begrunnelse" "Reason"


reasonHint : Locale -> String
reasonHint locale =
    pick locale "Påkrevd for ulønnet permisjon." "Required for unpaid leave."


endBeforeStart : Locale -> String
endBeforeStart locale =
    pick locale "Siste dag kan ikke være før første dag." "The last day cannot be before the first day."


leaveRequested : Locale -> String
leaveRequested locale =
    pick locale "Søknaden er sendt." "The request was sent."


leaveCancelled : Locale -> String
leaveCancelled locale =
    pick locale "Søknaden er trukket tilbake." "The request was cancelled."


myRequests : Locale -> String
myRequests locale =
    pick locale "Mine søknader" "My requests"


newLeave : Locale -> String
newLeave locale =
    pick locale "Ny fraværssøknad" "New leave request"


entitlement : Locale -> String
entitlement locale =
    pick locale "Opptjent" "Entitlement"


daysUsed : Locale -> String
daysUsed locale =
    pick locale "Brukt" "Used"


daysPending : Locale -> String
daysPending locale =
    pick locale "Til godkjenning" "Pending"


daysRemaining : Locale -> String
daysRemaining locale =
    pick locale "Igjen" "Remaining"


days : Locale -> String
days locale =
    pick locale "Dager" "Days"


decisionComment : Locale -> String
decisionComment locale =
    pick locale "Kommentar fra leder" "Manager comment"


cancelRequest : Locale -> String
cancelRequest locale =
    pick locale "Trekk tilbake" "Cancel request"


noLeave : Locale -> String
noLeave locale =
    pick locale "Ingen søknader ennå." "No requests yet."


noLeaveHint : Locale -> String
noLeaveHint locale =
    pick locale "Send en søknad i skjemaet." "Send a request with the form."


sendRequest : Locale -> String
sendRequest locale =
    pick locale "Send søknad" "Send request"


reviewEmployee : Locale -> String
reviewEmployee locale =
    pick locale "Ansatt" "Employee"


reviewReviewer : Locale -> String
reviewReviewer locale =
    pick locale "Vurdert av" "Reviewer"


reviewPeriod : Locale -> String
reviewPeriod locale =
    pick locale "Periode" "Period"


periodHint : Locale -> String
periodHint locale =
    pick locale "For eksempel 2026-H2." "For example 2026-H2."


rating : Locale -> String
rating locale =
    pick locale "Vurdering (1 til 5)" "Rating (1 to 5)"


summary : Locale -> String
summary locale =
    pick locale "Oppsummering" "Summary"


reviewCreated : Locale -> String
reviewCreated locale =
    pick locale "Utkastet er lagret." "The draft was saved."


reviewSubmitted : Locale -> String
reviewSubmitted locale =
    pick locale "Vurderingen er sendt inn." "The review was submitted."


reviewsMine : Locale -> String
reviewsMine locale =
    pick locale "Mine" "Mine"


reviewsTeam : Locale -> String
reviewsTeam locale =
    pick locale "Teamet mitt" "My team"


reviewsAll : Locale -> String
reviewsAll locale =
    pick locale "Alle" "Everyone"


reviewsScope : Locale -> String
reviewsScope locale =
    pick locale "Vis vurderinger" "Show reviews"


newReview : Locale -> String
newReview locale =
    pick locale "Ny vurdering" "New review"


noReviews : Locale -> String
noReviews locale =
    pick locale "Ingen vurderinger." "No reviews."


submitReviewLabel : Locale -> String
submitReviewLabel locale =
    pick locale "Send inn" "Submit"


saveDraft : Locale -> String
saveDraft locale =
    pick locale "Lagre utkast" "Save draft"


onboardingProgress : Int -> Int -> Locale -> String
onboardingProgress a b locale =
    pick locale ("" ++ String.fromInt a ++ " av " ++ String.fromInt b ++ " fullført") (String.fromInt a ++ " of " ++ String.fromInt b ++ " done")


dueOn : String -> Locale -> String
dueOn a locale =
    pick locale ("Frist " ++ a) ("Due " ++ a)


membersCount : Int -> Locale -> String
membersCount a locale =
    pick locale (String.fromInt a ++ " ansatte") (String.fromInt a ++ " employees")


leaveYear : Int -> Locale -> String
leaveYear a locale =
    pick locale ("Feriesaldo " ++ String.fromInt a) ("Leave balance " ++ String.fromInt a)
