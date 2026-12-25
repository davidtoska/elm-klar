module Page.JournalEntry exposing (Model, Msg, init, overlays, update, view)

{-| A journal entry (screen 7): the facts, the lines with the amounts in the entry's currency and
in NOK beside them, the lines the server generated marked, the link to the reversal, the audit
trail, and (for a user who may) the form that reverses it. The server refuses a reversal by the
entry's own author unless the user is an administrator, and the reason is shown on the form.
-}

import Api
import Api.Journal
import Copy
import Copy.Journal as Words
import Copy.Lists as Lists
import Copy.Reports as Reports
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Ui exposing (Effect(..))


type alias Fields =
    { date : Form.Field (Maybe Date.Date)
    , reason : Form.Field String
    }


type alias Values =
    { date : Date.Date
    , reason : String
    }


form : Form.Form () Fields Values
form =
    Spec.define "reverse" Fields Values
        |> Spec.with (Spec.date "Date" |> Spec.required |> Spec.label Words.date)
        |> Spec.with (Spec.text "Reason" |> Spec.required |> Spec.rules [ Validate.maxLength 150 ] |> Spec.label Words.reason)
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { id : Int
    , entry : Remote Api.Journal.Entry
    , table : Table.State Int
    , form : Form.State ()
    , confirm : ConfirmDialog.State
    , keys : Api.Keys
    }


type Msg
    = GotEntry (Result Api.Failure Api.Journal.Entry)
    | Reload
    | TableMsg Table.Msg
    | FormMsg Form.Msg
    | Ask
    | Cancel
    | DialogMsg ConfirmDialog.Msg
    | Reverse
    | Reversed Submission.Ticket (Result Api.Failure Api.Journal.Entry)
    | NoOp


init : String -> Settings -> Int -> ( Model, Cmd Msg )
init seed settings id =
    ( { id = id
      , entry = Remote.NotAsked |> Remote.refresh
      , table = Table.init "entry-lines"
      , form =
            Form.init form
                |> (case Settings.today settings of
                        Just today ->
                            Form.set fields.date (Just today)

                        Nothing ->
                            identity
                   )
                |> Form.markClean
      , confirm = ConfirmDialog.init "entry-reverse-dialog"
      , keys = Api.initKeys seed
      }
    , load id
    )


load : Int -> Cmd Msg
load id =
    Ui.get ("/api/journal/" ++ String.fromInt id) Api.Journal.entryDecoder GotEntry


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, NoEffect )

        GotEntry result ->
            let
                ( entry, effect ) =
                    Ui.settle model.entry result
            in
            ( { model | entry = entry }, Cmd.none, effect )

        Reload ->
            ( { model | entry = Remote.refresh model.entry }
            , Cmd.batch [ load model.id, Klar.focus "entry-body" NoOp ]
            , NoEffect
            )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect )

        Ask ->
            let
                -- only to learn whether the form can be sent; it is sent, with its ticket, on Reverse
                attempt =
                    Form.submit (Settings.locale settings) form model.form
            in
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                ( model, Cmd.none, NoEffect )

            else if attempt.request == Nothing then
                ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, NoEffect )

            else
                -- klar-lint: verified Ui.formFrame gives its save button the id "<form id>-save"
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.open "reverse-form-save" (ConfirmDialog.clearFailure model.confirm)
                in
                ( { model | confirm = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        Cancel ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.confirm
                in
                ( { model | confirm = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        Reverse ->
            if ConfirmDialog.isBusy model.confirm || Submission.status (Form.submission model.form) == FormLayout.Submitting then
                -- a second confirm while the first is in flight changes nothing
                ( model, Cmd.none, NoEffect )

            else
                let
                    attempt =
                        Form.submit (Settings.locale settings) form model.form

                    ( key, keys ) =
                        Api.takeKey model.keys

                    send r =
                        Api.requestIn (Settings.locale settings)
                            { method = "POST"
                            , path = "/api/journal/" ++ String.fromInt model.id ++ "/reverse"
                            , key = key
                            , body =
                                Just
                                    (Encode.object
                                        [ ( "date", Encode.string (Date.toIso r.values.date) )
                                        , ( "reason", Encode.string r.values.reason )
                                        ]
                                    )
                            , decoder = Api.Journal.entryDecoder
                            , toMsg = Reversed r.ticket
                            }
                in
                case attempt.request of
                    Just _ ->
                        ( { model | form = attempt.state, keys = keys, confirm = ConfirmDialog.setBusy model.confirm }
                        , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
                        , NoEffect
                        )

                    Nothing ->
                        -- the form is not valid: its messages show once the dialog is gone
                        let
                            ( dialog, dialogCmd ) =
                                ConfirmDialog.close model.confirm
                        in
                        ( { model | form = attempt.state, confirm = dialog }
                        , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Cmd.map DialogMsg dialogCmd ]
                        , NoEffect
                        )

        Reversed ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> Words.saved (Settings.locale settings)) |> Result.mapError Api.submissionError)
                        form
                        model.form

                keys =
                    Api.settleKey result model.keys

                ( dialog, dialogCmd ) =
                    ConfirmDialog.close model.confirm
            in
            case result of
                Ok reversal ->
                    ( { model | form = Form.markClean state, keys = keys, confirm = dialog }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DialogMsg dialogCmd ]
                    , GoTo (Route.href (Route.JournalDetail reversal.id))
                    )

                Err failure ->
                    -- the dialog goes away so the form shows the server's reason beside the field
                    ( { model | form = state, keys = keys, confirm = dialog }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DialogMsg dialogCmd ]
                    , Ui.unauthorized failure
                    )



-- VIEW


{-| The amounts are what the table is for, so all its columns fit beside the menu at 1280 px: only
the account shares the space that is left (columns that share get equal parts), and the memo has a
column when a line has one.
-}
lineColumns : Settings -> Bool -> List Api.Journal.EntryLine -> List (Table.Column Api.Journal.EntryLine Msg)
lineColumns settings foreign lines =
    let
        locale =
            Settings.locale settings

        memos =
            List.any (\l -> l.memo /= "") lines

        ( accountWidth, memoWidth ) =
            if foreign && memos then
                ( 170, 110 )

            else
                ( 240, 200 )
    in
    [ Table.text (Table.columnId "account") (Words.account locale) (accountText locale) [ Table.minWidth accountWidth, Table.unsortable, Table.cell (accountCell settings) ] ]
        ++ (if memos then
                [ Table.text (Table.columnId "memo") (Words.memo locale) (Ui.memo locale) [ Table.width memoWidth, Table.unsortable ] ]

            else
                []
           )
        ++ [ Table.text (Table.columnId "vat") (Words.vatCode locale) .vatCode [ Table.width 90, Table.unsortable ]
           , Table.money (Table.columnId "debit") (Words.debit locale) .debit [ Table.unsortable, Table.footerSum ]
           , Table.money (Table.columnId "credit") (Words.credit locale) .credit [ Table.unsortable, Table.footerSum ]
           ]
        ++ (if foreign then
                [ Table.money (Table.columnId "baseDebit") (Words.debitBase locale) .baseDebit [ Table.unsortable, Table.footerSum ]
                , Table.money (Table.columnId "baseCredit") (Words.creditBase locale) .baseCredit [ Table.unsortable, Table.footerSum ]
                ]

            else
                []
           )


accountText : Locale -> Api.Journal.EntryLine -> String
accountText locale l =
    l.accountCode ++ " " ++ Locale.pick locale { nb = l.accountNameNb, en = l.accountName }


accountCell : Settings -> Api.Journal.EntryLine -> Html Msg
accountCell settings l =
    Layout.row [ Layout.gap 2, Layout.alignCenter ]
        [ Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.AccountDetail l.accountId))) (accountText (Settings.locale settings) l)
        , if l.generated then
            Badge.view [ Badge.tone Theme.Info, Badge.settings settings ] (Words.generated (Settings.locale settings))

          else
            Html.text ""
        ]


view : Settings -> List String -> Model -> Html Msg
view settings permissions model =
    let
        locale =
            Settings.locale settings

        entry =
            Remote.toMaybe model.entry

        foreign =
            entry |> Maybe.map (\e -> e.currency /= "NOK") |> Maybe.withDefault False
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = entry |> Maybe.map .number |> Maybe.withDefault (Words.entryTitle locale)
            , subtitle = entry |> Maybe.map (Ui.memo locale) |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Journal, Copy.journal locale )
            , actions =
                case entry of
                    Just e ->
                        if Ui.roleOf permissions "journal.post" then
                            [ Button.view
                                [ Button.secondary
                                , Button.id "copy-to-new"
                                , Button.href (Link.internal (Route.href Route.JournalNew ++ "?copy=" ++ String.fromInt e.id))
                                , Button.settings settings
                                ]
                                (Words.copyToNew locale)
                            ]

                        else
                            []

                    Nothing ->
                        []
            , badges =
                case entry of
                    Just e ->
                        [ statusBadge settings e.status ]

                    Nothing ->
                        []
            }
        , Card.view [ Card.title (Words.details locale), Card.headingLevel 2, Card.id "entry-body" ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                model.entry
                (\e -> [ details settings e ])
            )
        , Card.view [ Card.title (Words.lines locale), Card.headingLevel 2 ]
            [ Table.view TableMsg
                [ Table.ariaLabel (Words.lines locale)
                , Table.settings settings
                , Table.columns (lineColumns settings foreign (entry |> Maybe.map .lines |> Maybe.withDefault []))
                , Table.rowId Ids.int .id
                , Table.remote (Remote.map .lines model.entry)
                , Table.onRetry Reload
                ]
                model.table
            , if List.any .generated (entry |> Maybe.map .lines |> Maybe.withDefault []) then
                Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (Words.generatedHint locale)

              else
                Html.text ""
            ]
        , case entry of
            Just e ->
                if Ui.roleOf permissions "journal.reverse" && e.status == "posted" && e.reversesId == Nothing && e.source == "manual" then
                    viewReverse settings model

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , Card.view [ Card.title (Words.auditTrail locale), Card.headingLevel 2 ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                model.entry
                (\e -> [ Ui.trail settings (Words.auditTrail locale) e.trail ])
            )
        ]


statusBadge : Settings -> String -> Html msg
statusBadge settings status =
    let
        locale =
            Settings.locale settings
    in
    if status == "posted" then
        Badge.view [ Badge.tone Theme.Success, Badge.settings settings ] (Lists.posted locale)

    else
        Badge.view [ Badge.tone Theme.Warning, Badge.settings settings ] (Lists.reversed locale)


details : Settings -> Api.Journal.Entry -> Html Msg
details settings e =
    let
        locale =
            Settings.locale settings

        entryLink id number =
            Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.JournalDetail id))) number
    in
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
        ([ DescriptionList.text (Words.date locale) (Ui.date settings e.date)
         , DescriptionList.text (Words.memo locale) (Ui.memo locale e)
         , DescriptionList.text (Lists.currency locale) e.currency
         ]
            ++ (if e.currency == "NOK" then
                    []

                else
                    [ DescriptionList.text (Words.rate locale) (Ui.rate settings e.ratePpm ++ " NOK") ]
               )
            ++ [ DescriptionList.text (Lists.amountIn locale e.currency) (Ui.money settings e.total)
               , DescriptionList.text (Words.baseTotal locale) (Ui.money settings e.baseTotal)
               , DescriptionList.html (Words.period locale) (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.PeriodDetail e.periodId))) (e.period ++ " (" ++ periodStatusWord locale e.periodStatus ++ ")"))
               , sourceItem settings locale e
               , DescriptionList.text (Lists.createdBy locale) e.createdBy
               ]
            ++ (case ( e.reversesId, e.reversedById ) of
                    ( Just id, _ ) ->
                        [ DescriptionList.html (Words.reversesEntry locale) (entryLink id e.reversesNumber) ]

                    ( _, Just id ) ->
                        [ DescriptionList.html (Words.reversedBy locale) (entryLink id e.reversedByNumber) ]

                    _ ->
                        []
               )
            ++ (if e.bankAccountId > 0 then
                    [ DescriptionList.html (Words.bankLine locale)
                        (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.Reconcile e.bankAccountId))) e.bankLine)
                    ]

                else
                    []
               )
        )


viewReverse : Settings -> Model -> Html Msg
viewReverse settings model =
    let
        locale : Locale
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (Words.reverseEntry locale), Card.headingLevel 2, Card.id "entry-reverse" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (Words.reverseHint locale)
            , Ui.formFrame settings
                { id = "reverse-form"
                , form = form
                , state = model.form
                , toMsg = FormMsg
                , onSave = Ask
                , saveLabel = Words.reverseEntry locale
                , cancel = Nothing
                , body =
                    \bound f ->
                        [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                            [ Form.datePicker bound f.date [ DatePicker.settings settings ]
                            , Form.textInput bound f.reason [ TextInput.settings settings ]
                            ]
                        ]
                }
            ]
        ]


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.message (Words.reverseConfirmBody locale)
        , ConfirmDialog.confirmLabel (Words.reverseConfirmLabel locale)
        , ConfirmDialog.cancelLabel (Copy.cancel locale)
        , ConfirmDialog.onConfirm Reverse
        , ConfirmDialog.onCancel Cancel
        , ConfirmDialog.settings settings
        ]
        model.confirm
        (Words.reverseConfirmTitle locale (Remote.toMaybe model.entry |> Maybe.map .number |> Maybe.withDefault ""))
    ]


{-| The source of an entry; an invoice or credit note posting links to the document.
-}
sourceItem : Settings -> Locale -> Api.Journal.Entry -> DescriptionList.Item msg
sourceItem settings locale e =
    case ( e.source, e.sourceId ) of
        ( "invoice", Just id ) ->
            DescriptionList.html (Words.source locale) (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.InvoiceDetail id))) (Words.sourceName locale e.source))

        ( "writeoff", Just id ) ->
            DescriptionList.html (Words.source locale) (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.InvoiceDetail id))) (Words.sourceName locale e.source))

        ( "credit_note", Just id ) ->
            DescriptionList.html (Words.source locale) (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.InvoiceDetail id))) (Words.sourceName locale e.source))

        _ ->
            DescriptionList.text (Words.source locale) (Words.sourceName locale e.source)


periodStatusWord : Locale -> String -> String
periodStatusWord locale status =
    case status of
        "open" ->
            Reports.periodOpen locale

        "closing" ->
            Reports.periodClosing locale

        _ ->
            Reports.periodClosed locale
