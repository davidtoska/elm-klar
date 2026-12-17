module Copy.Reports exposing
    ( ageBucket
    , approveClose
    , auditChanges
    , auditIntro
    , auditNoFields
    , chartEmpty
    , colAction
    , colActions
    , colClosedBy
    , colDetail
    , colDrafts
    , colEntity
    , colEntries
    , colNote
    , colPeriod
    , colRequestedBy
    , colStatus
    , colUser
    , colWhen
    , dashAged
    , dashAllPeriods
    , dashAsOf
    , dashCash
    , dashClosingPeriods
    , dashDrafts
    , dashExpenses
    , dashFigures
    , dashInvoicesWord
    , dashNoPeriods
    , dashOpenPeriods
    , dashOverdue
    , dashReceivables
    , dashRevenue
    , dashRevenueExpenses
    , dashUnmatched
    , dateFrom
    , dateTo
    , dialogApproveText
    , dialogApproveTitle
    , dialogRejectText
    , dialogRejectTitle
    , dialogRequestText
    , dialogRequestTitle
    , exportCsv
    , filterAll
    , filterEntity
    , filterStatus
    , listLabelAudit
    , listLabelPeriods
    , noteOptional
    , ownRequestHint
    , periodClosed
    , periodClosing
    , periodOpen
    , periodsIntro
    , reasonLabel
    , rejectClose
    , requestClose
    , searchPlaceholder
    )

{-| The texts of the dashboard, the periods page and the audit log, one function per text
(COMMON 1.13). The slices that replace these pages (S18, S21, S22) take over what they use.
-}

import Klar.Locale as Locale exposing (Locale)


{-| The name of an age bucket of the receivables (`current`, `1-30`, `31-60`, `61-90`, anything else is over 90).
-}
ageBucket : Locale -> String -> String
ageBucket locale label =
    case label of
        "current" ->
            Locale.pick locale { nb = "Ikke forfalt", en = "Not due" }

        "1-30" ->
            Locale.pick locale { nb = "1-30 dager", en = "1-30 days" }

        "31-60" ->
            Locale.pick locale { nb = "31-60 dager", en = "31-60 days" }

        "61-90" ->
            Locale.pick locale { nb = "61-90 dager", en = "61-90 days" }

        _ ->
            Locale.pick locale { nb = "over 90 dager", en = "over 90 days" }


dashAsOf : Locale -> String
dashAsOf locale =
    Locale.pick locale { nb = "Per", en = "As of" }


dashFigures : Locale -> String
dashFigures locale =
    Locale.pick locale { nb = "Nøkkeltall", en = "Key figures" }


dashRevenueExpenses : Locale -> String
dashRevenueExpenses locale =
    Locale.pick locale { nb = "Inntekter mot kostnader per måned (kroner)", en = "Revenue against expenses by month (kroner)" }


dashAged : Locale -> String
dashAged locale =
    Locale.pick locale { nb = "Fordringer etter alder (kroner)", en = "Receivables by age (kroner)" }


dashOpenPeriods : Locale -> String
dashOpenPeriods locale =
    Locale.pick locale { nb = "Åpne perioder", en = "Open periods" }


dashNoPeriods : Locale -> String
dashNoPeriods locale =
    Locale.pick locale { nb = "Ingen åpne perioder.", en = "No open periods." }


dashAllPeriods : Locale -> String
dashAllPeriods locale =
    Locale.pick locale { nb = "Alle perioder", en = "All periods" }


dashCash : Locale -> String
dashCash locale =
    Locale.pick locale { nb = "Bank", en = "Cash at bank" }


dashReceivables : Locale -> String
dashReceivables locale =
    Locale.pick locale { nb = "Utestående fordringer", en = "Receivables" }


dashOverdue : Locale -> String
dashOverdue locale =
    Locale.pick locale { nb = "Forfalt", en = "Overdue" }


dashInvoicesWord : Locale -> String
dashInvoicesWord locale =
    Locale.pick locale { nb = "fakturaer", en = "invoices" }


dashClosingPeriods : Locale -> String
dashClosingPeriods locale =
    Locale.pick locale { nb = "Venter på godkjenning", en = "Waiting for approval" }


dashDrafts : Locale -> String
dashDrafts locale =
    Locale.pick locale { nb = "Fakturakladder", en = "Draft invoices" }


dashUnmatched : Locale -> String
dashUnmatched locale =
    Locale.pick locale { nb = "Innbetalinger uten avstemming", en = "Unmatched bank payments" }


chartEmpty : Locale -> String
chartEmpty locale =
    Locale.pick locale { nb = "Ingen tall å vise.", en = "No figures to show." }


dashRevenue : Locale -> String
dashRevenue locale =
    Locale.pick locale { nb = "Inntekter", en = "Revenue" }


dashExpenses : Locale -> String
dashExpenses locale =
    Locale.pick locale { nb = "Kostnader", en = "Expenses" }


filterAll : Locale -> String
filterAll locale =
    Locale.pick locale { nb = "Alle", en = "All" }


filterStatus : Locale -> String
filterStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


colPeriod : Locale -> String
colPeriod locale =
    Locale.pick locale { nb = "Periode", en = "Period" }


colStatus : Locale -> String
colStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


colNote : Locale -> String
colNote locale =
    Locale.pick locale { nb = "Merknad", en = "Note" }


colEntries : Locale -> String
colEntries locale =
    Locale.pick locale { nb = "Bilag", en = "Entries" }


colDrafts : Locale -> String
colDrafts locale =
    Locale.pick locale { nb = "Kladder", en = "Drafts" }


colRequestedBy : Locale -> String
colRequestedBy locale =
    Locale.pick locale { nb = "Forespurt av", en = "Requested by" }


colClosedBy : Locale -> String
colClosedBy locale =
    Locale.pick locale { nb = "Lukket av", en = "Closed by" }


colActions : Locale -> String
colActions locale =
    Locale.pick locale { nb = "Handlinger", en = "Actions" }


periodsIntro : Locale -> String
periodsIntro locale =
    Locale.pick locale
        { nb = "Månedene i regnskapet. En lukking krever en forespørsel fra en regnskapsfører og godkjenning fra en annen kontrollør."
        , en = "The months of the books. A close needs a request from an accountant and approval from a different controller."
        }


listLabelPeriods : Locale -> String
listLabelPeriods locale =
    Locale.pick locale { nb = "Perioder", en = "Periods" }


periodOpen : Locale -> String
periodOpen locale =
    Locale.pick locale { nb = "Åpen", en = "Open" }


periodClosing : Locale -> String
periodClosing locale =
    Locale.pick locale { nb = "Venter på godkjenning", en = "Awaiting approval" }


periodClosed : Locale -> String
periodClosed locale =
    Locale.pick locale { nb = "Lukket", en = "Closed" }


requestClose : Locale -> String
requestClose locale =
    Locale.pick locale { nb = "Be om lukking", en = "Request close" }


approveClose : Locale -> String
approveClose locale =
    Locale.pick locale { nb = "Godkjenn lukking", en = "Approve close" }


rejectClose : Locale -> String
rejectClose locale =
    Locale.pick locale { nb = "Avvis lukking", en = "Reject close" }


noteOptional : Locale -> String
noteOptional locale =
    Locale.pick locale { nb = "Merknad (valgfri)", en = "Note (optional)" }


reasonLabel : Locale -> String
reasonLabel locale =
    Locale.pick locale { nb = "Begrunnelse", en = "Reason" }


dialogRequestTitle : Locale -> String
dialogRequestTitle locale =
    Locale.pick locale { nb = "Be om lukking av perioden", en = "Request the close of the period" }


dialogRequestText : Locale -> String
dialogRequestText locale =
    Locale.pick locale
        { nb = "Kontrolløren får forespørselen. Perioden tar ikke imot nye bilag før den er avvist eller lukket."
        , en = "A controller gets the request. The period takes no new entries until it is rejected or closed."
        }


dialogApproveTitle : Locale -> String
dialogApproveTitle locale =
    Locale.pick locale { nb = "Godkjenn lukking", en = "Approve the close" }


dialogApproveText : Locale -> String
dialogApproveText locale =
    Locale.pick locale
        { nb = "Perioden lukkes for godt. Bilag kan ikke lenger bokføres i den."
        , en = "The period is closed for good. Entries can no longer be posted in it."
        }


dialogRejectTitle : Locale -> String
dialogRejectTitle locale =
    Locale.pick locale { nb = "Avvis lukking", en = "Reject the close" }


dialogRejectText : Locale -> String
dialogRejectText locale =
    Locale.pick locale
        { nb = "Regnskapsføreren ser begrunnelsen og kan be om lukking på nytt."
        , en = "The accountant sees the reason and can request the close again."
        }


ownRequestHint : Locale -> String
ownRequestHint locale =
    Locale.pick locale
        { nb = "Du ba selv om lukkingen. En annen kontrollør må godkjenne den."
        , en = "You requested this close yourself. A different controller must approve it."
        }


auditIntro : Locale -> String
auditIntro locale =
    Locale.pick locale
        { nb = "Hvem gjorde hva og når. Hver endring skrives i samme transaksjon."
        , en = "Who did what and when. Every change is written in the same transaction."
        }


listLabelAudit : Locale -> String
listLabelAudit locale =
    Locale.pick locale { nb = "Revisjonslogg", en = "Audit log" }


colWhen : Locale -> String
colWhen locale =
    Locale.pick locale { nb = "Tidspunkt", en = "When" }


colUser : Locale -> String
colUser locale =
    Locale.pick locale { nb = "Bruker", en = "User" }


colAction : Locale -> String
colAction locale =
    Locale.pick locale { nb = "Handling", en = "Action" }


colEntity : Locale -> String
colEntity locale =
    Locale.pick locale { nb = "Objekt", en = "Object" }


colDetail : Locale -> String
colDetail locale =
    Locale.pick locale { nb = "Detalj", en = "Detail" }


filterEntity : Locale -> String
filterEntity locale =
    Locale.pick locale { nb = "Objekttype", en = "Object type" }


dateFrom : Locale -> String
dateFrom locale =
    Locale.pick locale { nb = "Fra dato", en = "From date" }


dateTo : Locale -> String
dateTo locale =
    Locale.pick locale { nb = "Til dato", en = "To date" }


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    Locale.pick locale { nb = "Søk i regnskapet", en = "Search the books" }


auditChanges : Locale -> String
auditChanges locale =
    Locale.pick locale { nb = "Endrede felt", en = "Changed fields" }


auditNoFields : Locale -> String
auditNoFields locale =
    Locale.pick locale { nb = "Denne handlingen har ingen feltendringer.", en = "This action has no field changes." }


exportCsv : Locale -> String
exportCsv locale =
    Locale.pick locale { nb = "Last ned CSV", en = "Download CSV" }
