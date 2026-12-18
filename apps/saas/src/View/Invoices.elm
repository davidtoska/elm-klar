module View.Invoices exposing
    ( DetailProps
    , EditInvoiceForm
    , ListProps
    , NewInvoiceForm
    , editInvoiceForm
    , newInvoiceForm
    , viewDetail
    , viewList
    , viewNewModal
    )

import Html exposing (Html)
import Invoice exposing (CommentRow, HistoryRow, Invoice, OutboxItem)
import Klar.Alert as Alert
import Klar.Api as Api
import Klar.AuditLog as AuditLog
import Klar.Badge as Badge
import Klar.Breadcrumbs as Breadcrumbs
import Klar.Button as Button
import Klar.ButtonGroup as ButtonGroup
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.Entity as Entity
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Money as Money exposing (Money)
import Klar.MoneyInput as MoneyInput
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote(..))
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme exposing (Tone(..))
import Time
import Ui exposing (pick)


type alias NewInvoiceForm =
    { customer : Form.Field String
    , notes : Form.Field String
    , total : Form.Field (Maybe Money)
    , dueDate : Form.Field (Maybe Date)
    }


newInvoiceForm : Form.Form () NewInvoiceForm { customer : String, notes : Maybe String, total : Maybe Money, dueDate : Maybe Date }
newInvoiceForm =
    Spec.define "new-invoice-form"
        NewInvoiceForm
        (\customer notes total dueDate ->
            { customer = customer
            , notes = notes
            , total = total
            , dueDate = dueDate
            }
        )
        |> Spec.with
            (Spec.text "Customer"
                |> Spec.label (\loc -> Locale.pick loc { en = "Customer", nb = "Kunde" })
                |> Spec.required
                |> Spec.serverKey "customer"
            )
        |> Spec.with
            (Spec.text "Notes"
                |> Spec.label (\loc -> Locale.pick loc { en = "Notes", nb = "Notater" })
                |> Spec.serverKey "notes"
            )
        |> Spec.with
            (Spec.money Money.nok "Amount (NOK)"
                |> Spec.label (\loc -> Locale.pick loc { en = "Amount (NOK)", nb = "Beløp (NOK)" })
                |> Spec.serverKey "total"
            )
        |> Spec.with
            (Spec.date "Due date"
                |> Spec.label (\loc -> Locale.pick loc { en = "Due date", nb = "Forfallsdato" })
                |> Spec.serverKey "dueDate"
            )
        |> Spec.build


type alias EditInvoiceForm =
    { customer : Form.Field String
    , notes : Form.Field String
    , total : Form.Field (Maybe Money)
    , dueDate : Form.Field (Maybe Date)
    }


editInvoiceForm : Form.Form () EditInvoiceForm { customer : String, notes : Maybe String, total : Maybe Money, dueDate : Maybe Date }
editInvoiceForm =
    Spec.define "edit-invoice-form"
        EditInvoiceForm
        (\customer notes total dueDate ->
            { customer = customer
            , notes = notes
            , total = total
            , dueDate = dueDate
            }
        )
        |> Spec.with
            (Spec.text "Customer"
                |> Spec.label (\loc -> Locale.pick loc { en = "Customer", nb = "Kunde" })
                |> Spec.required
                |> Spec.serverKey "customer"
            )
        |> Spec.with
            (Spec.text "Notes"
                |> Spec.label (\loc -> Locale.pick loc { en = "Notes", nb = "Notater" })
                |> Spec.serverKey "notes"
            )
        |> Spec.with
            (Spec.money Money.nok "Amount (NOK)"
                |> Spec.label (\loc -> Locale.pick loc { en = "Amount (NOK)", nb = "Beløp (NOK)" })
                |> Spec.serverKey "total"
            )
        |> Spec.with
            (Spec.date "Due date"
                |> Spec.label (\loc -> Locale.pick loc { en = "Due date", nb = "Forfallsdato" })
                |> Spec.serverKey "dueDate"
            )
        |> Spec.build


type alias ListProps msg =
    { settings : Settings
    , tenantName : String
    , table : Table.State Int
    , tableMsg : Table.Msg -> msg
    , outboxTable : Table.State Int
    , outboxTableMsg : Table.Msg -> msg
    , invoices : Remote (Api.Page Invoice)
    , outbox : Remote (Api.Page OutboxItem)
    , onOpenNew : msg
    , onRetryInvoices : msg
    , onRetryOutbox : msg
    }


type alias DetailProps msg =
    { settings : Settings
    , invoiceId : Int
    , invoice : Remote Invoice
    , history : Remote (List HistoryRow)
    , comments : Remote (List CommentRow)
    , editForm : Form.State ()
    , editFormMsg : Form.Msg -> msg
    , tabs : Tabs.State String
    , tabsMsg : Tabs.Msg String -> msg
    , conflict : Maybe { base : Invoice, yours : Invoice.InvoiceFields, theirs : Invoice }
    , conflictState : ConflictResolver.State
    , conflictMsg : ConflictResolver.Msg -> msg
    , commentDraft : String
    , commentSaving : Bool
    , transitioning : Bool
    , archiving : Bool
    , onTransition : String -> msg
    , onArchive : Int -> Int -> msg
    , onRestore : Int -> Int -> msg
    , onSaveEdit : msg
    , onApplyConflict : List ( String, Maybe String ) -> msg
    , onDismissConflict : msg
    , onCommentInput : String -> msg
    , onPostComment : msg
    , onRetryDetail : msg
    , onRetryHistory : msg
    , onRetryComments : msg
    }


invoiceIds : Ids.Ids Int
invoiceIds =
    Ids.int


outboxIds : Ids.Ids Int
outboxIds =
    Ids.int


auditIds : Ids.Ids Int
auditIds =
    Ids.int


fieldIds : Ids.Ids String
fieldIds =
    Ids.string


statusToneAndLabel : Settings -> String -> ( Tone, String )
statusToneAndLabel settings raw =
    case String.toLower (String.trim raw) of
        "draft" ->
            ( Neutral, pick settings "Draft" "Utkast" )

        "sent" ->
            ( Info, pick settings "Sent" "Sendt" )

        "paid" ->
            ( Success, pick settings "Paid" "Betalt" )

        "void" ->
            ( Danger, pick settings "Void" "Kreditert" )

        _ ->
            ( Neutral, raw )


viewList : ListProps msg -> Html msg
viewList props =
    let
        locale =
            Settings.locale props.settings

        pageRemote =
            Remote.map .items props.invoices

        totalCount =
            props.invoices |> Remote.toMaybe |> Maybe.map .total

        cols =
            [ Table.link (Table.columnId "number")
                (pick props.settings "Number" "Nummer")
                { text = \inv -> inv.fields.number
                , target = \inv -> Link.internal ("#/invoices/" ++ String.fromInt inv.meta.id)
                }
                []
            , Entity.column locale Invoice.customerField
            , Entity.column locale Invoice.totalField
            , Entity.column locale Invoice.dueDateField
            , Table.status (Table.columnId "status")
                (pick props.settings "Status" "Status")
                (\inv -> statusToneAndLabel props.settings (Maybe.withDefault "draft" inv.meta.status))
                [ Table.unsortable ]
            ]
    in
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Invoices" "Fakturaer")
            , PageHeader.subtitle props.tenantName
            , PageHeader.actions
                [ Link.view
                    [ Link.id "export-invoices-csv-link"
                    , Link.settings props.settings
                    , Link.icon Icon.download
                    ]
                    (Link.serverFile { url = Invoice.exportUrl, fileName = "invoices.csv" })
                    (pick props.settings "Export CSV" "Eksporter CSV")
                , Button.view
                    [ Button.id "new-invoice-btn"
                    , Button.primary
                    , Button.icon Icon.plus
                    , Button.settings props.settings
                    , Button.onClick props.onOpenNew
                    ]
                    (pick props.settings "New invoice" "Ny faktura")
                ]
            ]
        , Card.view [ Card.id "invoices-card" ]
            [ Table.view props.tableMsg
                [ Table.ariaLabel (pick props.settings "Invoices" "Fakturaer")
                , Table.settings props.settings
                , Table.rowId invoiceIds (.meta >> .id)
                , Table.rowLabel (.fields >> .number)
                , Table.columns cols
                , Table.remote pageRemote
                , Table.server { total = totalCount }
                , Table.searchable
                , Table.onRetry props.onRetryInvoices
                ]
                props.table
            ]
        , Card.view
            [ Card.title (pick props.settings "Transactional Outbox" "Transaksjonell utboks")
            , Card.id "outbox-card"
            ]
            [ Table.view props.outboxTableMsg
                [ Table.ariaLabel (pick props.settings "Outbox emails" "Utboks-e-poster")
                , Table.settings props.settings
                , Table.rowId outboxIds .id
                , Table.rowLabel .subject
                , Table.columns
                    [ Table.text (Table.columnId "recipient") (pick props.settings "Recipient" "Mottaker") .recipient []
                    , Table.text (Table.columnId "subject") (pick props.settings "Subject" "Emne") .subject []
                    , Table.status (Table.columnId "outboxStatus")
                        (pick props.settings "Status" "Status")
                        (\row -> outboxStatusBadge props.settings row.status)
                        []
                    ]
                , Table.remote (Remote.map .items props.outbox)
                , Table.unpaged
                , Table.onRetry props.onRetryOutbox
                ]
                props.outboxTable
            ]
        ]


viewNewModal :
    { settings : Settings
    , modal : Modal.State
    , modalMsg : Modal.Msg -> msg
    , form : Form.State ()
    , formMsg : Form.Msg -> msg
    , onSubmit : msg
    , onCancel : msg
    }
    -> Overlay.Overlay msg
viewNewModal props =
    let
        locale =
            Settings.locale props.settings

        spec =
            newInvoiceForm

        f =
            Form.fields spec

        bound =
            Form.bind locale props.formMsg spec props.form

        busy =
            Submission.status (Form.submission props.form) == FormLayout.Submitting
    in
    Modal.view props.modalMsg
        [ Modal.settings props.settings
        , Modal.medium
        , Modal.busy busy
        , Modal.onRequestClose props.onCancel
        , Modal.footer
            [ Button.view
                [ Button.settings props.settings
                , Button.disabled busy
                , Button.onClick props.onCancel
                ]
                (pick props.settings "Cancel" "Avbryt")
            , Button.view
                [ Button.id "save-new-invoice"
                , Button.primary
                , Button.loading busy
                , Button.settings props.settings
                , Button.onClick props.onSubmit
                ]
                (pick props.settings "Create invoice" "Opprett faktura")
            ]
        ]
        props.modal
        (pick props.settings "New invoice" "Ny faktura")
        [ FormLayout.view
            [ FormLayout.id "new-invoice-form-layout"
            , FormLayout.settings props.settings
            , FormLayout.onSubmit props.onSubmit
            ]
            [ Form.summary bound
            , Submission.view [ FormLayout.settings props.settings, FormLayout.onRetry props.onSubmit ] (Form.submission props.form)
            , Form.textInput bound f.customer [ TextInput.settings props.settings ]
            , Form.moneyInput bound f.total [ MoneyInput.settings props.settings ]
            , Form.datePicker bound f.dueDate [ DatePicker.settings props.settings ]
            , Form.textArea bound f.notes [ TextArea.settings props.settings ]
            ]
        ]


outboxStatusBadge : Settings -> String -> ( Tone, String )
outboxStatusBadge settings raw =
    case String.toLower (String.trim raw) of
        "sent" ->
            ( Success, pick settings "Sent" "Sendt" )

        "delivered" ->
            ( Success, pick settings "Delivered" "Levert" )

        "failed" ->
            ( Danger, pick settings "Failed" "Feilet" )

        "dead" ->
            ( Danger, pick settings "Dead letter" "Feilet permanent" )

        "pending" ->
            ( Warning, pick settings "Pending" "Venter" )

        "sending" ->
            ( Info, pick settings "Sending" "Sender" )

        _ ->
            ( Neutral, raw )


viewDetail : DetailProps msg -> Html msg
viewDetail props =
    let
        loaded =
            Remote.toMaybe props.invoice

        headerTitle =
            loaded
                |> Maybe.map (.fields >> .number)
                |> Maybe.withDefault (pick props.settings ("Invoice #" ++ String.fromInt props.invoiceId) ("Faktura #" ++ String.fromInt props.invoiceId))

        currentStatus =
            loaded
                |> Maybe.andThen (.meta >> .status)
                |> Maybe.withDefault "draft"

        actionButtons =
            case loaded of
                Nothing ->
                    []

                Just inv ->
                    if Entity.isArchived inv then
                        [ Button.view
                            [ Button.id "invoice-restore-btn"
                            , Button.primary
                            , Button.loading props.archiving
                            , Button.settings props.settings
                            , Button.onClick (props.onRestore inv.meta.id inv.meta.version)
                            ]
                            (pick props.settings "Restore invoice" "Gjenopprett faktura")
                        ]

                    else
                        let
                            archiveBtn =
                                Button.view
                                    [ Button.id "invoice-archive-btn"
                                    , Button.loading props.archiving
                                    , Button.settings props.settings
                                    , Button.onClick (props.onArchive inv.meta.id inv.meta.version)
                                    ]
                                    (pick props.settings "Archive" "Arkiver")
                        in
                        case String.toLower currentStatus of
                            "draft" ->
                                [ ButtonGroup.view []
                                    (pick props.settings "Workflow actions" "Arbeidsflythandlinger")
                                    [ Button.view
                                        [ Button.id "invoice-send-btn"
                                        , Button.primary
                                        , Button.loading props.transitioning
                                        , Button.settings props.settings
                                        , Button.onClick (props.onTransition "send")
                                        ]
                                        (pick props.settings "Send invoice" "Send faktura")
                                    , Button.view
                                        [ Button.id "invoice-void-btn"
                                        , Button.danger
                                        , Button.ariaDisabled props.transitioning
                                        , Button.settings props.settings
                                        , Button.onClick (props.onTransition "void")
                                        ]
                                        (pick props.settings "Void" "Krediter")
                                    ]
                                , archiveBtn
                                ]

                            "sent" ->
                                [ Button.view
                                    [ Button.id "invoice-pay-btn"
                                    , Button.primary
                                    , Button.loading props.transitioning
                                    , Button.settings props.settings
                                    , Button.onClick (props.onTransition "pay")
                                    ]
                                    (pick props.settings "Mark paid" "Marker som betalt")
                                , archiveBtn
                                ]

                            _ ->
                                [ archiveBtn ]
    in
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.breadcrumbs
                (Breadcrumbs.viewStatic
                    [ Breadcrumbs.settings props.settings
                    , Breadcrumbs.items
                        [ Breadcrumbs.link { label = pick props.settings "Invoices" "Fakturaer", href = "#/invoices" }
                        , Breadcrumbs.text headerTitle
                        ]
                    ]
                )
            , PageHeader.title headerTitle
            , PageHeader.badges
                (case loaded of
                    Just inv ->
                        if Entity.isArchived inv then
                            [ Ui.statusBadge props.settings currentStatus
                            , Badge.view [ Badge.settings props.settings, Badge.tone Warning ] (pick props.settings "Archived" "Arkivert")
                            ]

                        else
                            [ Ui.statusBadge props.settings currentStatus ]

                    Nothing ->
                        [ Badge.view [ Badge.settings props.settings, Badge.tone Neutral ] "..." ]
                )
            , PageHeader.actions actionButtons
            ]
        , viewConflictCard props
        , Tabs.view props.tabsMsg
            [ Tabs.ariaLabel (pick props.settings "Invoice sections" "Faktura-faner")
            , Tabs.settings props.settings
            , Tabs.tabs
                [ Tabs.tab "overview" (pick props.settings "Overview & Edit" "Oversikt og redigering")
                    |> Tabs.withPanel (\_ -> viewOverviewTab props)
                , Tabs.tab "history" (pick props.settings "History" "Historikk")
                    |> Tabs.withPanel (\_ -> viewHistoryTab props)
                , Tabs.tab "comments" (pick props.settings "Comments" "Kommentarer")
                    |> Tabs.withPanel (\_ -> viewCommentsTab props)
                ]
            ]
            props.tabs
        ]


viewConflictCard : DetailProps msg -> Html msg
viewConflictCard props =
    case props.conflict of
        Nothing ->
            Html.text ""

        Just c ->
            let
                conflictFields =
                    [ ConflictResolver.field "customer"
                        (pick props.settings "Customer" "Kunde")
                        { base = Just c.base.fields.customer
                        , yours = Just c.yours.customer
                        , theirs = Just c.theirs.fields.customer
                        }
                    , ConflictResolver.field "dueDate"
                        (pick props.settings "Due date" "Forfallsdato")
                        { base = Maybe.map Date.toIso c.base.fields.dueDate
                        , yours = Maybe.map Date.toIso c.yours.dueDate
                        , theirs = Maybe.map Date.toIso c.theirs.fields.dueDate
                        }
                    , ConflictResolver.field "notes"
                        (pick props.settings "Notes" "Notater")
                        { base = c.base.fields.notes
                        , yours = c.yours.notes
                        , theirs = c.theirs.fields.notes
                        }
                    , ConflictResolver.fieldWith (Money.toString (Settings.locale props.settings))
                        "total"
                        (pick props.settings "Total" "Sum")
                        { base = Just c.base.fields.total
                        , yours = Just c.yours.total
                        , theirs = Just c.theirs.fields.total
                        }
                    ]
            in
            Card.view [ Card.title (pick props.settings "Concurrent Edit Conflict (409)" "Redigeringskonflikt (409)"), Card.id "invoice-conflict-card" ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ Alert.view [ Alert.settings props.settings, Alert.tone Warning, Alert.onDismiss props.onDismissConflict ]
                        (pick props.settings "Someone else saved a newer version while you were editing. Choose which values to keep." "Noen andre lagret en nyere versjon mens du redigerte. Velg hvilke verdier som skal beholdes.")
                    , ConflictResolver.view props.conflictMsg
                        [ ConflictResolver.settings props.settings
                        , ConflictResolver.onApply props.onApplyConflict
                        ]
                        { label = pick props.settings "Resolve invoice conflicts" "Løs fakturakonflikter"
                        , ids = fieldIds
                        , fields = Loaded conflictFields
                        }
                        props.conflictState
                    ]
                ]


viewOverviewTab : DetailProps msg -> Html msg
viewOverviewTab props =
    let
        locale =
            Settings.locale props.settings

        spec =
            editInvoiceForm

        f =
            Form.fields spec

        bound =
            Form.bind locale props.editFormMsg spec props.editForm

        busy =
            Submission.status (Form.submission props.editForm) == FormLayout.Submitting
    in
    Layout.stack [ Layout.gap 4 ]
        [ Card.view [ Card.title (pick props.settings "Details" "Detaljer") ]
            (RemoteView.view
                [ RemoteView.settings props.settings
                , RemoteView.onRetry props.onRetryDetail
                , RemoteView.loadingLabel (pick props.settings "Loading invoice" "Laster faktura")
                ]
                props.invoice
                (\inv ->
                    [ DescriptionList.view [ DescriptionList.settings props.settings, DescriptionList.columns 2 ]
                        [ DescriptionList.text (pick props.settings "Number" "Nummer") inv.fields.number
                        , DescriptionList.text (pick props.settings "Customer" "Kunde") inv.fields.customer
                        , DescriptionList.text (pick props.settings "Total" "Sum") (Money.toString locale inv.fields.total)
                        , DescriptionList.text (pick props.settings "Version" "Versjon") ("v" ++ String.fromInt inv.meta.version)
                        , DescriptionList.maybe (pick props.settings "Due date" "Forfallsdato") (Maybe.map Date.toIso inv.fields.dueDate)
                        , DescriptionList.maybe (pick props.settings "Created by" "Opprettet av") inv.meta.createdBy
                        , DescriptionList.maybe (pick props.settings "Notes" "Notater") inv.fields.notes
                            |> DescriptionList.fullWidth
                        ]
                    ]
                )
            )
        , Card.view [ Card.title (pick props.settings "Edit invoice" "Rediger faktura"), Card.id "invoice-edit-card" ]
            [ FormLayout.view
                [ FormLayout.id "edit-invoice-form-layout"
                , FormLayout.settings props.settings
                , FormLayout.onSubmit props.onSaveEdit
                ]
                [ Form.summary bound
                , Submission.view [ FormLayout.settings props.settings, FormLayout.onRetry props.onSaveEdit ] (Form.submission props.editForm)
                , Form.textInput bound f.customer [ TextInput.settings props.settings ]
                , Form.moneyInput bound f.total [ MoneyInput.settings props.settings ]
                , Form.datePicker bound f.dueDate [ DatePicker.settings props.settings ]
                , Form.textArea bound f.notes [ TextArea.settings props.settings ]
                , FormLayout.actions
                    [ Button.view
                        [ Button.id "save-edit-invoice"
                        , Button.primary
                        , Button.loading busy
                        , Button.settings props.settings
                        , Button.onClick props.onSaveEdit
                        ]
                        (pick props.settings "Save changes" "Lagre endringer")
                    ]
                ]
            ]
        ]


viewHistoryTab : DetailProps msg -> Html msg
viewHistoryTab props =
    let
        toAuditEntry row =
            AuditLog.entry
                { id = row.id
                , actor = row.actor
                , action = row.action
                , at = Date.posixFromIso row.at |> Maybe.withDefault (Time.millisToPosix 0)
                }
                |> AuditLog.withDetail row.summary
    in
    Card.view [ Card.title (pick props.settings "Field history" "Endringshistorikk") ]
        [ AuditLog.view
            [ AuditLog.settings props.settings
            , AuditLog.onRetry props.onRetryHistory
            ]
            { label = pick props.settings "Invoice audit trail" "Faktura-revisjonslogg"
            , ids = auditIds
            , entries = Remote.map (List.map toAuditEntry) props.history
            }
        ]


viewCommentsTab : DetailProps msg -> Html msg
viewCommentsTab props =
    Card.view [ Card.title (pick props.settings "Comments" "Kommentarer") ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Layout.row [ Layout.gap 2, Layout.alignEnd ]
                [ Layout.container [ Layout.grow ]
                    [ TextInput.view
                        [ TextInput.id "invoice-comment-input"
                        , TextInput.label (pick props.settings "Add internal comment" "Legg til intern kommentar")
                        , TextInput.value props.commentDraft
                        , TextInput.onInput props.onCommentInput
                        , TextInput.settings props.settings
                        ]
                    ]
                , Button.view
                    [ Button.id "post-comment-btn"
                    , Button.primary
                    , Button.loading props.commentSaving
                    , Button.settings props.settings
                    , Button.onClick props.onPostComment
                    ]
                    (pick props.settings "Post" "Publiser")
                ]
            , RemoteView.view
                [ RemoteView.settings props.settings
                , RemoteView.onRetry props.onRetryComments
                , RemoteView.loadingLabel (pick props.settings "Loading comments" "Laster kommentarer")
                ]
                props.comments
                (\items ->
                    [ ListItem.list
                        [ ListItem.settings props.settings
                        , ListItem.ariaLabel (pick props.settings "Comments" "Kommentarer")
                        , ListItem.bordered
                        ]
                        (List.map
                            (\c ->
                                ListItem.view
                                    [ ListItem.secondary c.body
                                    , ListItem.meta c.createdAt
                                    ]
                                    c.authorName
                            )
                            items
                        )
                    ]
                )
                |> Layout.stack [ Layout.gap 0 ]
            ]
        ]
