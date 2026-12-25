module Page.BankImportParts exposing (doneStep, failureAlert, notWaiting, previewColumns, problemsAlert)

{-| The parts of the statement import that send nothing: the alerts, the columns of the preview, the
last step, and what the address of an import shows once it is no longer waiting.
-}

import Api
import Api.Bank
import Copy.Bank as T
import Copy.Reconcile as Reconcile
import Dict
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui


{-| What the server said went wrong: its message and the text of each field.
-}
failureAlert : Settings -> String -> Maybe Api.Failure -> Html msg
failureAlert settings title failure =
    case failure of
        Nothing ->
            Html.text ""

        Just f ->
            let
                reasons =
                    Dict.values f.fields
            in
            Alert.view
                [ Alert.tone Theme.Danger, Alert.title title, Alert.id "bank-import-failure", Alert.settings settings ]
                (if List.isEmpty reasons then
                    f.message

                 else
                    String.join " " reasons
                )


problemsAlert : Settings -> Api.Bank.Import -> Html msg
problemsAlert settings staged =
    if staged.errorCount == 0 then
        Html.text ""

    else
        Alert.viewWith [ Alert.tone Theme.Warning, Alert.id "bank-import-problems", Alert.settings settings ]
            [ Text.paragraph (T.problemsAlert (Settings.locale settings) staged.errorCount)
            , Layout.stack [ Layout.gap 1 ]
                (List.map (\r -> Text.caption (T.colRow (Settings.locale settings) ++ " " ++ String.fromInt r.rowNo ++ ": " ++ r.problem)) staged.problems)
            ]


previewColumns : Settings -> List (Table.Column Api.Bank.ImportRow msg)
previewColumns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.int (Table.columnId "rowNo") (T.colRow locale) .rowNo [ Table.alignRight, Table.width 70, Table.unsortable ]
    , Table.text (Table.columnId "date") (T.colDate locale) (\r -> Ui.date settings r.date) [ Table.width 120, Table.unsortable ]
    , Table.text (Table.columnId "text") (T.colText locale) .text [ Table.minWidth 200, Table.unsortable ]
    , Table.money (Table.columnId "amount") (T.colAmount locale) .amount [ Table.unsortable ]
    , Table.text (Table.columnId "reference") (T.colReference locale) .reference [ Table.unsortable ]
    , Table.text (Table.columnId "kid") "KID" .kid [ Table.unsortable ]
    , Table.text (Table.columnId "counterparty") (T.colCounterparty locale) .counterparty [ Table.unsortable, Table.minWidth 160 ]
    , Table.badge (Table.columnId "status")
        (T.colStatus locale)
        (\r ->
            if not (String.isEmpty r.problem) then
                ( Theme.Danger, r.problem )

            else if r.duplicate then
                ( Theme.Neutral, T.rowDuplicate locale )

            else
                ( Theme.Success, T.rowNew locale )
        )
        [ Table.minWidth 200, Table.unsortable ]
    ]


doneStep : Settings -> msg -> Api.Bank.Import -> Html msg
doneStep settings another staged =
    let
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (T.doneTitle locale), Card.headingLevel 2, Card.id "bank-import-done" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Alert.view
                [ Alert.tone Theme.Success, Alert.id "bank-import-result", Alert.settings settings ]
                (T.doneText locale staged.newCount staged.duplicateCount (Locale.pick locale { nb = staged.bankAccountNameNb, en = staged.bankAccountName })
                    ++ T.postedText locale staged.acceptedCount staged.rulesCount
                )
            , Layout.row [ Layout.gap 3, Layout.wrap ]
                [ Button.view
                    [ Button.primary, Button.id "bank-import-to-bank", Button.href (Link.internal (Route.href Route.Bank)), Button.settings settings ]
                    (T.goToBank locale)
                , Button.view
                    [ Button.secondary, Button.id "bank-import-reconcile", Button.href (Link.internal (Route.href (Route.Reconcile staged.bankAccountId))), Button.settings settings ]
                    (Reconcile.reconcileLink locale)
                , Button.view [ Button.secondary, Button.id "bank-import-another", Button.onClick another, Button.settings settings ] (T.importAnother locale)
                ]
            ]
        ]


{-| The address of an import that was finished or discarded meanwhile, from a list that was open for a
while or from the browser's history.
-}
notWaiting : Settings -> Api.Bank.Import -> Html msg
notWaiting settings import_ =
    let
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title import_.filename, Card.headingLevel 2, Card.id "bank-import-not-waiting" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Alert.view [ Alert.tone Theme.Info, Alert.settings settings ]
                (if import_.status == "committed" then
                    T.alreadyImported locale

                 else
                    T.alreadyDiscarded locale
                )
            , Layout.row [ Layout.gap 3, Layout.wrap ]
                [ Button.view [ Button.primary, Button.href (Link.internal (Route.href Route.Bank)), Button.settings settings ] (T.goToBank locale)
                , Button.view [ Button.secondary, Button.href (Link.internal (Route.href (Route.BankImport Nothing))), Button.settings settings ] (T.importAnother locale)
                ]
            ]
        ]
