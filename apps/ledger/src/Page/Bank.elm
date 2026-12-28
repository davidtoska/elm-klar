module Page.Bank exposing (Model, Msg, init, overlays, update, view)

{-| The bank accounts (screen 15): a card per account with the four figures of the bank
identity, what is left to reconcile and the last import, and below them the list of imports. An import that
was left before it was finished waits there to be continued or discarded.
-}

import Api.Bank
import Context exposing (Context)
import Copy
import Copy.Bank as T
import Copy.BankRules as Rules
import Copy.Reconcile as Reconcile
import Copy.Reports as Reports
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Icon.Business as Business
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Overlay exposing (Overlay)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui exposing (Effect(..))


type alias Model =
    { accounts : Remote (List Api.Bank.BankAccount)
    , imports : Remote (List Api.Bank.Import)
    , table : Table.State Int
    , confirm : ConfirmDialog.State
    , discarding : Maybe Api.Bank.Import
    , keys : KlarApi.Keys
    }


type Msg
    = GotAccounts (Result Remote.Problem (List Api.Bank.BankAccount))
    | GotImports (Result Remote.Problem (List Api.Bank.Import))
    | Reload
    | TableMsg Table.Msg
    | AskDiscard Api.Bank.Import
    | Discard
    | Keep
    | ConfirmMsg ConfirmDialog.Msg
    | Discarded (KlarApi.Reply ())
    | NoOp


init : String -> ( Model, Cmd Msg )
init seed =
    ( { accounts = Remote.NotAsked |> Remote.refresh
      , imports = Remote.NotAsked |> Remote.refresh
      , table = Table.init "bank-imports"
      , confirm = ConfirmDialog.init "bank-import-discard-dialog"
      , discarding = Nothing
      , keys = KlarApi.keys (seed ++ "-bank")
      }
    , load
    )


load : Cmd Msg
load =
    Cmd.batch [ Ui.get "/api/bank/accounts" Api.Bank.accountsDecoder GotAccounts, loadImports ]


loadImports : Cmd Msg
loadImports =
    Ui.get "/api/bank/imports?pageSize=25" Api.Bank.importsDecoder GotImports


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, NoEffect )

        AskDiscard import_ ->
            ConfirmDialog.open (discardId import_) (ConfirmDialog.clearFailure model.confirm)
                |> dialog { model | discarding = Just import_ }

        Keep ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                ConfirmDialog.close model.confirm |> dialog model

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm |> dialog model

        Discard ->
            case ( ConfirmDialog.isBusy model.confirm, model.discarding ) of
                ( False, Just import_ ) ->
                    let
                        ( keys, send ) =
                            Ui.write (Settings.locale settings)
                                { method = "POST"
                                , url = "/api/bank/imports/" ++ String.fromInt import_.id ++ "/discard"
                                , body = Just (Encode.object [])
                                }
                                (Decode.succeed ())
                                Discarded
                                model.keys
                    in
                    ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }, send, NoEffect )

                _ ->
                    ( model, Cmd.none, NoEffect )

        Discarded reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok () ->
                    let
                        ( closed, cmd, effect ) =
                            ConfirmDialog.close model.confirm |> dialog { settled | imports = Remote.refresh model.imports }
                    in
                    -- the button that opened the dialog leaves with its row
                    ( closed, Cmd.batch [ cmd, loadImports, Klar.focus "bank-imports-card" NoOp ], effect )

                Err failure ->
                    ( { settled | confirm = ConfirmDialog.setFailed failure model.confirm }, loadImports, Ui.unauthorized failure )

        GotAccounts result ->
            let
                ( accounts, effect ) =
                    Ui.settle model.accounts result
            in
            ( { model | accounts = accounts }, Cmd.none, effect )

        GotImports result ->
            let
                ( imports, effect ) =
                    Ui.settle model.imports result
            in
            ( { model | imports = imports }, Cmd.none, effect )

        Reload ->
            ( { model | accounts = Remote.refresh model.accounts, imports = Remote.refresh model.imports }, load, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )


dialog : Model -> ( ConfirmDialog.State, Cmd ConfirmDialog.Msg ) -> ( Model, Cmd Msg, Effect )
dialog model ( confirm, cmd ) =
    ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, NoEffect )


discardId : Api.Bank.Import -> String
discardId import_ =
    "bank-import-discard-" ++ String.fromInt import_.id



-- VIEW


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (T.discardText locale (model.discarding |> Maybe.map .filename |> Maybe.withDefault ""))
        , ConfirmDialog.confirmLabel (T.discard locale)
        , ConfirmDialog.cancelLabel (T.keepImport locale)
        , ConfirmDialog.onConfirm Discard
        , ConfirmDialog.onCancel Keep
        , ConfirmDialog.settings settings
        ]
        model.confirm
        (T.discardTitle locale)
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        rulesButton =
            Button.view
                [ Button.secondary, Button.id "bank-rules", Button.href (Link.internal (Route.href Route.BankRules)), Button.settings settings ]
                (Rules.rulesLink locale)

        importButton =
            if Context.can context "bank.import" then
                [ Button.view
                    [ Button.primary
                    , Button.id "bank-import"
                    , Button.icon Business.landmark
                    , Button.href (Link.internal (Route.href (Route.BankImport Nothing)))
                    , Button.settings settings
                    ]
                    (T.importButton locale)
                ]

            else
                []
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = T.bank locale, subtitle = T.introText locale, back = Nothing, actions = rulesButton :: importButton, badges = [] }
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view
                [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                model.accounts
                (List.map (accountCard settings))
            )
        , Card.view [ Card.title (T.importsHeading locale), Card.headingLevel 2, Card.id "bank-imports-card" ]
            [ Table.view TableMsg
                [ Table.ariaLabel (T.importsHeading locale)
                , Table.settings settings
                , Table.columns
                    (columns settings
                        ++ (if Context.can context "bank.import" && List.any isWaiting (Remote.toMaybe model.imports |> Maybe.withDefault []) then
                                [ Table.actions (Table.columnId "actions") (Reports.colActions locale) (rowActions settings) [ Table.width 200, Table.pinnedEnd ] ]

                            else
                                []
                           )
                    )
                , Table.rowId Ids.int .id
                , Table.remote model.imports
                , Table.onRefresh Reload
                , Table.emptyState
                    ([ EmptyState.title (T.noImportYet locale), EmptyState.description (T.noImportsText locale), EmptyState.settings settings ]
                        ++ (if Context.can context "bank.import" then
                                [ EmptyState.actions
                                    [ Button.view
                                        [ Button.primary, Button.href (Link.internal (Route.href (Route.BankImport Nothing))), Button.settings settings ]
                                        (T.importButton locale)
                                    ]
                                ]

                            else
                                []
                           )
                    )
                ]
                model.table
            ]
        ]


accountCard : Settings -> Api.Bank.BankAccount -> Html Msg
accountCard settings a =
    let
        locale =
            Settings.locale settings

        total =
            a.matchedCount + a.openCount

        name =
            Locale.pick locale { nb = a.nameNb, en = a.name }
    in
    Card.view
        [ Card.title (name ++ " (" ++ a.accountCode ++ ")")
        , Card.headingLevel 2
        , Card.id ("bank-account-" ++ String.fromInt a.id)
        , Card.subtitle (T.accountNo locale ++ " " ++ a.bankAccountNo)
        , Card.actions
            [ if a.reconciles then
                Badge.status Theme.Success (T.reconciles locale)

              else
                Badge.status Theme.Warning (T.notReconciles locale)
            , Button.view
                [ Button.secondary
                , Button.id ("bank-reconcile-" ++ String.fromInt a.id)
                , Button.href (Link.internal (Route.href (Route.Reconcile a.id)))
                , Button.settings settings
                ]
                (Reconcile.reconcileLink locale)
            ]
        ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Stat.row <|
                [ Stat.view [ Stat.label (T.ledgerBalance locale), Stat.money a.ledgerBalance, Stat.settings settings ]
                , Stat.view [ Stat.label (T.statementBalance locale), Stat.money a.statementBalance, Stat.settings settings ]
                , Stat.view
                    [ Stat.label (T.onStatementNotInLedger locale)
                    , Stat.money a.openSum
                    , Stat.caption (T.linesToReconcile locale a.openCount)
                    , Stat.settings settings
                    ]
                , Stat.view [ Stat.label (T.inLedgerNotOnStatement locale), Stat.money a.inLedgerNotOnStatement, Stat.settings settings ]
                ]
                    ++ (if a.ignoredCount > 0 then
                            -- Without these the figures before do not reach the statement balance.
                            [ Stat.view
                                [ Stat.label (T.ignoredSum locale)
                                , Stat.money a.ignoredSum
                                , Stat.caption (T.ignoredLines locale a.ignoredCount)
                                , Stat.settings settings
                                ]
                            ]

                        else
                            []
                       )
            , if total > 0 then
                Progress.view
                    [ Progress.outOf a.matchedCount total
                    , Progress.label (T.progressLabel locale)
                    , Progress.valueText (T.progressText locale a.matchedCount total)
                    , Progress.tone Theme.Success
                    , Progress.settings settings
                    ]

              else
                Html.text ""
            , case a.lastImport of
                Just last ->
                    Text.caption (T.lastImport locale last.filename last.by (Ui.dateTime settings last.at))

                Nothing ->
                    Text.caption (T.noImportYet locale)
            ]
        ]


columns : Settings -> List (Table.Column Api.Bank.Import Msg)
columns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "filename") (T.colFile locale) .filename [ Table.minWidth 160 ]
    , Table.badge (Table.columnId "status") (T.colStatus locale) (\i -> ( statusTone i.status, T.statusName locale i.status )) [ Table.width 110 ]
    , Table.text (Table.columnId "account") (T.colAccount locale) (\i -> Locale.pick locale { nb = i.bankAccountNameNb, en = i.bankAccountName }) []
    , Table.dateTime (Table.columnId "uploadedAt") (T.colUploaded locale) .uploadedAt [ Table.width 170 ]
    , Table.text (Table.columnId "by") (T.colBy locale) .uploadedBy []
    , Table.text (Table.columnId "period") (T.colPeriod locale) (\i -> periodText settings i) [ Table.unsortable, Table.width 200 ]
    , Table.int (Table.columnId "rows") (T.colLines locale) .rowCount [ Table.alignRight, Table.width 80 ]
    , Table.int (Table.columnId "new") (T.colNew locale) .newCount [ Table.alignRight, Table.width 80 ]
    , Table.int (Table.columnId "duplicates") (T.colDuplicates locale) .duplicateCount [ Table.alignRight, Table.width 100 ]
    , Table.int (Table.columnId "errors") (T.colProblems locale) .errorCount [ Table.alignRight, Table.width 80 ]
    ]


isWaiting : Api.Bank.Import -> Bool
isWaiting import_ =
    import_.status == "staged"


{-| An import that was left before it was finished: take it up again, or drop it.
-}
rowActions : Settings -> Api.Bank.Import -> List (Html Msg)
rowActions settings import_ =
    let
        locale =
            Settings.locale settings
    in
    if isWaiting import_ then
        [ Button.view
            [ Button.small
            , Button.secondary
            , Button.id ("bank-import-continue-" ++ String.fromInt import_.id)
            , Button.href (Link.internal (Route.href (Route.BankImport (Just import_.id))))
            , Button.ariaLabel (T.continueImportOf locale import_.filename)
            , Button.settings settings
            ]
            (T.continueImport locale)
        , Button.view
            [ Button.small
            , Button.ghost
            , Button.id (discardId import_)
            , Button.onClick (AskDiscard import_)
            , Button.ariaLabel (T.discardImportOf locale import_.filename)
            , Button.settings settings
            ]
            (T.discardShort locale)
        ]

    else
        []


periodText : Settings -> Api.Bank.Import -> String
periodText settings i =
    if String.isEmpty i.fromDate then
        ""

    else
        Ui.date settings i.fromDate ++ " - " ++ Ui.date settings i.toDate


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "committed" ->
            Theme.Success

        "staged" ->
            Theme.Warning

        _ ->
            Theme.Neutral
