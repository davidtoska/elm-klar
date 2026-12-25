module Copy.Audit exposing (action, actions, entities, entity)

{-| The codes of the audit log in words: what was done, and to which kind of record. The
lists are also the choices of the log's two filters, in the order the filters show them.
-}

import Dict exposing (Dict)
import Klar.Locale as Locale exposing (Locale)


type alias Words =
    ( String, { nb : String, en : String } )


entities : List String
entities =
    List.map Tuple.first entityWords


actions : List String
actions =
    List.map Tuple.first actionWords


entity : Locale -> String -> String
entity locale code =
    find (Dict.fromList entityWords) locale code


action : Locale -> String -> String
action locale code =
    find (Dict.fromList actionWords) locale code


find : Dict String { nb : String, en : String } -> Locale -> String -> String
find words locale code =
    Dict.get code words |> Maybe.map (Locale.pick locale) |> Maybe.withDefault code


entityWords : List Words
entityWords =
    [ ( "employee", { nb = "Ansatt", en = "Employee" } )
    , ( "change", { nb = "Forslag", en = "Proposal" } )
    , ( "department", { nb = "Avdeling", en = "Department" } )
    , ( "leave", { nb = "Fravær", en = "Leave" } )
    , ( "delegation", { nb = "Stedfortreder", en = "Deputy" } )
    , ( "leave_policy", { nb = "Permisjonsregel", en = "Leave policy" } )
    , ( "holiday", { nb = "Fridag", en = "Day off" } )
    , ( "checklist", { nb = "Sjekkliste", en = "Checklist" } )
    , ( "review", { nb = "Vurdering", en = "Review" } )
    , ( "goal", { nb = "Mål", en = "Goal" } )
    , ( "document", { nb = "Dokument", en = "Document" } )
    , ( "pay", { nb = "Lønn", en = "Pay" } )
    , ( "salary_bands", { nb = "Lønnsbånd", en = "Salary bands" } )
    , ( "payround", { nb = "Lønnsoppgjør", en = "Pay round" } )
    , ( "report", { nb = "Rapport", en = "Report" } )
    , ( "user", { nb = "Bruker", en = "User" } )
    , ( "role", { nb = "Rolle", en = "Role" } )
    , ( "preferences", { nb = "Innstillinger", en = "Preferences" } )
    , ( "audit", { nb = "Revisjonslogg", en = "Audit log" } )
    , ( "company", { nb = "Selskap", en = "Company" } )
    ]


actionWords : List Words
actionWords =
    [ ( "create", { nb = "Opprettet", en = "Created" } )
    , ( "update", { nb = "Endret", en = "Updated" } )
    , ( "delete", { nb = "Slettet", en = "Deleted" } )
    , ( "submit", { nb = "Sendt inn", en = "Submitted" } )
    , ( "approve", { nb = "Godkjent", en = "Approved" } )
    , ( "reject", { nb = "Avslått", en = "Rejected" } )
    , ( "revoke", { nb = "Angret avgjørelse", en = "Decision taken back" } )
    , ( "cancel", { nb = "Trukket", en = "Cancelled" } )
    , ( "comment", { nb = "Kommentert", en = "Commented" } )
    , ( "shorten", { nb = "Forkortet", en = "Shortened" } )
    , ( "return", { nb = "Tilbake på jobb", en = "Back at work" } )
    , ( "followup.reopen", { nb = "Oppfølging åpnet igjen", en = "Follow-up reopened" } )
    , ( "followup", { nb = "Oppfølging gjort", en = "Follow-up done" } )
    , ( "adjust", { nb = "Saldo justert", en = "Balance adjusted" } )
    , ( "adjust.bulk", { nb = "Saldo justert for flere", en = "Balances adjusted" } )
    , ( "change", { nb = "Stilling eller lønn endret", en = "Job or pay changed" } )
    , ( "cancelChange", { nb = "Planlagt endring avlyst", en = "Scheduled change cancelled" } )
    , ( "propose", { nb = "Foreslått", en = "Proposed" } )
    , ( "bulk.manager", { nb = "Leder endret for flere", en = "Manager changed for several" } )
    , ( "bulk.department", { nb = "Avdeling endret for flere", en = "Department changed for several" } )
    , ( "terminate", { nb = "Sluttdato satt", en = "Last day set" } )
    , ( "undoTermination", { nb = "Sluttdato angret", en = "Last day undone" } )
    , ( "advance", { nb = "Ny fase", en = "Moved to a phase" } )
    , ( "calibrate", { nb = "Kalibrert", en = "Calibrated" } )
    , ( "acknowledge", { nb = "Bekreftet lest", en = "Acknowledged" } )
    , ( "decide", { nb = "Trinn avgjort", en = "Step decided" } )
    , ( "approved", { nb = "Oppgjør godkjent", en = "Round approved" } )
    , ( "rejected", { nb = "Oppgjør avslått", en = "Round rejected" } )
    , ( "apply", { nb = "Gjennomført", en = "Applied" } )
    , ( "roles.grants", { nb = "Tillatelser endret", en = "Permissions changed" } )
    , ( "report.view", { nb = "Rapport lest", en = "Report viewed" } )
    , ( "export.csv", { nb = "CSV-eksport", en = "CSV export" } )
    , ( "auth.login", { nb = "Innlogging", en = "Sign-in" } )
    , ( "auth.logout", { nb = "Utlogging", en = "Sign-out" } )
    , ( "auth.switch", { nb = "Byttet bruker", en = "Switched user" } )
    , ( "auth.password", { nb = "Nytt passord valgt", en = "New password chosen" } )
    , ( "password.reset", { nb = "Engangspassord laget", en = "One-time password made" } )
    , ( "seed", { nb = "Demodata lagt inn", en = "Demo data added" } )
    ]
