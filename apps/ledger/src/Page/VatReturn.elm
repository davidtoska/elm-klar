module Page.VatReturn exposing (Model, Msg, init, overlays, update, view)

{-| The VAT return of one term (screen 22): one row per VAT code with basis and tax, grouped as
sales, purchases and reverse charge; the reconciliation box; the lines behind a row; and
"File return" in a `ConfirmDialog` that asks for the term label to be typed. A filed term can be
reopened for correction with a reason; the filed revisions are listed, and a `Diff` shows what changed
(`Page.VatRevisions`). Ledger submits nothing to
an authority and the page says so.
-}

import Api
import Api.Vat exposing (LineList, Return, Row)
import Copy.Statements as S
import Copy.Vat as V
import Html exposing (Html)
import Html.Attributes as Attributes
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.StatementKit as Kit
import Page.VatRevisions as Revisions
import Route
import Ui exposing (Effect(..))


type alias Model =
    { term : String
    , ret : Remote Return
    , table : Table.State String
    , code : String
    , lines : Remote LineList
    , lineTable : Table.State Int
    , dialog : ConfirmDialog.State
    , asking : Asking
    , reason : String
    , reasonError : Maybe String
    , revisions : Table.State Int
    , keys : Api.Keys
    , print : Bool
    }


type Asking
    = ToFile
    | ToReopen


type Msg
    = Got (Result Api.Failure Return)
    | GotLines (Result Api.Failure LineList)
    | Reload
    | TableMsg Table.Msg
    | LineTableMsg Table.Msg
    | ShowCode String
    | Ask Asking
    | ReasonChanged String
    | RevisionsMsg Table.Msg
    | Cancel
    | Confirm
    | DialogMsg ConfirmDialog.Msg
    | Filed (Result Api.Failure Return)
    | PrintClicked


init : String -> Bool -> String -> ( Model, Cmd Msg )
init seed print term =
    ( { term = term
      , ret = Remote.NotAsked |> Remote.refresh
      , table = Table.init "vat-return"
      , code = ""
      , lines = Remote.NotAsked
      , lineTable = Table.init "vat-lines"
      , dialog = ConfirmDialog.init "vat-file-dialog"
      , asking = ToFile
      , reason = ""
      , reasonError = Nothing
      , revisions = Table.init "vat-revisions-table"
      , keys = Api.initKeys (seed ++ "-vat")
      , print = print
      }
    , load term
    )


load : String -> Cmd Msg
load term =
    Ui.get ("/api/vat/terms/" ++ term) Api.Vat.returnDecoder Got


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        Got result ->
            let
                ( ret, effect ) =
                    Ui.settle model.ret result
            in
            ( { model | ret = ret }, Cmd.none, effect )

        GotLines result ->
            let
                ( lines, effect ) =
                    Ui.settle model.lines result
            in
            ( { model | lines = lines }, Cmd.none, effect )

        PrintClicked ->
            ( model, Cmd.none, PrintDocument )

        Reload ->
            ( { model | ret = Remote.refresh model.ret }, load model.term, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        LineTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.lineTable
            in
            ( { model | lineTable = table }, Cmd.map LineTableMsg cmd, NoEffect )

        ShowCode code ->
            ( { model | code = code, lines = Remote.NotAsked |> Remote.refresh }
            , Ui.get ("/api/vat/terms/" ++ model.term ++ "/lines?code=" ++ code) Api.Vat.lineListDecoder GotLines
            , NoEffect
            )

        RevisionsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.revisions
            in
            ( { model | revisions = table }, Cmd.map RevisionsMsg cmd, NoEffect )

        ReasonChanged text ->
            ( { model | reason = text, reasonError = Nothing }, Cmd.none, NoEffect )

        Ask asking ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open (openerOf asking) (ConfirmDialog.clearFailure model.dialog)
            in
            ( { model | dialog = dialog, asking = asking, reason = "", reasonError = Nothing }, Cmd.map DialogMsg cmd, NoEffect )

        Cancel ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.dialog
                in
                ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        Confirm ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( key, keys ) =
                        Api.takeKey model.keys

                    ( action, body ) =
                        case model.asking of
                            ToFile ->
                                ( "file", Encode.object [] )

                            ToReopen ->
                                ( "reopen", Encode.object [ ( "reason", Encode.string model.reason ) ] )
                in
                ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }
                , Api.requestIn (Settings.locale settings)
                    { method = "POST"
                    , path = "/api/vat/terms/" ++ model.term ++ "/" ++ action
                    , key = key
                    , body = Just body
                    , decoder = Api.Vat.returnDecoder
                    , toMsg = Filed
                    }
                , NoEffect
                )

        Filed result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok ret ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dialog
                    in
                    ( { model | ret = Remote.settle model.ret (Ok ret), dialog = dialog, keys = keys }, Cmd.map DialogMsg cmd, NoEffect )

                Err failure ->
                    ( { model | dialog = ConfirmDialog.setFailed (Api.toProblem failure) model.dialog, keys = keys, reasonError = Api.fieldMessage "reason" failure }
                    , Cmd.none
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )


openerOf : Asking -> String
openerOf asking =
    case asking of
        ToFile ->
            "vat-file"

        ToReopen ->
            "vat-reopen"



-- VIEW


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings

        ( title, attributes ) =
            case model.asking of
                ToFile ->
                    ( V.confirmTitle locale model.term
                    , [ ConfirmDialog.message (V.confirmBody locale)
                      , ConfirmDialog.confirmLabel (V.confirmLabel locale)
                      , ConfirmDialog.typeToConfirm model.term
                      ]
                    )

                ToReopen ->
                    ( V.reopen locale ++ ": " ++ model.term
                    , [ ConfirmDialog.message (V.reopenText locale)
                      , ConfirmDialog.confirmLabel (V.reopen locale)
                      , ConfirmDialog.body
                            [ TextInput.view
                                [ TextInput.id "vat-reason"
                                , TextInput.label (V.reopenReason locale)
                                , TextInput.required
                                , TextInput.value model.reason
                                , TextInput.onInput ReasonChanged
                                , TextInput.errorMaybe model.reasonError
                                , TextInput.settings settings
                                ]
                            ]
                      ]
                    )
    in
    [ ConfirmDialog.view DialogMsg
        (attributes
            ++ [ ConfirmDialog.tone Theme.Warning
               , ConfirmDialog.onConfirm Confirm
               , ConfirmDialog.onCancel Cancel
               , ConfirmDialog.settings settings
               ]
        )
        model.dialog
        title
    ]


statusBadge : Settings -> Return -> Html msg
statusBadge settings r =
    Badge.status
        (if r.status == "filed" then
            Theme.Success

         else
            Theme.Neutral
        )
        (V.statusLabel (Settings.locale settings) r.status)


rowColumns : Settings -> List (Table.Column Row Msg)
rowColumns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "group") (V.groupLabel locale "") (\r -> V.groupLabel locale r.group) []
    , Table.text (Table.columnId "code")
        (V.colCode locale)
        .code
        [ Table.width 90
        , Table.unsortable
        , Table.cell
            (\r ->
                Button.view [ Button.small, Button.ghost, Button.id ("vat-code-" ++ r.code), Button.onClick (ShowCode r.code), Button.settings settings ] r.code
            )
        ]
    , Table.text (Table.columnId "name") (V.colName locale) (Kit.nameOf locale) [ Table.unsortable, Table.minWidth 220 ]
    , Table.money (Table.columnId "basis") (V.colBasis locale) .basis [ Table.unsortable, Table.cell (.basis >> Ui.amount settings >> Html.text) ]
    , Table.money (Table.columnId "tax") (V.colTax locale) .tax [ Table.unsortable, Table.footerSum, Table.cell (.tax >> Ui.amount settings >> Html.text), Table.width 180 ]
    ]


view : Settings -> List String -> Model -> Html Msg
view settings permissions model =
    let
        locale =
            Settings.locale settings

        header badges actions =
            Ui.pageHeader settings
                { title = V.vatReturn locale ++ " " ++ model.term
                , subtitle = V.returnIntro locale
                , back = Just ( Route.href Route.VatTerms, V.vatTerms locale )
                , actions = actions
                , badges = badges
                }
    in
    if model.print then
        printView settings model

    else
        case model.ret of
            Remote.Loaded r ->
                Layout.stack [ Layout.gap 4 ]
                    ([ header (statusBadge settings r :: Revisions.badges settings r) (fileButton settings permissions r)
                     , Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (V.notSent locale)
                     , stats settings r
                     , if r.status == "filed" then
                        Text.caption (V.filedBy locale r.filedBy)

                       else if r.canFile then
                        Html.text ""

                       else
                        Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (V.blockedText locale r.blocked)
                     , returnTable settings model r
                     , linesCard settings model
                     ]
                        ++ Revisions.view settings RevisionsMsg model.revisions r
                    )

            _ ->
                Layout.stack [ Layout.gap 4 ]
                    [ header [] []
                    , returnTable settings model emptyReturn
                    ]


fileButton : Settings -> List String -> Return -> List (Html Msg)
fileButton settings permissions r =
    printButton settings r
        :: (if not (Ui.roleOf permissions "vat.file") then
                []

            else if r.status == "open" then
                fileOnly settings r

            else
                [ Button.view [ Button.secondary, Button.icon Icon.undo, Button.id "vat-reopen", Button.onClick (Ask ToReopen), Button.settings settings ] (V.reopen (Settings.locale settings)) ]
           )


printButton : Settings -> Return -> Html Msg
printButton settings r =
    Button.view [ Button.settings settings, Button.id "vat-print", Button.icon Icon.receipt, Button.href (Link.internal (Route.href (Route.PrintVat r.term))) ] (V.printWord (Settings.locale settings))


fileOnly : Settings -> Return -> List (Html Msg)
fileOnly settings r =
    [ Button.view
        ([ Button.primary, Button.icon Icon.check, Button.id "vat-file", Button.settings settings ]
            ++ (if r.canFile then
                    [ Button.onClick (Ask ToFile) ]

                else
                    [ Button.ariaDisabled True ]
               )
        )
        (V.fileReturn (Settings.locale settings))
    ]


stats : Settings -> Return -> Html Msg
stats settings r =
    let
        locale =
            Settings.locale settings
    in
    Stat.row
        [ Stat.view [ Stat.label (V.payableLabel locale), Stat.id "vat-payable", Stat.money r.payable, Stat.caption (V.dueLabel locale (Ui.date settings r.dueDate)), Stat.settings settings ]
        , Stat.view [ Stat.label (V.movementLabel locale), Stat.id "vat-movement", Stat.money r.movement, Stat.settings settings ]
        , Stat.view
            [ Stat.label (V.differenceLabel locale)
            , Stat.id "vat-difference"
            , Stat.money r.difference
            , Stat.caption
                (if Money.isZero r.difference then
                    V.reconciles locale

                 else
                    V.uncodedText locale r.uncoded
                )
            , Stat.settings settings
            ]
        ]


emptyReturn : Return
emptyReturn =
    { term = "", from = "", to = "", dueDate = "", status = "open", rows = [], payable = Money.zero Money.nok, movement = Money.zero Money.nok, difference = Money.zero Money.nok, uncoded = 0, filedBy = "", entryId = Nothing, ended = False, canFile = False, blocked = "", revision = 0, reason = "", versions = [] }


returnTable : Settings -> Model -> Return -> Html Msg
returnTable settings model r =
    let
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (V.vatReturn locale), Card.headingLevel 2, Card.id "vat-return-body" ]
        [ Table.view TableMsg
            [ Table.ariaLabel (V.vatReturn locale)
            , Table.settings settings
            , Table.columns (rowColumns settings)
            , Table.rowId Ids.string .code
            , Table.remote (Remote.map .rows model.ret)
            , Table.onRetry Reload
            , Table.groupBy (Table.columnId "group")
            , Table.unpaged
            , Table.emptyState [ EmptyState.title (V.nothingToReport locale) ]
            ]
            model.table
        ]


linesCard : Settings -> Model -> Html Msg
linesCard settings model =
    let
        locale =
            Settings.locale settings
    in
    if model.code == "" then
        Html.text ""

    else
        Card.view [ Card.title (V.linesOf locale model.code), Card.headingLevel 2, Card.id "vat-lines-body" ]
            [ Table.view LineTableMsg
                [ Table.ariaLabel (V.linesOf locale model.code)
                , Table.settings settings
                , Table.columns
                    [ Table.text (Table.columnId "date") (V.colDate locale) (\l -> Ui.date settings l.date) [ Table.unsortable, Table.width 120 ]
                    , Table.text (Table.columnId "entry")
                        (V.colEntry locale)
                        .number
                        [ Table.unsortable
                        , Table.width 120
                        , Table.cell (\l -> Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.JournalDetail l.entryId))) l.number)
                        ]
                    , Table.text (Table.columnId "account") (V.colAccount locale) .account [ Table.unsortable, Table.width 90 ]
                    , Table.text (Table.columnId "memo") (V.colMemo locale) (Ui.memo locale) [ Table.unsortable, Table.minWidth 200 ]
                    , Table.text (Table.columnId "basis") (V.colBasis locale) (.basis >> Maybe.map (Ui.money settings) >> Maybe.withDefault "") [ Table.unsortable, Table.alignRight ]
                    , Table.money (Table.columnId "tax") (V.colTax locale) .tax [ Table.unsortable ]
                    ]
                , Table.rowId Ids.int .id
                , Table.remote (Remote.map .rows model.lines)
                , Table.unpaged
                , Table.emptyState [ EmptyState.title (V.noLines locale) ]
                ]
                model.lineTable
            ]


printView : Settings -> Model -> Html Msg
printView settings model =
    let
        locale =
            Settings.locale settings

        cell attrs text =
            Html.td attrs [ Html.text text ]

        num =
            [ Attributes.class "num" ]
    in
    Html.div [ Attributes.class "print-page" ]
        [ Html.div [ Attributes.class "print-hide" ]
            [ Button.view [ Button.settings settings, Button.id "print-now", Button.onClick PrintClicked ] (S.printNow locale) ]
        , Html.main_ [ Attributes.class "print-doc" ]
            [ Html.h1 [] [ Html.text (V.vatReturn locale ++ " " ++ model.term) ]
            , case model.ret of
                Remote.Loaded r ->
                    Html.div []
                        [ Html.p [] [ Html.text (Ui.date settings r.from ++ " - " ++ Ui.date settings r.to ++ ". " ++ V.dueLabel locale (Ui.date settings r.dueDate)) ]
                        , Html.table [ Attributes.class "print-lines" ]
                            [ Html.thead [] [ Html.tr [] (List.map (\h -> Html.th [] [ Html.text h ]) [ V.colCode locale, V.colName locale, V.colBasis locale, V.colTax locale ]) ]
                            , Html.tbody []
                                (List.map
                                    (\row -> Html.tr [ Attributes.class "print-row" ] [ cell [] row.code, cell [] (Kit.nameOf locale row), cell num (Ui.amount settings row.basis), cell num (Ui.amount settings row.tax) ])
                                    r.rows
                                    ++ [ Html.tr [ Attributes.class "print-row" ] [ cell [] "", cell [] (V.payableLabel locale), cell [] "", cell num (Ui.amount settings r.payable) ] ]
                                )
                            ]
                        , Html.p [] [ Html.text (V.notSent locale) ]
                        ]

                _ ->
                    Html.text ""
            ]
        ]
