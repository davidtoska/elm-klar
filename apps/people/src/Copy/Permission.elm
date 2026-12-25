module Copy.Permission exposing (inWords, name)

{-| What a permission is called: the names of the page Roles and permissions, which the
server holds in `permissionTable` (`server/roles.go`, a test there compares the two). Every
text that names a permission takes the name from here; the key is never shown.
-}

import Klar.Locale as Locale exposing (Locale)


{-| The name of a permission, by its key.
-}
name : Locale -> String -> String
name locale key =
    case List.filter (\( k, _, _ ) -> k == key) all of
        ( _, en, nb ) :: _ ->
            Locale.pick locale { nb = nb, en = en }

        [] ->
            key


{-| A refusal of the server that ends with the key of the permission ("It needs
leave.approve."), with the name in its place.
-}
inWords : Locale -> String -> String
inWords locale message =
    let
        put ( key, en, nb ) text =
            text
                |> String.replace ("It needs " ++ key ++ ".") ("It needs the permission \"" ++ en ++ "\".")
                |> String.replace ("Det krever " ++ key ++ ".") ("Det krever tillatelsen \"" ++ nb ++ "\".")
    in
    List.foldl put message all


all : List ( String, String, String )
all =
    [ ( "directory.view", "See names, titles and departments of everyone", "Se navn, titler og avdelinger for alle" )
    , ( "profile.editOwn", "Edit own phone, address and emergency contacts", "Endre eget telefonnummer, adresse og nærmeste pårørende" )
    , ( "personal.viewTeam", "See the team's private phone and emergency contacts", "Se teamets private telefon og pårørende" )
    , ( "personal.viewAll", "See all personal fields of everyone", "Se alle personopplysninger for alle" )
    , ( "personal.editAll", "Edit all personal fields", "Endre alle personopplysninger" )
    , ( "employment.viewAll", "See contract data and history of everyone", "Se kontraktsdata og historikk for alle" )
    , ( "employment.propose", "Propose a job or pay change for a report", "Foreslå endring av stilling eller lønn for en medarbeider" )
    , ( "employment.change", "Change jobs and terminate employment", "Endre stillinger og avslutte arbeidsforhold" )
    , ( "compensation.viewTeam", "See the team's pay", "Se teamets lønn" )
    , ( "compensation.viewAll", "See everyone's pay", "Se lønn for alle" )
    , ( "compensation.change", "Change pay records", "Endre lønnsposter" )
    , ( "bands.manage", "Manage salary bands", "Administrere lønnsbånd" )
    , ( "employee.create", "Create employees", "Opprette ansatte" )
    , ( "org.manage", "Manage departments and shared views", "Administrere avdelinger og delte visninger" )
    , ( "leave.request", "Request and cancel own leave", "Be om og avlyse egen permisjon" )
    , ( "leave.viewTeam", "See the team's leave requests", "Se teamets permisjonssøknader" )
    , ( "leave.viewAll", "See all leave requests", "Se alle permisjonssøknader" )
    , ( "leave.approve", "Approve or reject leave of direct reports", "Godkjenne eller avslå permisjon for egne medarbeidere" )
    , ( "leave.override", "Decide for an approver and act for others", "Avgjøre for en godkjenner og handle på vegne av andre" )
    , ( "leave.manage", "Manage leave types, policies and holidays", "Administrere permisjonstyper, regler og helligdager" )
    , ( "calendar.view", "See the absence calendar", "Se fraværskalenderen" )
    , ( "reviews.participate", "Fill in own forms and forms one writes", "Fylle ut egne skjemaer og skjemaer man skriver" )
    , ( "reviews.manage", "Manage review cycles and all forms", "Administrere vurderingssykluser og alle skjemaer" )
    , ( "checklists.work", "Work on tasks assigned to oneself", "Jobbe med oppgaver tildelt en selv" )
    , ( "checklists.manage", "Manage all checklist runs", "Administrere alle sjekklister" )
    , ( "documents.manage", "Manage all documents", "Administrere alle dokumenter" )
    , ( "reports.view", "See headcount, turnover and absence reports", "Se rapporter om bemanning, avgang og fravær" )
    , ( "reports.compensation", "See pay figures in reports", "Se lønnstall i rapporter" )
    , ( "audit.view", "See the audit log", "Se revisjonsloggen" )
    , ( "export.csv", "Export lists as CSV", "Eksportere lister som CSV" )
    , ( "users.manage", "Manage user accounts", "Administrere brukerkontoer" )
    , ( "roles.manage", "Change which role holds which permission", "Endre hvilken rolle som har hvilken tillatelse" )
    ]
