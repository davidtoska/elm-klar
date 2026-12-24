module Copy.Trail exposing (action)

{-| What a line of a record's history says happened. The audit log itself keeps the codes, which is
what its search and its filter use.
-}

import Dict exposing (Dict)
import Klar.Locale as Locale exposing (Locale)


action : Locale -> String -> String
action locale code =
    Dict.get code names
        |> Maybe.map (Locale.pick locale)
        |> Maybe.withDefault code


names : Dict String { en : String, nb : String }
names =
    Dict.fromList
        [ ( "account.create", { en = "Created", nb = "Opprettet" } )
        , ( "account.update", { en = "Changed", nb = "Endret" } )
        , ( "bank.match", { en = "Matched", nb = "Avstemt" } )
        , ( "bank.unmatch", { en = "Match undone", nb = "Avstemming angret" } )
        , ( "bill.approve", { en = "Approved", nb = "Godkjent" } )
        , ( "bill.create", { en = "Entered", nb = "Registrert" } )
        , ( "bill.payment", { en = "Payment registered", nb = "Betaling registrert" } )
        , ( "bill.reject", { en = "Rejected", nb = "Avvist" } )
        , ( "bill.reverse", { en = "Reversed", nb = "Tilbakeført" } )
        , ( "bill.submit", { en = "Submitted for approval", nb = "Sendt til godkjenning" } )
        , ( "bill.update", { en = "Changed", nb = "Endret" } )
        , ( "bill.void", { en = "Voided", nb = "Annullert" } )
        , ( "customer.create", { en = "Created", nb = "Opprettet" } )
        , ( "customer.update", { en = "Changed", nb = "Endret" } )
        , ( "invoice.credit", { en = "Credited", nb = "Kreditert" } )
        , ( "invoice.refund", { en = "Paid back", nb = "Betalt tilbake" } )
        , ( "invoice.advance", { en = "Advance used", nb = "Forskudd brukt" } )
        , ( "invoice.writeoff", { en = "Written off", nb = "Avskrevet" } )
        , ( "invoice.draft", { en = "Draft created", nb = "Utkast opprettet" } )
        , ( "invoice.issue", { en = "Issued", nb = "Utstedt" } )
        , ( "invoice.payment", { en = "Payment registered", nb = "Betaling registrert" } )
        , ( "invoice.remind", { en = "Reminded", nb = "Purret" } )
        , ( "invoice.remindCancel", { en = "Reminder cancelled", nb = "Purring annullert" } )
        , ( "invoice.hold", { en = "Put on hold", nb = "Satt på vent" } )
        , ( "invoice.release", { en = "Hold released", nb = "Venting opphevet" } )
        , ( "reminder.run", { en = "Reminders sent", nb = "Purringer sendt" } )
        , ( "invoice.update", { en = "Changed", nb = "Endret" } )
        , ( "journal.post", { en = "Posted", nb = "Bokført" } )
        , ( "journal.reverse", { en = "Reversed", nb = "Tilbakeført" } )
        , ( "period.close", { en = "Closed", nb = "Avsluttet" } )
        , ( "period.reopen", { en = "Reopened", nb = "Gjenåpnet" } )
        , ( "product.create", { en = "Created", nb = "Opprettet" } )
        , ( "product.update", { en = "Changed", nb = "Endret" } )
        , ( "company.update", { en = "Changed", nb = "Endret" } )
        , ( "supplier.create", { en = "Created", nb = "Opprettet" } )
        , ( "supplier.update", { en = "Changed", nb = "Endret" } )
        , ( "vat.reopen", { en = "Reopened for correction", nb = "Åpnet for rettelse" } )
        , ( "vat.file", { en = "Filed", nb = "Levert" } )
        ]
