module ActionsTest exposing (suite)

import Api.Invoices exposing (Invoice, InvoiceRow)
import Api.Session exposing (User)
import Expect
import Klar.Locale as Locale
import Klar.Money as Money exposing (Money)
import Ledger.Actions as Actions exposing (Action(..), Availability(..))
import Test exposing (Test, describe, test)


nok : Int -> Money
nok n =
    Money.fromMinor Money.nok n |> Maybe.withDefault (Money.zero Money.nok)


row : String -> String -> Int -> Int -> InvoiceRow
row kind status gross paid =
    { id = 1
    , number = ""
    , kind = kind
    , customerId = 1
    , customerName = "A"
    , issueDate = "2026-12-01"
    , dueDate = "2026-12-31"
    , currency = "NOK"
    , status = status
    , net = nok gross
    , vat = nok 0
    , gross = nok gross
    , paid = nok paid
    , outstanding = nok (gross - paid)
    , fees = nok 0
    , credited = nok 0
    , holdUntil = ""
    , holdReason = ""
    , overdue = False
    }


accountant : List String
accountant =
    [ "invoice.issue", "payment.register", "invoice.credit" ]


invoiceOf : Int -> InvoiceRow -> Invoice
invoiceOf author r =
    { row = r
    , ratePpm = 1000000
    , creditOf = Nothing
    , creditNotes = []
    , customerAdvance = nok 0
    , entryId = Nothing
    , note = ""
    , revision = 1
    , createdBy = "A"
    , createdById = author
    , kid = ""
    , customerNumber = ""
    , creditOfNumber = ""
    , lines = []
    , payments = []
    , reminders = []
    , trail = []
    , warnings = []
    }


user : Int -> String -> User
user id role =
    { id = id, email = "", name = "", role = role }


available : List String -> InvoiceRow -> Action -> Availability
available permissions r =
    Actions.availability Locale.en permissions (user 1 "accountant") (invoiceOf 2 r)


isUnavailable : Availability -> Bool
isUnavailable a =
    case a of
        Unavailable _ ->
            True

        _ ->
            False


suite : Test
suite =
    describe "Ledger.Actions"
        [ test "a draft can be issued, not paid or credited" <|
            \_ ->
                let
                    d =
                        row "invoice" "draft" 1000 0
                in
                Expect.equal
                    ( Available, True, True )
                    ( available accountant d Issue
                    , isUnavailable (available accountant d Pay)
                    , isUnavailable (available accountant d Credit)
                    )
        , test "a paid invoice can be credited, one with nothing left cannot, and says why" <|
            \_ ->
                let
                    paid =
                        row "invoice" "paid" 1000 1000
                in
                Expect.equal [ Nothing, Just "Only an issued invoice with something left to credit can be credited." ]
                    (List.map (\r -> available accountant r Credit |> Actions.reasonOf) [ paid, { paid | credited = paid.gross } ])
        , test "an open invoice can be written off; a paid one says why not, and a draft has no such action" <|
            \_ ->
                Expect.equal [ Available, Unavailable "Only an open invoice can be written off.", Hidden, Hidden ]
                    [ available accountant (row "invoice" "issued" 1000 400) WriteOff
                    , available accountant (row "invoice" "paid" 1000 1000) WriteOff
                    , available accountant (row "invoice" "draft" 1000 0) WriteOff
                    , available [] (row "invoice" "issued" 1000 0) WriteOff
                    ]
        , test "an issued unpaid invoice offers payment and credit" <|
            \_ ->
                let
                    i =
                        row "invoice" "issued" 1000 0
                in
                Expect.equal [ Available, Available ] [ available accountant i Pay, available accountant i Credit ]
        , test "a paid invoice takes no payment" <|
            \_ ->
                available accountant (row "invoice" "paid" 1000 1000) Pay
                    |> isUnavailable
                    |> Expect.equal True
        , test "a person without the permission does not see the action" <|
            \_ ->
                Expect.equal [ Hidden, Hidden, Hidden ]
                    (List.map (available [] (row "invoice" "draft" 1000 0)) [ Issue, Pay, Credit ])
        , test "a credit note is neither paid nor credited" <|
            \_ ->
                Expect.equal [ Hidden, Hidden ]
                    (List.map (available accountant (row "credit_note" "issued" 1000 0)) [ Pay, Credit ])
        , test "a sales user edits and issues the own draft, and is told why not another's" <|
            \_ ->
                let
                    on author role action =
                        Actions.availability Locale.en [ "invoice.draft", "invoice.issue" ] (user 1 role) (invoiceOf author (row "invoice" "draft" 1000 0)) action
                in
                Expect.equal
                    ( [ Available, Available ], [ True, True ], [ Available, Available ] )
                    ( List.map (on 1 "sales") [ Edit, Issue ]
                    , List.map (on 2 "sales" >> isUnavailable) [ Edit, Issue ]
                    , List.map (on 2 "accountant") [ Edit, Issue ]
                    )
        , test "a draft cannot be printed" <|
            \_ ->
                available [] (row "invoice" "draft" 1000 0) Print
                    |> isUnavailable
                    |> Expect.equal True
        ]
