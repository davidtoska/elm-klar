module ServiceFormTest exposing (suite)

import Expect
import Klar.Form as Form
import Klar.Form.Check as Check
import Page.ServiceForm as ServiceForm
import Test exposing (Test, describe, test)


sample : ServiceForm.Values
sample =
    { key = "ledger-sync"
    , name = "Ledger sync"
    , kind = "queue"
    , tier = 2
    , team = "payments"
    , language = Just "Go"
    , description = Just "Moves settled payments to the ledger."
    , runbookUrl = Just "https://runbooks.example/ledger-sync"
    , repo = Just "https://git.example/ledger-sync"
    , tags = [ "pci", "batch" ]
    , dependsOn = [ "payments", "orders-db" ]
    }


suite : Test
suite =
    describe "ServiceForm"
        [ test "a service survives the form (fill, then read back)" <|
            \_ -> Check.roundTrip ServiceForm.form ServiceForm.fill sample |> Expect.equal (Ok sample)
        , test "an empty form is not a service" <|
            \_ -> Form.init ServiceForm.form |> Form.hasProblems ServiceForm.form |> Expect.equal True
        ]
