module Page.ReconcileLoad exposing (address, loadAccounts, loadExact, loadLines, statusOf)

{-| What the reconciliation workbench asks the server for, and the address that says which lines it
shows (`/bank/reconcile/1?status=matched`; the open ones without a word).
-}

import Api.Bank
import Api.Reconcile as R
import Page.ListKit as ListKit
import Page.ReconcileTypes exposing (Model, Msg(..))
import Page.StatementKit as Kit
import Route
import Ui


statusOf : String -> String
statusOf =
    ListKit.choice "status" "open" [ "matched", "ignored" ]


address : Int -> String -> String
address account status =
    Route.href (Route.Reconcile account)
        ++ (if status == "open" then
                ""

            else
                Kit.query [ ( "status", status ) ]
           )


pageSize : Int
pageSize =
    50


loadAccounts : Cmd Msg
loadAccounts =
    Ui.get "/api/bank/accounts" Api.Bank.accountsDecoder GotAccounts


loadExact : Int -> Cmd Msg
loadExact account =
    Ui.get ("/api/bank/exact?account=" ++ String.fromInt account) R.exactDecoder GotExact


loadLines : Model -> Int -> Cmd Msg
loadLines model page =
    Ui.get
        ("/api/bank/transactions?account="
            ++ String.fromInt model.account
            ++ "&status="
            ++ model.status
            ++ "&sort=date&dir=asc&page="
            ++ String.fromInt page
            ++ "&pageSize="
            ++ String.fromInt pageSize
            ++ (if model.status == "open" then
                    "&suggest=1"

                else
                    ""
               )
        )
        R.linesDecoder
        (GotLines model.status page)
