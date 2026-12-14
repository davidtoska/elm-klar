module Page.Exceptions exposing (Model, Msg, failure, init, overlays, update, view)

{-| The exception queue: a server table of delivery exceptions (open first by default)
with a resolve dialog whose server errors appear on the field.
-}

import Api exposing (Failure, Paged, QueueException)
import Browser.Navigation as Nav
import Copy exposing (Key(..))
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Ui exposing (Ctx)


type alias Model =
    { table : Table.State Int
    , data : Remote (Paged QueueException)
    , ticket : Int
    , status : Select.State String
    , kind : Select.State String
    , dialog : Modal.State
    , target : Maybe QueueException
    , resolution : String
    , busy : Bool
    , problem : Maybe Failure
    , notice : Bool
    , attempt : Ui.Attempt
    }


type Msg
    = TableMsg Table.Msg
    | StatusMsg (Select.Msg String)
    | KindMsg (Select.Msg String)
    | Got Int (Result Failure (Paged QueueException))
    | Reload
    | OpenOrder Int
    | AskResolve QueueException
    | DialogMsg Modal.Msg
    | ResolutionChanged String
    | CancelResolve
    | Resolve
    | Resolved Int (Result Failure QueueException)


init : ( Model, Cmd Msg )
init =
    load
        { table = Table.init "exceptions-table"
        , data = Remote.NotAsked
        , ticket = 0
        , status = Select.init "exceptions-status" |> Select.setValue (Just "open")
        , kind = Select.init "exceptions-kind"
        , dialog = Modal.init "resolve-dialog" |> Modal.setInitialFocus [ "resolution-text" ]
        , target = Nothing
        , resolution = ""
        , busy = False
        , problem = Nothing
        , notice = False
        , attempt = Nothing
        }


load : Model -> ( Model, Cmd Msg )
load model =
    let
        ticket =
            model.ticket + 1

        query =
            Table.query model.table

        ( sort, descending ) =
            case query.sort of
                ( column, direction ) :: _ ->
                    ( Table.columnName column, direction == Table.Descending )

                [] ->
                    ( "created", True )

        filter name select =
            Select.value select |> Maybe.map (\v -> [ ( name, v ) ]) |> Maybe.withDefault []
    in
    ( { model | ticket = ticket, data = Remote.refresh model.data }
    , Api.get
        (Api.listPath "exceptions"
            { page = query.page
            , size = query.pageSize
            , sort = sort
            , descending = descending
            , search = query.search
            , filters = filter "status" model.status ++ filter "kind" model.kind
            }
        )
        (Api.pagedDecoder Api.queueExceptionDecoder)
        (Got ticket)
    )


update : Ctx -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table

                next =
                    { model | table = table }

                ( loaded, fetch ) =
                    if Table.query table /= Table.query model.table then
                        load next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map TableMsg cmd, fetch ] )

        StatusMsg inner ->
            let
                ( status, cmd ) =
                    Select.update inner model.status

                next =
                    { model | status = status, table = Table.setPage 1 model.table }

                ( loaded, fetch ) =
                    if Select.value status /= Select.value model.status then
                        load next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map StatusMsg cmd, fetch ] )

        KindMsg inner ->
            let
                ( kind, cmd ) =
                    Select.update inner model.kind

                next =
                    { model | kind = kind, table = Table.setPage 1 model.table }

                ( loaded, fetch ) =
                    if Select.value kind /= Select.value model.kind then
                        load next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map KindMsg cmd, fetch ] )

        Got ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none )

            else
                ( { model | data = Remote.settle model.data (Result.mapError Api.failureProblem result) }, Cmd.none )

        Reload ->
            load model

        OpenOrder id ->
            ( model, Nav.pushUrl ctx.navKey ("/orders/" ++ String.fromInt id) )

        AskResolve target ->
            let
                ( dialog, cmd ) =
                    Modal.open ("resolve-" ++ String.fromInt target.id) model.dialog
            in
            ( { model | dialog = dialog, target = Just target, resolution = "", problem = Nothing, notice = False, attempt = Nothing }
            , Cmd.map DialogMsg cmd
            )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd )

        ResolutionChanged text ->
            ( { model | resolution = text }, Cmd.none )

        CancelResolve ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model | dialog = dialog, target = Nothing, problem = Nothing }, Cmd.map DialogMsg cmd )

        Resolve ->
            case model.target of
                Just target ->
                    if model.busy then
                        ( model, Cmd.none )

                    else
                        let
                            body =
                                E.object [ ( "resolution", E.string model.resolution ) ]

                            ( key, remembered ) =
                                Ui.attemptKey ctx model.attempt (E.encode 0 body ++ String.fromInt target.id)
                        in
                        ( { model | busy = True, problem = Nothing, attempt = remembered }
                        , Api.send "POST" ("/api/exceptions/" ++ String.fromInt target.id ++ "/resolve") (Just key) (Just body) Api.queueExceptionDecoder (Resolved target.id)
                        )

                Nothing ->
                    ( model, Cmd.none )

        Resolved _ (Ok _) ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog

                ( loaded, fetch ) =
                    load { model | dialog = dialog, busy = False, target = Nothing, problem = Nothing, notice = True, attempt = Nothing }
            in
            ( loaded, Cmd.batch [ Cmd.map DialogMsg cmd, fetch ] )

        Resolved _ (Err f) ->
            ( { model | busy = False, problem = Just f, attempt = Ui.attemptAnswered (Just f) model.attempt }, Cmd.none )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got _ (Err f) ->
            Just f

        Resolved _ (Err f) ->
            Just f

        _ ->
            Nothing


kindTone : String -> Theme.Tone
kindTone kind =
    case kind of
        "failed" ->
            Theme.Danger

        "damaged" ->
            Theme.Warning

        _ ->
            Theme.Info


view : Ctx -> Model -> Html Msg
view ctx model =
    let
        s =
            ctx.settings

        t =
            Ui.t s

        locale =
            Settings.locale s

        options values =
            List.map (\v -> Select.option v (Copy.status locale v)) values
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (t ExceptionsQueue)
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings s ] (t Refresh) ]
            ]
        , if model.notice then
            Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.settings s ] (t ExceptionResolved)

          else
            Html.text ""
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ Select.view StatusMsg
                [ Select.label (t StatusFilter)
                , Select.placeholder (t AllStatuses)
                , Select.clearable
                , Select.options (options [ "open", "resolved" ])
                , Select.settings s
                ]
                model.status
            , Select.view KindMsg
                [ Select.label (t KindFilter)
                , Select.placeholder (t AllKinds)
                , Select.clearable
                , Select.options (options [ "failed", "late", "damaged" ])
                , Select.settings s
                ]
                model.kind
            ]
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .orderNumber
            , Table.remote (Remote.map .items model.data)
            , Table.server { total = Remote.toMaybe model.data |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "order") (t Number) .orderNumber [ Table.minWidth 110 ]
                , Table.text (Table.columnId "customer") (t Customer) .customer [ Table.minWidth 160 ]
                , Table.badge (Table.columnId "kind") (t Kind) (\e -> ( kindTone e.kind, Copy.status locale e.kind )) []
                , Table.text (Table.columnId "note") (t Note) .note [ Table.minWidth 200 ]
                , Table.text (Table.columnId "created") (t Created) (\e -> Ui.dateTimeText s e.createdAt) [ Table.minWidth 150 ]
                , Table.status (Table.columnId "status") (t Status) (\e -> ( Ui.exceptionTone e.status, Copy.status locale e.status )) []
                , Table.actions (Table.columnId "actions")
                    (t Actions)
                    (\e ->
                        if e.status == "open" then
                            [ Button.view
                                [ Button.small
                                , Button.secondary
                                , Button.id ("resolve-" ++ String.fromInt e.id)
                                , Button.onClick (AskResolve e)
                                , Button.settings s
                                ]
                                (t ResolveAction)
                            ]

                        else
                            []
                    )
                    []
                ]
            , Table.searchable
            , Table.searchPlaceholder (t SearchExceptions)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.onRowClick (\e -> OpenOrder e.orderId)
            , Table.ariaLabel (t ExceptionsQueue)
            , Table.settings s
            , Table.onRetry Reload
            , Table.onRefresh Reload
            , Table.emptyState [ EmptyState.title (t NoExceptionsFound), EmptyState.description (t TryAnotherSearch) ]
            ]
            model.table
        ]


{-| The resolve dialog; Main gives it to the shell's overlays.
-}
overlays : Ctx -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        s =
            ctx.settings

        t =
            Ui.t s

        fieldProblem =
            model.problem |> Maybe.andThen (\f -> Dict.get "resolution" f.fields)

        general =
            case model.problem of
                Just f ->
                    if Dict.isEmpty f.fields then
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings s ] f.message ]

                    else
                        []

                Nothing ->
                    []
    in
    [ Modal.view DialogMsg
        [ Modal.medium
        , Modal.busy model.busy
        , Modal.onRequestClose CancelResolve
        , Modal.subtitle (model.target |> Maybe.map (\e -> e.orderNumber ++ " · " ++ e.customer) |> Maybe.withDefault "")
        , Modal.footer
            [ Button.view [ Button.secondary, Button.onClick CancelResolve, Button.settings s ] (t Cancel)
            , Button.view [ Button.primary, Button.id "resolve-submit", Button.loading model.busy, Button.onClick Resolve, Button.settings s ] (t ResolveAction)
            ]
        , Modal.settings s
        ]
        model.dialog
        (t ResolveTitle)
        [ Layout.stack [ Layout.gap 3 ]
            (general
                ++ [ TextArea.view
                        [ TextArea.id "resolution-text"
                        , TextArea.label (t ResolutionLabel)
                        , TextArea.hint (t ResolutionHint)
                        , TextArea.value model.resolution
                        , TextArea.onInput ResolutionChanged
                        , TextArea.onCtrlEnter Resolve
                        , TextArea.maxLength 500
                        , TextArea.required
                        , TextArea.rows 4
                        , TextArea.errorMaybe fieldProblem
                        , TextArea.settings s
                        ]
                   ]
            )
        ]
    ]
