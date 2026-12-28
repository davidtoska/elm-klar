module Page.LeaveBalances exposing (Model, Msg, init, overlays, update, view)

{-| Balances and ledger (screen 17): everyone's vacation and care balance in a `ServerList`,
the ledger of one person in a drawer, an adjustment with a note (for one person or for the
rows selected, all or nothing), the year-end totals and a CSV of the list. Adjusting and the
totals are for `leave.manage`; everyone who may see all leave reads the rest.
-}

import Api
import Api.Leave as Leave exposing (LedgerRow)
import Api.LeaveAdmin as Admin exposing (BalanceRow, YearTotal)
import Context exposing (Context, Out(..))
import Copy.Leave as C
import Html exposing (Html)
import Json.Decode as D
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.LeaveBalances.Adjust as Adjust exposing (Target(..))
import Ui
import Ui.Discard as Discard


{-| `keys` names the adjustment dialogs and `adjustKeys` the writes of the one that is open.
-}
type alias Model =
    { list : ServerList.State Int BalanceRow
    , last : Maybe ServerList.Request
    , totals : Remote (List YearTotal)
    , drawer : Drawer.State
    , shown : Maybe BalanceRow
    , ledger : Remote (List LedgerRow)
    , ledgerTable : Table.State Int
    , modal : Modal.State
    , discard : Discard.State
    , form : Form.State ()
    , target : Target
    , notice : Maybe ( Theme.Tone, String )
    , keys : KlarApi.Keys
    , adjustKeys : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg BalanceRow)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer BalanceRow))
    | GotTotals (Result Remote.Problem (List YearTotal))
    | Open BalanceRow
    | DrawerMsg Drawer.Msg
    | GotLedger Int (Result Remote.Problem (List LedgerRow))
    | LedgerTableMsg Table.Msg
    | AdjustOne
    | AdjustSelected
    | ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply ())
    | DiscardMsg Discard.Msg
    | ExportCsv
    | DismissNotice
    | NoOp


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        start =
            { list = (ServerList.init "leave-balances" []).state
            , last = Nothing
            , totals = Remote.Loading
            , drawer = Drawer.init "ledger-drawer"
            , shown = Nothing
            , ledger = Remote.NotAsked
            , ledgerTable = Table.init "ledger" |> Table.setPageSize 25
            , modal = Modal.init "adjust-dialog"
            , discard = Discard.init "adjust-discard"
            , form = Form.init Adjust.form
            , target = Many []
            , notice = Nothing
            , keys = Context.keys ctx "adjust"
            , adjustKeys = Context.keys ctx "adjust"
            }

        ( model, cmd, outs ) =
            follow ctx start (ServerList.fromQueryString query start.list)
    in
    ( model, Cmd.batch [ cmd, fetchTotals ctx ], outs )


fetchTotals : Context -> Cmd Msg
fetchTotals ctx =
    if mayAdjust ctx then
        Api.get (Ui.lang ctx) "/api/leave/year-end-preview" Admin.yearTotalsDecoder GotTotals

    else
        Cmd.none


{-| Others who see the balances (an auditor) read only; the server refuses their writes too.
-}
mayAdjust : Context -> Bool
mayAdjust ctx =
    Ui.can ctx "leave.manage"


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        Answered request result ->
            let
                remembered =
                    { model | last = Just request }
            in
            case result of
                Err problem ->
                    if KlarApi.sessionEnded problem then
                        ( remembered, Cmd.none, [ SessionEnded ] )

                    else
                        follow ctx remembered (ServerList.update (ServerList.got request result) remembered.list)

                Ok _ ->
                    follow ctx remembered (ServerList.update (ServerList.got request result) remembered.list)

        GotTotals result ->
            ( { model | totals = Remote.settle model.totals result }, Cmd.none, endOf result )

        Open row ->
            let
                ( drawer, cmd ) =
                    Drawer.open ("ledger-" ++ String.fromInt row.id) model.drawer
            in
            ( { model | drawer = drawer, shown = Just row, ledger = Remote.Loading }
            , Cmd.batch [ Cmd.map DrawerMsg cmd, fetchLedger ctx row.id ]
            , []
            )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] )

        GotLedger id result ->
            if Just id /= Maybe.map .id model.shown then
                ( model, Cmd.none, [] )

            else
                ( { model | ledger = Remote.settle model.ledger result }, Cmd.none, endOf result )

        LedgerTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.ledgerTable
            in
            ( { model | ledgerTable = table }, Cmd.map LedgerTableMsg cmd, [] )

        AdjustOne ->
            case model.shown of
                Just row ->
                    openAdjust model (One row.id)

                Nothing ->
                    ( model, Cmd.none, [] )

        AdjustSelected ->
            case ServerList.target Ids.int model.list of
                Just (ServerList.Picked ids) ->
                    if List.isEmpty ids then
                        ( model, Cmd.none, [] )

                    else
                        openAdjust model (Many ids)

                Just (ServerList.Matching _) ->
                    ( { model | notice = Just ( Theme.Warning, Ui.pick ctx "Velg radene på denne siden, ikke alle treff." "Select the rows on this page, not all matches." ) }, Cmd.none, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update Adjust.form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        DiscardMsg inner ->
            let
                next =
                    Discard.update { toModal = ModalMsg, toDiscard = DiscardMsg } (Discard.ofForm model.form) inner model.modal model.discard
            in
            ( { model | modal = next.modal, discard = next.discard }, next.cmd, [] )

        Save ->
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                ( model, Cmd.none, [] )

            else
                let
                    attempt =
                        Form.submit (Ui.lang ctx) Adjust.form model.form
                in
                case attempt.request of
                    Just request ->
                        let
                            payload =
                                Adjust.body model.target request.values

                            path =
                                case model.target of
                                    One _ ->
                                        "/api/leave/adjustments"

                                    Many _ ->
                                        "/api/leave/adjustments/bulk"

                            ( keys, cmd ) =
                                Api.write (Ui.lang ctx) { method = "POST", url = path, body = Just payload } (D.succeed ()) (Saved request.ticket) model.adjustKeys
                        in
                        ( { model | form = attempt.state, adjustKeys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )

                    Nothing ->
                        ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.adjustKeys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Ui.pick ctx "Lagret." "Saved.") |> Result.mapError KlarApi.submissionError) Adjust.form model.form
            in
            case result of
                Ok () ->
                    let
                        ( modal, mcmd ) =
                            Modal.close model.modal

                        count =
                            case model.target of
                                One _ ->
                                    1

                                Many ids ->
                                    List.length ids

                        text =
                            Ui.pick ctx
                                ("Justeringen er lagret for " ++ Ui.count ctx count ( "person.", "personer." ) ( "person.", "people." ))
                                ("The adjustment is saved for " ++ Ui.count ctx count ( "person.", "personer." ) ( "person.", "people." ))

                        ( refreshed, refreshCmd, outs ) =
                            follow ctx
                                { model | form = Form.markClean state, adjustKeys = keys, modal = modal, notice = Just ( Theme.Success, text ) }
                                (ServerList.mapTable Table.clearSelection model.list)

                        ( again, againCmd, _ ) =
                            follow ctx refreshed (ServerList.refresh refreshed.list)

                        ledgerCmd =
                            case model.shown of
                                Just row ->
                                    fetchLedger ctx row.id

                                Nothing ->
                                    Cmd.none

                        focus =
                            case model.target of
                                One _ ->
                                    Cmd.none

                                Many _ ->
                                    -- the button that opened the dialog goes away with the selection
                                    Klar.focus "balances-notice" NoOp
                    in
                    ( again, Cmd.batch [ focus, Cmd.map FormMsg cmd, Cmd.map ModalMsg mcmd, refreshCmd, againCmd, ledgerCmd, fetchTotals ctx ], outs )

                Err _ ->
                    ( { model | form = state, adjustKeys = keys }, Cmd.map FormMsg cmd, endOf result )

        ExportCsv ->
            case model.last of
                Just request ->
                    ( model, Api.download (String.replace "/api/leave/balances?" "/api/leave/balances/export.csv?" (requestUrl request)), [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, [] )

        NoOp ->
            ( model, Cmd.none, [] )


openAdjust : Model -> Target -> ( Model, Cmd Msg, List Out )
openAdjust model target =
    let
        ( modal, cmd ) =
            case target of
                One _ ->
                    Modal.open "adjust-one" model.modal

                Many _ ->
                    Modal.open "bulk-adjust" model.modal

        -- an adjustment asked for in a dialog opened again is one more
        ( keys, adjustKeys ) =
            KlarApi.newKeys model.keys
    in
    ( { model | modal = modal, keys = keys, adjustKeys = adjustKeys, target = target, form = Form.init Adjust.form |> Form.set Adjust.fields.code (Just "vacation") |> Form.markClean, notice = Nothing }
    , Cmd.map ModalMsg cmd
    , []
    )


endOf : Result Remote.Problem a -> List Out
endOf result =
    if Ui.expired result then
        [ SessionEnded ]

    else
        []


fetchLedger : Context -> Int -> Cmd Msg
fetchLedger ctx id =
    Api.get (Ui.lang ctx) ("/api/leave/ledger?employee=" ++ String.fromInt id) Leave.ledgerDecoder (GotLedger id)


follow : Context -> Model -> ServerList.Step Int BalanceRow -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    ( { model | list = step.state }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (fetch ctx) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ ReplaceQuery (ServerList.toQueryString step.state) ]
    )


requestUrl : ServerList.Request -> String
requestUrl request =
    Api.listUrl "leave/balances" [] request


fetch : Context -> ServerList.Request -> Cmd Msg
fetch ctx request =
    Api.get (Ui.lang ctx) (requestUrl request) answerDecoder (Answered request)


answerDecoder : D.Decoder (ServerList.Answer BalanceRow)
answerDecoder =
    D.map2 (\rows total -> { rows = rows, total = Just total })
        (D.field "items" (D.list Admin.balanceRowDecoder))
        (D.field "total" D.int)



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        lang =
            Ui.lang ctx

        days maybe =
            maybe |> Maybe.map (C.amount lang) |> Maybe.withDefault "-"
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t "Saldo og kontoutskrift" "Balances and ledger")
            , PageHeader.subtitle (ServerList.total model.list |> Maybe.map (\n -> Ui.count ctx n ( "person", "personer" ) ( "person", "people" )) |> Maybe.withDefault "")
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.small, Button.id "export-csv", Button.icon Icon.download, Button.onClick ExportCsv, Button.settings ctx.settings ] (t "Last ned CSV" "Download CSV") ]
            ]
        , case model.notice of
            Just ( tone, text ) ->
                Alert.view [ Alert.tone tone, Alert.polite, Alert.onDismiss DismissNotice, Alert.id "balances-notice", Alert.settings ctx.settings ] text

            Nothing ->
                Html.text ""
        , yearEnd ctx model
        , ServerList.viewTable ListMsg
            ([ Table.rowId Ids.int .id
             , Table.rowLabel .name
             , Table.columns
                [ Table.text (Table.columnId "person") (t "Person" "Person") .name [ Table.minWidth 200 ]
                , Table.text (Table.columnId "number") (t "Nummer" "Number") .number []
                , Table.text (Table.columnId "department") (t "Avdeling" "Department") .department [ Table.minWidth 160 ]
                , Table.text (Table.columnId "vacation") (t "Ferie" "Vacation") (.vacationC >> days) [ Table.alignRight ]
                , Table.text (Table.columnId "care") (t "Omsorg" "Care") (.careC >> days) [ Table.alignRight ]
                ]
             , Table.onRowClick Open
             , Table.searchable
             , Table.searchPlaceholder (t "Søk etter person" "Search by person")
             , Table.pageSizes [ 25, 50, 100 ]
             , Table.settings ctx.settings
             , Table.ariaLabel (t "Saldo" "Balances")
             , Table.emptyState [ EmptyState.title (t "Ingen personer" "No people") ]
             ]
                ++ (if mayAdjust ctx then
                        [ Table.selectable
                        , Table.bulkActions
                            [ Button.view [ Button.small, Button.id "bulk-adjust", Button.icon Icon.edit, Button.onClick AdjustSelected, Button.settings ctx.settings ] (t "Juster valgte" "Adjust selected") ]
                        ]

                    else
                        []
                   )
            )
            model.list
        ]


{-| What the year end would do for the company: per type, the people with days left, what carries over and what is lost.
-}
yearEnd : Context -> Model -> Html Msg
yearEnd ctx model =
    case model.totals of
        Remote.Loaded totals ->
            let
                lang =
                    Ui.lang ctx

                line total =
                    C.kindName lang total.code
                        ++ ": "
                        ++ Ui.count ctx total.people ( "person, ", "personer, " ) ( "person, ", "people, " )
                        ++ C.amount lang total.carryC
                        ++ Ui.pick ctx " overføres, " " carry over, "
                        ++ C.amount lang total.expiredC
                        ++ Ui.pick ctx " faller bort" " are lost"
            in
            if List.isEmpty totals then
                Html.text ""

            else
                Alert.view [ Alert.tone Theme.Info, Alert.id "year-end-totals", Alert.title (Ui.pick ctx "Årsskifte, hvis ingen tar mer fravær" "Year end, if no more leave is taken"), Alert.settings ctx.settings ]
                    (String.join " | " (List.map line totals))

        _ ->
            Html.text ""


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        t =
            Ui.pick ctx

        lang =
            Ui.lang ctx

        v =
            Form.bind lang FormMsg Adjust.form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        who =
            case model.target of
                One _ ->
                    model.shown |> Maybe.map .name |> Maybe.withDefault ""

                Many ids ->
                    Ui.count ctx (List.length ids) ( "person", "personer" ) ( "person", "people" )

        options =
            Remote.Loaded [ Select.option "vacation" (C.kindName lang "vacation"), Select.option "care" (C.kindName lang "care") ]
    in
    [ Drawer.view DrawerMsg
        [ Drawer.medium, Drawer.right, Drawer.settings ctx.settings ]
        model.drawer
        (model.shown |> Maybe.map .name |> Maybe.withDefault "")
        [ Layout.stack [ Layout.gap 4 ]
            [ if mayAdjust ctx then
                Layout.row [ Layout.gap 2 ]
                    [ Button.view [ Button.primary, Button.small, Button.id "adjust-one", Button.icon Icon.edit, Button.onClick AdjustOne, Button.settings ctx.settings ] (t "Juster saldo" "Adjust balance") ]

              else
                Html.text ""
            , Table.view LedgerTableMsg
                [ Table.rowId Ids.int .id
                , Table.rowLabel (\r -> r.effective ++ " " ++ C.ledgerKind lang r.kind)
                , Table.remote model.ledger
                , Table.columns
                    [ Table.text (Table.columnId "effective") (t "Dato" "Date") .effective [ Table.cell (\r -> Html.text (Ui.day ctx r.effective)), Table.minWidth 110 ]
                    , Table.text (Table.columnId "type") (t "Type" "Type") (\r -> C.kindName lang r.code) []
                    , Table.text (Table.columnId "kind") (t "Postering" "Entry") (\r -> C.ledgerKind lang r.kind) [ Table.minWidth 140 ]
                    , Table.text (Table.columnId "amount") (t "Dager" "Days") (\r -> C.amount lang r.amountC) [ Table.alignRight ]
                    , Table.text (Table.columnId "note") (t "Notat" "Note") .note [ Table.minWidth 160 ]
                    ]
                , Table.pageSizes [ 25, 50 ]
                , Table.settings ctx.settings
                , Table.ariaLabel (t "Kontoutskrift" "Ledger")
                , Table.emptyState [ EmptyState.title (t "Ingen posteringer" "No entries") ]
                ]
                model.ledgerTable
            ]
        ]
    , Modal.view ModalMsg
        [ Modal.medium, Modal.busy saving, Modal.onRequestClose (DiscardMsg Discard.request), Modal.settings ctx.settings ]
        model.modal
        (t "Juster saldo: " "Adjust balance: " ++ who)
        [ FormLayout.view [ FormLayout.id "adjustment", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
            [ Form.summary v
            , Form.select v Adjust.fields.code options [ Select.settings ctx.settings ]
            , Form.numberInput v Adjust.fields.amount [ NumberInput.settings ctx.settings ]
            , Form.textInput v Adjust.fields.note [ TextInput.settings ctx.settings ]
            , Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , FormLayout.actions
                [ Layout.spacer
                , Button.view [ Button.secondary, Button.id "adjust-cancel", Button.onClick (DiscardMsg Discard.request), Button.settings ctx.settings ] (t "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "adjust-save", Button.loading saving, Button.settings ctx.settings ] (t "Lagre" "Save")
                ]
            ]
        ]
    , Discard.view ctx DiscardMsg model.discard
    ]
