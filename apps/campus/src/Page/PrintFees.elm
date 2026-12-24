module Page.PrintFees exposing (invoice, statement)

{-| The fee documents on paper (S31): an invoice or a credit note, and the statement of a payer. The
statement has a balance per currency and never one sum over two.
-}

import Api.Billing exposing (Document, Head, Statement)
import Copy.Fees as Words
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.DescriptionList as DescriptionList
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.Settings as Settings exposing (Settings)
import Page.PrintKit as Kit


say : Settings -> String -> String -> String
say settings nb en =
    Locale.pick (Settings.locale settings) { nb = nb, en = en }


letterhead : Head -> String -> List (Html msg)
letterhead head title =
    [ Html.h1 [] [ Html.text (head.school ++ ": " ++ title) ]
    , Html.address []
        (List.intersperse (Html.br [] []) (List.map Html.text (List.filter ((/=) "") [ head.payer, head.address, head.postal ])))
    ]


invoice : Settings -> Document -> Html msg
invoice settings { head, detail } =
    let
        tx =
            say settings

        i =
            detail.invoice

        amount =
            Money.toString (Settings.locale settings)

        day =
            Maybe.map (Kit.date settings) >> Maybe.withDefault "-"

        credit =
            i.kind == "credit"
    in
    Kit.sheet []
        (letterhead head
            (if credit then
                tx "Kreditnota" "Credit note"

             else if i.status == "draft" then
                tx "Fakturakladd" "Draft invoice"

             else
                tx "Faktura" "Invoice"
            )
            ++ [ DescriptionList.view [ DescriptionList.settings settings, DescriptionList.columns 2 ]
                    ([ DescriptionList.text (tx "Nummer" "Number")
                        (if i.number == "" then
                            "-"

                         else
                            i.number
                        )
                     , DescriptionList.text (tx "Elev" "Student") (i.student ++ " (" ++ i.studentNumber ++ ")")
                     , DescriptionList.text (tx "Utstedt" "Issued") (day i.issuedOn)
                     ]
                        ++ (if credit then
                                [ DescriptionList.text (tx "Gjelder faktura" "Credits invoice") i.creditsNumber ]

                            else
                                [ DescriptionList.text (tx "Forfall" "Due") (day i.dueOn)
                                , DescriptionList.text (tx "Til konto" "To account") head.account
                                , DescriptionList.text "KID"
                                    (if i.kid == "" then
                                        "-"

                                     else
                                        i.kid
                                    )
                                ]
                           )
                    )
               , Kit.table
                    { id = "print-invoice-lines"
                    , label = tx "Linjer" "Lines"
                    , columns =
                        [ Kit.text (tx "Beskrivelse" "Description") .description
                        , Kit.right (tx "Antall" "Quantity") (.quantity >> String.fromInt)
                        , Kit.right (tx "Pris" "Price") (.unit >> amount)
                        , Kit.right (tx "Beløp" "Amount") (.amount >> amount)
                        ]
                    , rows = detail.lines
                    , foot =
                        ( tx "Sum" "Total", amount i.total )
                            :: (if credit then
                                    []

                                else
                                    List.filterMap identity
                                        [ if Money.isZero i.credited then
                                            Nothing

                                          else
                                            Just ( tx "Kreditert" "Credited", amount i.credited )
                                        , if Money.isZero i.paid then
                                            Nothing

                                          else
                                            Just ( tx "Betalt" "Paid", amount i.paid )
                                        , Just ( tx "Å betale" "To pay", amount i.balance )
                                        ]
                               )
                    }
               , if i.note == "" then
                    Html.text ""

                 else
                    Html.p [] [ Html.text i.note ]
               , Html.p [] [ Html.text (tx "Skolepenger er unntatt fra merverdiavgift." "Tuition is exempt from VAT.") ]
               ]
        )


statement : Settings -> Statement -> Html msg
statement settings { head, account, payments } =
    let
        tx =
            say settings

        locale =
            Settings.locale settings

        amount =
            Money.toString locale

        asked =
            List.filter (\i -> i.status /= "draft" && i.status /= "void") account.invoices
    in
    Kit.sheet []
        (letterhead head (tx "Kontoutskrift" "Statement")
            ++ [ Html.p [ Attributes.id "statement-balance" ]
                    [ Html.strong []
                        [ Html.text
                            (tx "Åpent per " "Open on "
                                ++ Kit.date settings head.today
                                ++ ": "
                                ++ (if List.isEmpty account.balances then
                                        "0"

                                    else
                                        String.join ", " (List.map amount account.balances)
                                   )
                            )
                        ]
                    ]
               , Html.h2 [] [ Html.text (tx "Fakturaer og kreditnotaer" "Invoices and credit notes") ]
               , Kit.table
                    { id = "statement-invoices"
                    , label = tx "Fakturaer og kreditnotaer" "Invoices and credit notes"
                    , columns =
                        [ Kit.text (tx "Nummer" "Number") .number
                        , Kit.text (tx "Elev" "Student") .student
                        , Kit.text (tx "Gjelder" "For") (\i -> Words.kind locale i.kind ++ " " ++ i.term)
                        , Kit.text (tx "Forfall" "Due") (.dueOn >> Maybe.map (Kit.date settings) >> Maybe.withDefault "-")
                        , Kit.right (tx "Beløp" "Total") (.total >> amount)
                        , Kit.right (tx "Rest" "Balance") (.balance >> amount)
                        ]
                    , rows = asked
                    , foot = []
                    }
               , Html.h2 [] [ Html.text (tx "Betalinger" "Payments") ]
               , Kit.table
                    { id = "statement-payments"
                    , label = tx "Betalinger" "Payments"
                    , columns =
                        [ Kit.text (tx "Mottatt" "Received") (.receivedOn >> Kit.date settings)
                        , Kit.text (tx "Faktura" "Invoice") .number
                        , Kit.text (tx "Måte" "Method") (.method >> Words.method locale)
                        , Kit.right (tx "Beløp" "Amount") (.amount >> amount)
                        ]
                    , rows = List.filter (not << .reversed) payments
                    , foot = []
                    }
               , Html.p [] [ Html.text (tx "Til konto " "To account " ++ head.account) ]
               ]
        )
