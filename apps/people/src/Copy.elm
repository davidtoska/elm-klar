module Copy exposing (Key(..), employmentLabel, field, leaveKindLabel, leaveStatusLabel, reviewStatusLabel, statusLabel, text)

{-| All texts of the application, English and Norwegian, in one place.
A new text is a new constructor: the compiler then shows every place that needs it.
-}

import Klar.Locale as Locale exposing (Locale)


type Key
    = AppName
    | NavDashboard
    | NavDirectory
    | NavSettings
    | SignInTitle
    | SignInLead
    | Email
    | Password
    | SignInLabel
    | SignOutLabel
    | DemoUsers
    | DemoHint
    | UseUser String
    | Search
    | SearchEmployees
    | Name
    | JobTitle
    | DepartmentName
    | Manager
    | Status
    | Location
    | Hired
    | Phone
    | Number
    | Retry
    | NoEmployees
    | NoEmployeesHint
    | ShowingRange Int Int Int
    | Back
    | SectionPersonal
    | SectionJob
    | SectionCompensation
    | SectionEmergency
    | SectionHistory
    | BirthDate
    | Address
    | EmploymentType
    | Salary
    | Bonus
    | EmergencyName
    | EmergencyPhone
    | EmergencyRelation
    | Hidden
    | HiddenReason
    | HistoryField
    | HistoryOld
    | HistoryNew
    | HistoryBy
    | HistoryWhen
    | NoHistory
    | Headcount
    | OnLeaveToday
    | PendingApprovals
    | OpenReviews
    | OnboardingOpen
    | DashboardTeam
    | DashboardCompany
    | SettingsLanguage
    | SettingsTheme
    | SettingsDensity
    | ThemeLight
    | ThemeDark
    | ThemeSystem
    | DensityComfortable
    | DensityNormal
    | DensityCompact
    | SettingsSaved
    | SettingsSaveFailed
    | SignedInAs String
    | SessionExpired
    | NotFoundTitle
    | NotFoundHint
    | AllStatuses
    | Loading
    | SkipHint
    | NavLeave
    | NavReviews
    | EditEmployee
    | NewEmployee
    | FirstName
    | LastName
    | Currency
    | Cancel
    | Save_
    | Saved
    | ReloadCurrent
    | VersionConflict
    | FormPersonalHint
    | FormJobHint
    | FormCompensationHint
    | FormEmergencyHint
    | SectionOnboarding
    | NoOnboarding
    | SectionDepartment
    | DepartmentHead
    | CostCenter
    | MembersTitle
    | SubDepartments
    | NoSubDepartments
    | NoMembers
    | LeaveKind
    | FirstDay
    | LastDay
    | Reason
    | ReasonHint
    | EndBeforeStart
    | LeaveRequested
    | LeaveCancelled
    | MyRequests
    | NewLeave
    | Entitlement
    | DaysUsed
    | DaysPending
    | DaysRemaining
    | Days
    | DecisionComment
    | CancelRequest
    | NoLeave
    | NoLeaveHint
    | SendRequest
    | ReviewEmployee
    | ReviewReviewer
    | ReviewPeriod
    | PeriodHint
    | Rating
    | Summary
    | ReviewCreated
    | ReviewSubmitted
    | ReviewsMine
    | ReviewsTeam
    | ReviewsAll
    | ReviewsScope
    | NewReview
    | NoReviews
    | SubmitReviewLabel
    | SaveDraft
    | OnboardingProgress Int Int
    | DueOn String
    | MembersCount Int
    | LeaveYear Int


text : Locale -> Key -> String
text locale key =
    let
        pick nb en =
            Locale.pick locale { nb = nb, en = en }
    in
    case key of
        AppName ->
            "People"

        NavDashboard ->
            pick "Oversikt" "Dashboard"

        NavDirectory ->
            pick "Ansatte" "Directory"

        NavSettings ->
            pick "Innstillinger" "Settings"

        SignInTitle ->
            pick "Logg inn" "Sign in"

        SignInLead ->
            pick "HR for hele selskapet: ansatte, fravær, vurderinger og opplæring." "HR for the whole company: people, leave, reviews and onboarding."

        Email ->
            pick "E-post" "Email"

        Password ->
            pick "Passord" "Password"

        SignInLabel ->
            pick "Logg inn" "Sign in"

        SignOutLabel ->
            pick "Logg ut" "Sign out"

        DemoUsers ->
            pick "Demobrukere" "Demo users"

        DemoHint ->
            pick "Alle personer og data er fiktive. Velg en rolle for å fylle inn skjemaet." "All people and data are fictional. Pick a role to fill in the form."

        UseUser role ->
            pick ("Bruk " ++ role) ("Use " ++ role)

        Search ->
            pick "Søk" "Search"

        SearchEmployees ->
            pick "Søk etter navn, e-post, nummer eller stilling" "Search by name, email, number or title"

        Name ->
            pick "Navn" "Name"

        JobTitle ->
            pick "Stilling" "Job title"

        DepartmentName ->
            pick "Avdeling" "Department"

        Manager ->
            pick "Leder" "Manager"

        Status ->
            pick "Status" "Status"

        Location ->
            pick "Sted" "Location"

        Hired ->
            pick "Ansatt fra" "Hired"

        Phone ->
            pick "Telefon" "Phone"

        Number ->
            pick "Nummer" "Number"

        Retry ->
            pick "Prøv igjen" "Try again"

        NoEmployees ->
            pick "Ingen ansatte funnet" "No employees found"

        NoEmployeesHint ->
            pick "Prøv et annet søk eller fjern filtre." "Try another search or clear the filters."

        ShowingRange from to total ->
            pick (String.fromInt from ++ "–" ++ String.fromInt to ++ " av " ++ String.fromInt total) (String.fromInt from ++ "–" ++ String.fromInt to ++ " of " ++ String.fromInt total)

        Back ->
            pick "Tilbake" "Back"

        SectionPersonal ->
            pick "Personlig" "Personal"

        SectionJob ->
            pick "Stilling" "Job"

        SectionCompensation ->
            pick "Lønn" "Compensation"

        SectionEmergency ->
            pick "Nødkontakt" "Emergency contact"

        SectionHistory ->
            pick "Endringshistorikk" "Change history"

        BirthDate ->
            pick "Fødselsdato" "Date of birth"

        Address ->
            pick "Adresse" "Address"

        EmploymentType ->
            pick "Ansettelsesform" "Employment type"

        Salary ->
            pick "Årslønn" "Annual salary"

        Bonus ->
            pick "Bonus" "Bonus"

        EmergencyName ->
            pick "Navn" "Name"

        EmergencyPhone ->
            pick "Telefon" "Phone"

        EmergencyRelation ->
            pick "Relasjon" "Relation"

        Hidden ->
            pick "Skjult" "Hidden"

        HiddenReason ->
            pick "Du har ikke tilgang til denne delen av ansattkortet." "You do not have access to this section of the record."

        HistoryField ->
            pick "Felt" "Field"

        HistoryOld ->
            pick "Før" "Before"

        HistoryNew ->
            pick "Etter" "After"

        HistoryBy ->
            pick "Av" "By"

        HistoryWhen ->
            pick "Tidspunkt" "When"

        NoHistory ->
            pick "Ingen endringer registrert." "No changes recorded."

        Headcount ->
            pick "Ansatte" "Headcount"

        OnLeaveToday ->
            pick "Borte i dag" "Away today"

        PendingApprovals ->
            pick "Ventende fraværssøknader" "Pending leave requests"

        OpenReviews ->
            pick "Åpne vurderinger" "Open reviews"

        OnboardingOpen ->
            pick "Under opplæring" "In onboarding"

        DashboardTeam ->
            pick "Tall for ditt team" "Figures for your team"

        DashboardCompany ->
            pick "Tall for hele selskapet" "Figures for the whole company"

        SettingsLanguage ->
            pick "Språk" "Language"

        SettingsTheme ->
            pick "Utseende" "Appearance"

        SettingsDensity ->
            pick "Tetthet" "Density"

        ThemeLight ->
            pick "Lyst" "Light"

        ThemeDark ->
            pick "Mørkt" "Dark"

        ThemeSystem ->
            pick "Følg systemet" "Follow the system"

        DensityNormal ->
            pick "Normal" "Normal"

        DensityComfortable ->
            pick "Luftig" "Comfortable"

        DensityCompact ->
            pick "Kompakt" "Compact"

        SettingsSaved ->
            pick "Innstillingene er lagret." "Your settings were saved."

        SettingsSaveFailed ->
            pick "Innstillingene ble ikke lagret på serveren. De gjelder til du laster siden på nytt." "Your settings could not be saved on the server. They apply until you reload."

        SignedInAs name ->
            pick ("Innlogget som " ++ name) ("Signed in as " ++ name)

        SessionExpired ->
            pick "Økten din er utløpt. Logg inn igjen." "Your session has expired. Sign in again."

        NotFoundTitle ->
            pick "Siden finnes ikke" "Page not found"

        NotFoundHint ->
            pick "Adressen peker ikke til noen side i People." "This address does not point to a page in People."

        AllStatuses ->
            pick "Alle" "All"

        Loading ->
            pick "Laster" "Loading"

        SkipHint ->
            pick "Hopp til innholdet" "Skip to content"

        NavLeave ->
            pick "Fravær" "Leave"

        NavReviews ->
            pick "Vurderinger" "Reviews"

        EditEmployee ->
            pick "Rediger" "Edit"

        NewEmployee ->
            pick "Ny ansatt" "New employee"

        FirstName ->
            pick "Fornavn" "First name"

        LastName ->
            pick "Etternavn" "Last name"

        Currency ->
            pick "Valuta" "Currency"

        Cancel ->
            pick "Avbryt" "Cancel"

        Save_ ->
            pick "Lagre" "Save"

        Saved ->
            pick "Lagret." "Saved."

        ReloadCurrent ->
            pick "Hent gjeldende verdier" "Load current values"

        VersionConflict ->
            pick "Noen andre har endret denne ansatte. Hent gjeldende verdier og lagre på nytt. Endringene dine i skjemaet går tapt." "Someone else changed this employee. Load the current values and save again. Your edits in the form are lost."

        FormPersonalHint ->
            pick "Kontaktinformasjon og personopplysninger." "Contact details and personal data."

        FormJobHint ->
            pick "Stilling, avdeling og leder. Bare HR kan endre dette." "Position, department and manager. Only HR can change these."

        FormCompensationHint ->
            pick "Lønn og bonus. Bare HR kan endre dette." "Salary and bonus. Only HR can change these."

        FormEmergencyHint ->
            pick "Hvem som skal kontaktes i en nødssituasjon." "Whom to contact in an emergency."

        SectionOnboarding ->
            pick "Opplæring" "Onboarding"

        NoOnboarding ->
            pick "Ingen oppgaver i opplæringslisten." "No tasks in the onboarding checklist."

        SectionDepartment ->
            pick "Avdeling" "Department"

        DepartmentHead ->
            pick "Avdelingsleder" "Head of department"

        CostCenter ->
            pick "Kostnadssted" "Cost center"

        MembersTitle ->
            pick "Medlemmer" "Members"

        SubDepartments ->
            pick "Underavdelinger" "Sub-departments"

        NoSubDepartments ->
            pick "Ingen underavdelinger." "No sub-departments."

        NoMembers ->
            pick "Ingen ansatte i denne avdelingen." "No employees in this department."

        LeaveKind ->
            pick "Type fravær" "Kind of leave"

        FirstDay ->
            pick "Første dag" "First day"

        LastDay ->
            pick "Siste dag" "Last day"

        Reason ->
            pick "Begrunnelse" "Reason"

        ReasonHint ->
            pick "Påkrevd for ulønnet permisjon." "Required for unpaid leave."

        EndBeforeStart ->
            pick "Siste dag kan ikke være før første dag." "The last day cannot be before the first day."

        LeaveRequested ->
            pick "Søknaden er sendt." "The request was sent."

        LeaveCancelled ->
            pick "Søknaden er trukket tilbake." "The request was cancelled."

        MyRequests ->
            pick "Mine søknader" "My requests"

        NewLeave ->
            pick "Ny fraværssøknad" "New leave request"

        Entitlement ->
            pick "Opptjent" "Entitlement"

        DaysUsed ->
            pick "Brukt" "Used"

        DaysPending ->
            pick "Til godkjenning" "Pending"

        DaysRemaining ->
            pick "Igjen" "Remaining"

        Days ->
            pick "Dager" "Days"

        DecisionComment ->
            pick "Kommentar fra leder" "Manager comment"

        CancelRequest ->
            pick "Trekk tilbake" "Cancel request"

        NoLeave ->
            pick "Ingen søknader ennå." "No requests yet."

        NoLeaveHint ->
            pick "Send en søknad i skjemaet." "Send a request with the form."

        SendRequest ->
            pick "Send søknad" "Send request"

        ReviewEmployee ->
            pick "Ansatt" "Employee"

        ReviewReviewer ->
            pick "Vurdert av" "Reviewer"

        ReviewPeriod ->
            pick "Periode" "Period"

        PeriodHint ->
            pick "For eksempel 2026-H2." "For example 2026-H2."

        Rating ->
            pick "Vurdering (1 til 5)" "Rating (1 to 5)"

        Summary ->
            pick "Oppsummering" "Summary"

        ReviewCreated ->
            pick "Utkastet er lagret." "The draft was saved."

        ReviewSubmitted ->
            pick "Vurderingen er sendt inn." "The review was submitted."

        ReviewsMine ->
            pick "Mine" "Mine"

        ReviewsTeam ->
            pick "Teamet mitt" "My team"

        ReviewsAll ->
            pick "Alle" "Everyone"

        ReviewsScope ->
            pick "Vis vurderinger" "Show reviews"

        NewReview ->
            pick "Ny vurdering" "New review"

        NoReviews ->
            pick "Ingen vurderinger." "No reviews."

        SubmitReviewLabel ->
            pick "Send inn" "Submit"

        SaveDraft ->
            pick "Lagre utkast" "Save draft"

        OnboardingProgress a b ->
            pick ("" ++ String.fromInt a ++ " av " ++ String.fromInt b ++ " fullført") (String.fromInt a ++ " of " ++ String.fromInt b ++ " done")

        DueOn a ->
            pick ("Frist " ++ a) ("Due " ++ a)

        MembersCount a ->
            pick (String.fromInt a ++ " ansatte") (String.fromInt a ++ " employees")

        LeaveYear a ->
            pick ("Feriesaldo " ++ String.fromInt a) ("Leave balance " ++ String.fromInt a)


{-| Labels of server field names, for server errors in forms and the history list.
-}
field : Locale -> String -> String
field locale name =
    let
        pick nb en =
            Locale.pick locale { nb = nb, en = en }
    in
    case name of
        "created" ->
            pick "Opprettet" "Created"

        "firstName" ->
            pick "Fornavn" "First name"

        "lastName" ->
            pick "Etternavn" "Last name"

        "email" ->
            pick "E-post" "Email"

        "phone" ->
            pick "Telefon" "Phone"

        "title" ->
            pick "Stilling" "Job title"

        "department" ->
            pick "Avdeling" "Department"

        "manager" ->
            pick "Leder" "Manager"

        "status" ->
            pick "Status" "Status"

        "location" ->
            pick "Sted" "Location"

        "employmentType" ->
            pick "Ansettelsesform" "Employment type"

        "hireDate" ->
            pick "Ansatt fra" "Hire date"

        "birthDate" ->
            pick "Fødselsdato" "Date of birth"

        "address" ->
            pick "Adresse" "Address"

        "salary" ->
            pick "Årslønn" "Annual salary"

        "currency" ->
            pick "Valuta" "Currency"

        "bonusPercent" ->
            pick "Bonus (%)" "Bonus (%)"

        "emergencyName" ->
            pick "Nødkontakt, navn" "Emergency contact, name"

        "emergencyPhone" ->
            pick "Nødkontakt, telefon" "Emergency contact, phone"

        "emergencyRelation" ->
            pick "Nødkontakt, relasjon" "Emergency contact, relation"

        other ->
            other


statusLabel : Locale -> String -> String
statusLabel locale status =
    case status of
        "active" ->
            Locale.pick locale { nb = "Aktiv", en = "Active" }

        "on_leave" ->
            Locale.pick locale { nb = "Permisjon", en = "On leave" }

        "terminated" ->
            Locale.pick locale { nb = "Sluttet", en = "Terminated" }

        other ->
            other


employmentLabel : Locale -> String -> String
employmentLabel locale kind =
    case kind of
        "permanent" ->
            Locale.pick locale { nb = "Fast", en = "Permanent" }

        "fixed_term" ->
            Locale.pick locale { nb = "Midlertidig", en = "Fixed term" }

        "contractor" ->
            Locale.pick locale { nb = "Konsulent", en = "Contractor" }

        "intern" ->
            Locale.pick locale { nb = "Praktikant", en = "Intern" }

        other ->
            other


leaveKindLabel : Locale -> String -> String
leaveKindLabel locale kind =
    case kind of
        "annual" ->
            Locale.pick locale { nb = "Ferie", en = "Annual leave" }

        "sick" ->
            Locale.pick locale { nb = "Sykefravær", en = "Sick leave" }

        "parental" ->
            Locale.pick locale { nb = "Foreldrepermisjon", en = "Parental leave" }

        "unpaid" ->
            Locale.pick locale { nb = "Ulønnet permisjon", en = "Unpaid leave" }

        "study" ->
            Locale.pick locale { nb = "Studiepermisjon", en = "Study leave" }

        other ->
            other


leaveStatusLabel : Locale -> String -> String
leaveStatusLabel locale status =
    case status of
        "pending" ->
            Locale.pick locale { nb = "Til godkjenning", en = "Pending" }

        "approved" ->
            Locale.pick locale { nb = "Godkjent", en = "Approved" }

        "rejected" ->
            Locale.pick locale { nb = "Avslått", en = "Rejected" }

        "cancelled" ->
            Locale.pick locale { nb = "Trukket", en = "Cancelled" }

        other ->
            other


reviewStatusLabel : Locale -> String -> String
reviewStatusLabel locale status =
    case status of
        "draft" ->
            Locale.pick locale { nb = "Utkast", en = "Draft" }

        "submitted" ->
            Locale.pick locale { nb = "Sendt inn", en = "Submitted" }

        other ->
            other
