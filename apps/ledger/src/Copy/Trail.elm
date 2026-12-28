module Copy.Trail exposing (action, change, detail, entities, entity)

{-| What a line of a record's history says happened. The audit log itself keeps the codes, which is
what its search and its filter use.
-}

import Copy.Shell as Shell
import Dict exposing (Dict)
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


action : Locale -> String -> String
action locale code =
    Dict.get code names
        |> Maybe.map (Locale.pick locale)
        |> Maybe.withDefault code


{-| The codes of the objects the audit log can be filtered by; the server knows the same list.
-}
entities : List String
entities =
    List.map Tuple.first objects


entity : Locale -> String -> String
entity locale code =
    objects
        |> List.filter (\( key, _ ) -> key == code)
        |> List.head
        |> Maybe.map (Tuple.second >> Locale.pick locale)
        |> Maybe.withDefault code


objects : List ( String, { en : String, nb : String } )
objects =
    [ ( "journal", { en = "Journal entry", nb = "Bilag" } )
    , ( "invoice", { en = "Invoice", nb = "Faktura" } )
    , ( "customer", { en = "Customer", nb = "Kunde" } )
    , ( "reminder_run", { en = "Reminder run", nb = "Purrekjøring" } )
    , ( "product", { en = "Product", nb = "Produkt" } )
    , ( "bill", { en = "Bill", nb = "Regning" } )
    , ( "payment_run", { en = "Payment run", nb = "Betalingskjøring" } )
    , ( "supplier", { en = "Supplier", nb = "Leverandør" } )
    , ( "account", { en = "Account", nb = "Konto" } )
    , ( "bank_transaction", { en = "Bank line", nb = "Banklinje" } )
    , ( "bank_batch", { en = "Bank batch", nb = "Bankbunke" } )
    , ( "bank_import", { en = "Bank import", nb = "Bankimport" } )
    , ( "bank_rule", { en = "Bank rule", nb = "Bankregel" } )
    , ( "budget", { en = "Budget", nb = "Budsjett" } )
    , ( "vat_return", { en = "VAT return", nb = "Mva-melding" } )
    , ( "period", { en = "Period", nb = "Periode" } )
    , ( "user", { en = "User", nb = "Bruker" } )
    , ( "company", { en = "Company", nb = "Firma" } )
    , ( "preferences", { en = "Preferences", nb = "Innstillinger" } )
    , ( "savedViews", { en = "Saved views", nb = "Lagrede visninger" } )
    , ( "system", { en = "System", nb = "System" } )
    ]


{-| The text of a line as the log keeps it, with its amounts and its fixed words in the language.
-}
detail : Locale -> String -> String
detail locale text =
    List.foldl (\( en, nb ) -> String.replace en (Locale.pick locale { en = en, nb = nb }))
        text
        [ ( " bills, ", " regninger, " )
        , ( " bill, ", " regning, " )
        , ( " credited by ", " kreditert med " )
        , ( " reversed by ", " tilbakeført med " )
        , ( " new lines", " nye linjer" )
        , ( " lines, ", " linjer, " )
        , ( "draft for customer ", "kladd til kunde " )
        , ( "draft edited", "kladd endret" )
        , ( "draft deleted", "kladd slettet" )
        ]
        |> fixed locale
        |> String.split " "
        |> List.map (amount locale)
        |> String.join " "


{-| The details that are the server's own words from end to end. They are told by their whole shape,
so a reason or a name that holds one of the words is left as the person wrote it.
-}
fixed : Locale -> String -> String
fixed locale text =
    let
        pick en nb =
            Locale.pick locale { en = en, nb = nb }

        ending en nb =
            if String.endsWith en text then
                Just (String.dropRight (String.length en) text ++ pick en nb)

            else
                Nothing

        counted word =
            Dict.get word countedWords |> Maybe.map (Locale.pick locale) |> Maybe.withDefault word

        parts =
            String.split ", " text
    in
    if List.all (\part -> Dict.member part preferences) parts then
        parts |> List.filterMap (\part -> Dict.get part preferences) |> List.map ((|>) locale) |> String.join ", "

    else if text == "Preferences changed" then
        pick text "Innstillingene er endret"

    else if String.startsWith "Saved views changed: " text then
        String.replace "Saved views changed: " (pick "Saved views changed: " "Lagrede visninger endret: ") text

    else
        case String.split " " text of
            [ "header", "row", number ] ->
                pick "header row " "overskriftsrad " ++ number

            [ number, "reversal" ] ->
                number ++ " " ++ pick "reversal" "reversering"

            [ number, "level", level ] ->
                String.join " " [ number, pick "level" "nivå", level ]

            [ count, word ] ->
                if String.toInt count == Nothing then
                    text

                else
                    count ++ " " ++ counted word

            [ year, count, word ] ->
                if String.endsWith ":" year && String.toInt count /= Nothing then
                    String.join " " [ year, count, counted word ]

                else
                    signIn pick ending text

            _ ->
                signIn pick ending text


{-| One changed field, for the drawer. The preferences are told in the words of the settings page; the
fields of the other objects keep their names and values.
-}
change : Locale -> String -> { field : String, from : Maybe String, to : Maybe String } -> { label : String, before : Maybe String, after : Maybe String }
change locale entityCode { field, from, to } =
    case ( entityCode, Dict.get field settingsPage ) of
        ( "preferences", Just setting ) ->
            let
                word code =
                    if code == "" then
                        Nothing

                    else
                        Dict.get code setting.choices |> Maybe.map ((|>) locale) |> Maybe.withDefault code |> Just
            in
            { label = setting.label locale, before = Maybe.andThen word from, after = Maybe.andThen word to }

        _ ->
            { label = field, before = from, after = to }


{-| The preferences and their values, by the codes klar-go stores.
-}
settingsPage : Dict String { label : Locale -> String, choices : Dict String (Locale -> String) }
settingsPage =
    Dict.fromList
        [ ( "locale", { label = Shell.language, choices = Dict.fromList [ ( "en", Shell.english ), ( "nb", Shell.norwegian ) ] } )
        , ( "mode", { label = Shell.appearance, choices = Dict.fromList [ ( "light", Shell.modeLight ), ( "dark", Shell.modeDark ), ( "system", Shell.modeSystem ) ] } )
        , ( "density", { label = Shell.density, choices = Dict.fromList [ ( "compact", Shell.densityCompact ), ( "normal", Shell.densityNormal ), ( "comfortable", Shell.densityComfortable ) ] } )
        ]


{-| What the log says about a change of the settings, in the words of the settings page. The key is
the English text the server writes (`preferenceWords`).
-}
preferences : Dict String (Locale -> String)
preferences =
    Dict.values settingsPage
        |> List.concatMap (\setting -> List.map (\choice locale -> setting.label locale ++ ": " ++ choice locale) (Dict.values setting.choices))
        |> List.map (\words -> ( words Locale.en, words ))
        |> Dict.fromList


signIn : (String -> String -> String) -> (String -> String -> Maybe String) -> String -> String
signIn pick ending text =
    if text == "Demo data created" then
        pick text "Demodata opprettet"

    else if String.startsWith "Failed sign-in for " text then
        String.replace "Failed sign-in for" (pick "Failed sign-in for" "Mislykket innlogging for") text

    else
        [ ending " signed in" " logget inn", ending " signed out" " logget ut" ]
            |> List.filterMap identity
            |> List.head
            |> Maybe.withDefault text


countedWords : Dict String { en : String, nb : String }
countedWords =
    Dict.fromList
        [ ( "lines", { en = "lines", nb = "linjer" } )
        , ( "rows", { en = "rows", nb = "rader" } )
        , ( "rules", { en = "rules", nb = "regler" } )
        , ( "invoices", { en = "invoices", nb = "fakturaer" } )
        ]


amount : Locale -> String -> String
amount locale word =
    case ( String.split "." word, String.toFloat word ) of
        ( [ _, decimals ], Just value ) ->
            if String.length decimals == 2 then
                Format.decimal locale 2 value

            else
                word

        _ ->
            word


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
        , ( "bill.schedule", { en = "Put in a payment run", nb = "Lagt i betalingskjøring" } )
        , ( "paymentrun.create", { en = "Payment run created", nb = "Betalingskjøring opprettet" } )
        , ( "paymentrun.cancel", { en = "Payment run cancelled", nb = "Betalingskjøring annullert" } )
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
        , ( "invoice.delete", { en = "Draft deleted", nb = "Utkast slettet" } )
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
        , ( "preferences.update", { en = "Changed", nb = "Endret" } )
        , ( "savedViews.update", { en = "Changed", nb = "Endret" } )
        , ( "supplier.create", { en = "Created", nb = "Opprettet" } )
        , ( "supplier.update", { en = "Changed", nb = "Endret" } )
        , ( "vat.reopen", { en = "Reopened for correction", nb = "Åpnet for rettelse" } )
        , ( "vat.file", { en = "Filed", nb = "Levert" } )
        ]
