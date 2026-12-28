module Page.Trash exposing
    ( Model
    , Msg
    , init
    , overlays
    , update
    , view
    )

{-| The trash (screen 32): deleted issues of the projects the person sees, with who deleted them and
when. Restore brings one back; an administrator may delete one for good, after a confirmation.
-}

import Api exposing (Page)
import Api.Bulk
import Api.Flow as Wire exposing (Trashed)
import Context exposing (Context, Out(..))
import Copy
import Copy.Failure
import Copy.Flow as T
import Html exposing (Html)
import Json.Decode as D
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Ui
import Url.Builder


type alias Model =
    { list : ServerList.State Int Trashed
    , confirm : ConfirmDialog.State
    , target : Maybe Trashed
    , problem : Maybe String
    , busy : Maybe Int
    , keys : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Trashed)
    | Got ServerList.Request (Result Remote.Problem (Page Trashed))
    | Reload
    | Restore Trashed
    | Restored Trashed (KlarApi.Reply Api.IssueDetail)
    | AskPurge Trashed
    | ConfirmMsg ConfirmDialog.Msg
    | Purge
    | Purged Trashed (KlarApi.Reply ())
    | DismissProblem
    | NoOp


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        start =
            ServerList.init "trash" []

        sorted =
            ServerList.setDefaultSort [ ( Table.columnId "deleted", Table.Descending ) ] start.state
    in
    follow
        { list = sorted.state
        , confirm = ConfirmDialog.init "trash-purge"
        , target = Nothing
        , problem = Nothing
        , busy = Nothing
        , keys = KlarApi.keys (ctx.keySeed ++ "trash")
        }
        (ServerList.refresh sorted.state)


follow : Model -> ServerList.Step Int Trashed -> ( Model, Cmd Msg )
follow model step =
    ( { model | list = step.state }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (\request -> Api.get (path request) Wire.trashPageDecoder (Got request)) step.requests)
    )


path : ServerList.Request -> String
path request =
    Url.Builder.relative [ "trash" ] (KlarApi.listParams (\_ -> []) request)


expired : Result Remote.Problem a -> List Out
expired result =
    case result of
        Err problem ->
            if KlarApi.sessionEnded problem then
                [ SessionEnded ]

            else
                []

        Ok _ ->
            []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        ListMsg inner ->
            quiet (follow model (ServerList.update inner model.list))

        Got request result ->
            let
                answer =
                    result
                        |> Result.map (\page -> { rows = page.items, total = Just page.total })

                ( next, cmd ) =
                    follow model (ServerList.update (ServerList.got request answer) model.list)
            in
            ( next, cmd, expired result )

        Reload ->
            quiet (follow model (ServerList.refresh model.list))

        Restore row ->
            if model.busy /= Nothing then
                ( model, Cmd.none, [] )

            else
                quiet (Api.Bulk.restoreIssue row.id (Restored row) { model | busy = Just row.id, problem = Nothing })

        Restored row reply ->
            case Api.settle reply model of
                ( settled, Ok _ ) ->
                    let
                        ( next, cmd ) =
                            follow { settled | busy = Nothing } (ServerList.refresh settled.list)
                    in
                    ( next, Cmd.batch [ cmd, focusBeside row model ], [ Notify (T.restored l row.key) ] )

                ( settled, Err problem ) ->
                    ( { settled | busy = Nothing, problem = Just (Copy.Failure.message l problem) }, Cmd.none, expired (Err problem) )

        AskPurge row ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open (Table.rowActionsId Ids.int row.id (ServerList.table model.list)) (ConfirmDialog.clearFailure model.confirm)
            in
            ( { model | confirm = confirm, target = Just row, problem = Nothing }, Cmd.map ConfirmMsg cmd, [] )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] )

        Purge ->
            case model.target of
                Just row ->
                    { model | confirm = ConfirmDialog.setBusy model.confirm }
                        |> Api.write { method = "DELETE", path = "trash/" ++ String.fromInt row.id, body = Nothing } (D.succeed ()) (Purged row)
                        |> quiet

                Nothing ->
                    ( model, Cmd.none, [] )

        Purged row reply ->
            case Api.settle reply model of
                ( settled, Ok () ) ->
                    let
                        ( confirm, confirmCmd ) =
                            ConfirmDialog.close settled.confirm

                        ( next, cmd ) =
                            follow { settled | confirm = confirm, target = Nothing } (ServerList.refresh settled.list)
                    in
                    ( next, Cmd.batch [ Cmd.map ConfirmMsg confirmCmd, cmd, focusBeside row model ], [ Notify (T.purged l row.key) ] )

                ( settled, Err problem ) ->
                    ( { settled | confirm = ConfirmDialog.setFailed problem settled.confirm }, Cmd.none, expired (Err problem) )

        DismissProblem ->
            ( { model | problem = Nothing }, Cmd.none, [] )

        NoOp ->
            ( model, Cmd.none, [] )


{-| The row goes away with its menu button: the keyboard goes to the row beside it, or to the empty table.
-}
focusBeside : Trashed -> Model -> Cmd Msg
focusBeside row model =
    case ServerList.rows model.list |> Remote.toMaybe |> Maybe.withDefault [] |> Ui.beside .id row.id of
        Just other ->
            Klar.focus (Table.rowActionsId Ids.int other.id (ServerList.table model.list)) NoOp

        Nothing ->
            Cmd.map ListMsg (ServerList.focus model.list)


quiet : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
quiet ( model, cmd ) =
    ( model, cmd, [] )


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        searching =
            (ServerList.query model.list).search /= ""
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (T.trash l), PageHeader.subtitle (T.trashHint l) ]
        , case model.problem of
            Just text ->
                Alert.view [ Alert.tone Theme.Danger, Alert.id "trash-problem", Alert.onDismiss DismissProblem, Alert.settings ctx.settings ] text

            Nothing ->
                Html.text ""
        , ServerList.viewTable ListMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .key
            , Table.ariaLabel (T.trash l)
            , Table.columns
                [ Table.text (Table.columnId "key") (Copy.key l) .key [ Table.width 110 ]
                , Table.text (Table.columnId "title") (Copy.title l) .title [ Table.minWidth 240 ]
                , Table.text (Table.columnId "type") (Copy.fieldName l "type") (.kind >> Copy.issueType l) [ Table.width 110, Table.unsortable ]
                , Table.dateTime (Table.columnId "deleted") (T.deletedAt l) .deletedAt [ Table.width 170 ]
                , Table.text (Table.columnId "by") (T.deletedBy l) .deletedBy [ Table.minWidth 150 ]
                ]
            , Table.rowActions
                (\row ->
                    if row.archived then
                        -- Nothing in an archived project changes: it stays in the trash as it is.
                        []

                    else
                        Menu.item (T.restore l) (Restore row)
                            :: (if ctx.can "user.manage" then
                                    [ Menu.item (T.purge l) (AskPurge row) |> Menu.danger ]

                                else
                                    []
                               )
                )
            , Table.searchable
            , Table.searchPlaceholder (T.searchTrash l)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.settings ctx.settings
            , Table.onRetry Reload
            , Table.emptyState
                (if searching then
                    [ EmptyState.title (T.noMatch l), EmptyState.settings ctx.settings ]

                 else
                    [ EmptyState.title (T.empty l), EmptyState.description (T.emptyHint l), EmptyState.settings ctx.settings ]
                )
            ]
            model.list
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (T.purgeBody l)
        , ConfirmDialog.confirmLabel (T.purge l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.onConfirm Purge
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (T.purgeTitle l (Maybe.map .key model.target |> Maybe.withDefault ""))
    ]
