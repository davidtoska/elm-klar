module FormCheckTest exposing (suite)

{-| `Form.Check.roundTrip` for the two forms: a record with a different value in every field goes
into a fresh form and comes back as it was, so no two fields of the same type are swapped in
`Fields` or `Values`, and the fill function forgets none.
-}

import Expect
import Klar.Form.Check as Check
import Klar.Locale as Locale
import Page.CustomerForm as CustomerForm
import Page.TicketNew as TicketNew
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "form round trips"
        [ test "the new ticket form keeps every value in its own field" <|
            \_ ->
                let
                    sample : TicketNew.Values
                    sample =
                        { subject = "Charged twice"
                        , customer = 7
                        , channel = "phone"
                        , priority = "high"
                        , queue = 3
                        , assignee = Just 4
                        , tags = [ 2, 5 ]
                        , body = "The invoice shows two charges."
                        }
                in
                Check.roundTrip (TicketNew.form Locale.en) (TicketNew.fillValues Locale.en) sample
                    |> Expect.equal (Ok sample)
        , test "the customer form keeps every value in its own field" <|
            \_ ->
                let
                    sample : CustomerForm.Values
                    sample =
                        { name = "Ingrid Solheim"
                        , email = "ingrid@nordlys.example"
                        , phone = Just "+47 555 01 234"
                        , org = 12
                        , language = "nb"
                        , notes = Just "Prefers a call before noon."
                        , blocked = True
                        }
                in
                Check.roundTrip (CustomerForm.form Locale.en) (CustomerForm.fillValues Locale.en) sample
                    |> Expect.equal (Ok sample)
        ]
