module Page.InvoiceParts exposing (details, lineColumns, paymentColumns, statusBadge)

{-| The read-only pieces of the invoice page: line and payment columns, the status badge and the
description list. Split out of `Page.Invoice` so that module stays under the size bar.
-}

import Api.Invoices
import Copy.Credits as Credits
import Copy.Invoice as C
import Copy.Reminders as R
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Route
import Ui


lineColumns : Locale -> List (Table.Column ( Int, Api.Invoices.InvoiceLine ) msg)
lineColumns locale =
    [ Table.text (Table.columnId "description") (C.description locale) (\( _, l ) -> l.description) [ Table.minWidth 240, Table.unsortable ]
    , Table.int (Table.columnId "quantity") (C.quantity locale) (\( _, l ) -> l.quantity) [ Table.unsortable, Table.width 90 ]
    , Table.money (Table.columnId "unitPrice") (C.unitPrice locale) (\( _, l ) -> l.unitPrice) [ Table.unsortable, Table.width 140 ]
    , Table.text (Table.columnId "vatCode") (C.vatCode locale) (\( _, l ) -> l.vatCode ++ " (" ++ vatText l.vatBp ++ ")") [ Table.unsortable, Table.alignRight, Table.width 120 ]
    , Table.money (Table.columnId "net") (C.net locale) (\( _, l ) -> l.net) [ Table.width 140, Table.unsortable, Table.footerSum ]
    , Table.money (Table.columnId "vat") (C.vat locale) (\( _, l ) -> l.vat) [ Table.width 140, Table.unsortable, Table.footerSum ]
    ]


vatText : Int -> String
vatText bp =
    String.fromInt (bp // 100) ++ " %"


paymentColumns : Settings -> List (Table.Column Api.Invoices.Payment msg)
paymentColumns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "date") (C.date locale) (\p -> Ui.date settings p.date) [ Table.unsortable ]
    , Table.text (Table.columnId "kind") (Credits.kind locale) (.kind >> paymentKind locale) [ Table.unsortable ]
    , Table.money (Table.columnId "amount") (C.amount locale) .amount [ Table.unsortable, Table.footerSum ]
    , Table.text (Table.columnId "by") (C.createdBy locale) .by [ Table.unsortable ]
    ]


paymentKind : Locale -> String -> String
paymentKind locale kind =
    case kind of
        "refund" ->
            Credits.refundKind locale

        "advance" ->
            Credits.advanceKind locale

        _ ->
            Credits.payment locale


statusBadge : Settings -> String -> Html msg
statusBadge settings code =
    let
        locale =
            Settings.locale settings

        ( tone, label ) =
            case code of
                "credit_note" ->
                    ( Theme.Warning, C.kindName locale code )

                "invoice" ->
                    ( Theme.Neutral, C.kindName locale code )

                "issued" ->
                    ( Theme.Info, C.statusName locale code )

                "paid" ->
                    ( Theme.Success, C.statusName locale code )

                "credited" ->
                    ( Theme.Warning, C.statusName locale code )

                "written_off" ->
                    ( Theme.Danger, C.statusName locale code )

                _ ->
                    ( Theme.Neutral, C.statusName locale code )
    in
    Badge.view [ Badge.tone tone, Badge.settings settings ] label


{-| `mayRead` is `ledger.read`: without it the entry behind the invoice is a page of No access, so
there is no link to it.
-}
details : Settings -> Bool -> Api.Invoices.Invoice -> Html msg
details settings mayRead i =
    let
        locale =
            Settings.locale settings

        row =
            i.row

        invoiceLink id label =
            Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.InvoiceDetail id))) label

        nonZero label value =
            if Money.isZero value then
                []

            else
                [ DescriptionList.text label (Ui.money settings value) ]

        optional label value =
            DescriptionList.maybe label
                (if String.isEmpty value then
                    Nothing

                 else
                    Just value
                )
    in
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
        ([ DescriptionList.html (C.customer locale)
            (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.CustomerDetail row.customerId))) row.customerName)
         , DescriptionList.text (C.status locale) (C.statusName locale row.status ++ overdueText locale row.overdue)
         , DescriptionList.text (C.issueDate locale) (Ui.date settings row.issueDate)
         , DescriptionList.text (C.due locale) (Ui.date settings row.dueDate)
         , DescriptionList.text (C.currency locale)
            (if row.currency == "NOK" then
                row.currency

             else
                row.currency ++ " (" ++ Ui.rate settings i.ratePpm ++ " NOK)"
            )
         , optional (C.kid locale) i.kid
         , DescriptionList.text (C.net locale) (Ui.money settings row.net)
         , DescriptionList.text (C.vat locale) (Ui.money settings row.vat)
         , DescriptionList.text (C.gross locale) (Ui.money settings row.gross)
         ]
            ++ nonZero (R.fees locale) row.fees
            ++ nonZero (R.credited locale) row.credited
            ++ [ DescriptionList.text (C.paid locale) (Ui.money settings row.paid)
               , DescriptionList.text (C.outstanding locale) (Ui.money settings row.outstanding)
               , optional (C.note locale) i.note
               , DescriptionList.text (C.createdBy locale) i.createdBy
               ]
            ++ (case i.creditOf of
                    Just id ->
                        [ DescriptionList.html (C.creditOf locale) (invoiceLink id (C.originalInvoice locale)) ]

                    Nothing ->
                        []
               )
            ++ (case i.creditNotes of
                    [] ->
                        []

                    notes ->
                        [ DescriptionList.html (C.creditedBy locale)
                            (Layout.row [ Layout.gap 3, Layout.wrap ] (List.map (\n -> invoiceLink n.id n.number) notes))
                        ]
               )
            ++ (case ( mayRead, i.entryId ) of
                    ( True, Just id ) ->
                        [ DescriptionList.html (C.journalEntry locale)
                            (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.JournalDetail id))) (C.openEntry locale))
                        ]

                    _ ->
                        []
               )
        )


overdueText : Locale -> Bool -> String
overdueText locale overdue =
    if overdue then
        " - " ++ C.overdue locale

    else
        ""
