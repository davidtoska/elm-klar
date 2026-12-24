module Page.Orders exposing (Model, Msg, Out, Row, enter, init, overlays, update, view)

{-| Screen 8, Orders (H12), copied from `Page.Customers`: a `ServerList` over `P/orders` with
search, sort, pages, the quick filters (at risk, late, shortage, credit hold, to invoice) as a
parameter of the list, the whole query in the address and the CSV link with the same filter.
Three states per row: fulfilment (the record's status), financial and exception (its flags).
-}

import Api exposing (Failure)
import Api.Delivery as Delivery
import Api.Records exposing (Action)
import Command
import Context exposing (Context)
import Copy
import Copy.Delivery as D
import Copy.Order as O
import Copy.Reports as R
import Copy.Sales as T
import Copy.Status as Status
import Date.Text
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Theme as Theme
import Narrowed
import Route
import Ui
import Url.Builder
import Views


type alias Row =
    { id : String
    , number : String
    , title : String
    , status : String
    , flags : List String
    , date : String
    , amount : Money
    , risk : Risk
    }


{-| Why an open order can miss its promise: units nothing covers and the first day they are due,
and whether the promised day has passed.
-}
type alias Risk =
    { short : Int, by : String, late : Bool }


type alias Model =
    { list : ServerList.State String Row
    , views : Views.Model
    , asked : Bool
    , dialog : ConfirmDialog.State
    , pending : List String
    , released : Maybe ( String, List Delivery.Released )
    , action : String
    , sequence : Int
    , create : Maybe Action
    }


type Msg
    = ViewsMsg Views.Msg
    | ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Failure ( ServerList.Answer Row, Maybe Action ))
    | SetQuick String
    | ClearFilters
    | Ask String
    | ConfirmRelease
    | CancelRelease
    | DialogMsg ConfirmDialog.Msg
    | ReleaseReply (Result Failure (List Delivery.Released))
    | DismissReleased


quickFilters : List String
quickFilters =
    [ "at-risk", "late", "shortage", "credit", "to-invoice" ]


init : Model
init =
    { list =
        (ServerList.init "orders" []).state
            |> ServerList.setParamNames (Narrowed.names "orders")
            |> ServerList.setViewParamNames [ "quick" ]
            |> ServerList.setDefaultSort [ ( Table.columnId "date", Table.Ascending ) ]
            |> .state
    , views = Views.init
    , asked = False
    , dialog = ConfirmDialog.init "orders-release-dialog"
    , pending = []
    , released = Nothing
    , action = "release"
    , sequence = 0
    , create = Nothing
    }


{-| What the page gives back: the query the address should carry now (`Just`), or that the
session ended (`Err`).
-}
type alias Out =
    Result () (Maybe String)


enter : Views.Env -> String -> Model -> ( Model, Cmd Msg, Out )
enter env query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    follow env
        model
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh step.state

         else
            step
        )


update : Context -> Views.Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx env msg model =
    case msg of
        ViewsMsg inner ->
            case Views.received inner model.views of
                ( views, Views.Show all ) ->
                    follow env { model | views = views } (ServerList.setViews all model.list)

                ( views, Views.Again ) ->
                    follow env { model | views = views } (ServerList.setViews (ServerList.savedViews model.list) model.list)

                ( views, Views.Stay ) ->
                    ( { model | views = views }, Cmd.none, Ok Nothing )

                ( _, Views.SignedOut ) ->
                    ( model, Cmd.none, Err () )

        ListMsg inner ->
            follow env model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Err () )

                    else
                        follow env model (ServerList.update (ServerList.got request (Err (Api.failureProblem failure))) model.list)

                Ok ( answer, create ) ->
                    follow env { model | create = create } (ServerList.update (ServerList.got request (Ok answer)) model.list)

        SetQuick value ->
            follow env model (ServerList.setParams [ ( "quick", value ) ] model.list)

        ClearFilters ->
            follow env model (ServerList.fromQueryString "" model.list)

        Ask action ->
            case ServerList.target Ids.string model.list of
                Just (ServerList.Picked ids) ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.open "orders-release" model.dialog
                    in
                    ( { model | dialog = dialog, pending = ids, released = Nothing, action = action }, Cmd.map DialogMsg cmd, Ok Nothing )

                _ ->
                    ( model, Cmd.none, Ok Nothing )

        ConfirmRelease ->
            ( { model | dialog = ConfirmDialog.setBusy model.dialog, sequence = model.sequence + 1 }
            , Delivery.bulk env.scope "orders" model.action (ctx.keySeed ++ "-" ++ model.action ++ "-" ++ String.fromInt model.sequence) model.pending ReleaseReply
            , Ok Nothing
            )

        CancelRelease ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, Ok Nothing )

            else
                closeDialog model

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Ok Nothing )

        ReleaseReply (Ok results) ->
            let
                ( closed, closeCmd, _ ) =
                    closeDialog { model | released = Just ( model.action, results ) }

                cleared =
                    ServerList.mapTable Table.clearSelection closed.list

                ( refreshed, listCmd, out ) =
                    follow env closed (ServerList.refresh cleared.state)
            in
            ( refreshed, Cmd.batch [ closeCmd, listCmd ], out )

        ReleaseReply (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, Err () )

            else
                ( { model | dialog = ConfirmDialog.setFailed (Api.failureProblem failure) model.dialog }, Cmd.none, Ok Nothing )

        DismissReleased ->
            ( { model | released = Nothing }, Cmd.none, Ok Nothing )


closeDialog : Model -> ( Model, Cmd Msg, Out )
closeDialog model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, pending = [] }, Cmd.map DialogMsg cmd, Ok Nothing )


overlays : Context -> (Msg -> msg) -> Model -> List (Overlay.Overlay msg)
overlays ctx toMsg model =
    let
        locale =
            ctx.locale
    in
    [ ConfirmDialog.view (DialogMsg >> toMsg)
        [ ConfirmDialog.message (actionText model.action D.releaseMessage D.invoiceMessage locale (List.length model.pending))
        , ConfirmDialog.consequences [ actionText model.action D.releaseConsequence D.invoiceConsequence locale ]
        , ConfirmDialog.confirmLabel (actionText model.action D.releaseButton D.invoiceButton locale)
        , ConfirmDialog.onConfirm (toMsg ConfirmRelease)
        , ConfirmDialog.onCancel (toMsg CancelRelease)
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (actionText model.action D.releaseTitle D.invoiceTitle locale)
    ]


follow : Views.Env -> Model -> ServerList.Step String Row -> ( Model, Cmd Msg, Out )
follow env model step =
    let
        ( views, viewsCmd ) =
            Views.sync env "orders" step.save (ServerList.savedViews step.state) model.views
    in
    ( { model | list = step.state, asked = model.asked || not (List.isEmpty step.requests), views = views }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: Cmd.map ViewsMsg viewsCmd
            :: List.map (\request -> Api.get (env.scope (requestPath request)) answerDecoder (Answered request)) step.requests
        )
    , Ok
        (if List.isEmpty step.requests then
            Nothing

         else
            Just (ServerList.toQueryString step.state)
        )
    )


quickOf : List ( String, String ) -> String
quickOf params =
    params |> List.filter (\( n, _ ) -> n == "quick") |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""


{-| The server's names: `late=true` is the time filter every dated kind has, the others are
`quick=<name>`.
-}
serverParams : List ( String, String ) -> List Url.Builder.QueryParameter
serverParams params =
    case quickOf params of
        "late" ->
            Url.Builder.string "late" "true" :: Narrowed.parameters (List.filter (\( name, _ ) -> name /= "quick") params)

        _ ->
            Narrowed.parameters params


requestPath : ServerList.Request -> String
requestPath request =
    case serverParams request.params of
        [] ->
            Api.listUrl "orders" request.query

        own ->
            Api.listUrl "orders" request.query ++ "&" ++ String.dropLeft 1 (Url.Builder.toQuery own)


exportPath : Model -> String
exportPath model =
    Url.Builder.relative [ "orders", "export.csv" ] (Url.Builder.string "q" (ServerList.query model.list).search :: serverParams (ServerList.params model.list))


answerDecoder : Decoder ( ServerList.Answer Row, Maybe Action )
answerDecoder =
    D.map3 (\rows total create -> ( { rows = rows, total = Just total }, create ))
        (D.field "items" (D.list rowDecoder))
        (D.field "total" D.int)
        (D.maybe (D.field "create" Api.Records.actionDecoder))


rowDecoder : Decoder Row
rowDecoder =
    D.map8 Row
        (D.field "id" D.string)
        (D.field "number" D.string)
        (D.field "title" D.string)
        (D.field "status" D.string)
        (D.field "flags" (D.list D.string))
        (D.field "date" D.string)
        (D.field "amount" (Money.minorDecoder Money.nok))
        (D.map3 Risk (D.field "short" D.int) (D.field "shortBy" D.string) (D.field "late" D.bool))


{-| The reasons in words, for the list of the orders at risk.
-}
whyAtRisk : Locale -> Row -> String
whyAtRisk locale row =
    [ if row.risk.short > 0 then
        Just (R.shortBy locale row.risk.short row.risk.by)

      else
        Nothing
    , if row.risk.late then
        Just (R.isLate locale)

      else
        Nothing
    , if exceptionOf row == "none" || (exceptionOf row == "shortage" && row.risk.short > 0) then
        Nothing

      else
        Just (String.toLower (R.code locale (exceptionCode (exceptionOf row))))
    ]
        |> List.filterMap identity
        |> String.join ", "


{-| The financial state from the flags: `fin:invoiced`, `fin:settled` or not invoiced.
-}
financialOf : Row -> String
financialOf row =
    row.flags |> List.filter (String.startsWith "fin:") |> List.head |> Maybe.map (String.dropLeft 4) |> Maybe.withDefault "not invoiced"


exceptionOf : Row -> String
exceptionOf row =
    row.flags |> List.filter (String.startsWith "exc:") |> List.head |> Maybe.map (String.dropLeft 4) |> Maybe.withDefault "none"


{-| The order's exception under the name the reports use for it.
-}
exceptionCode : String -> String
exceptionCode exception =
    case exception of
        "supplier delay" ->
            "delay"

        "delivery failed" ->
            "failed"

        other ->
            other


exceptionTone : String -> Theme.Tone
exceptionTone exception =
    if exception == "none" then
        Theme.Neutral

    else
        Theme.Warning


view : Context -> { toMsg : Msg -> msg, command : Command.Msg -> msg, editor : Html msg, blocked : Bool, scope : String -> String } -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        exportButton =
            if ctx.can "export.csv" then
                [ Button.view [ Button.secondary, Button.icon Icon.download, Button.id "orders-export", Button.newTab, Button.href (Link.internal ("/api/v1/" ++ config.scope (exportPath model))), Button.settings settings ] (T.exportCsv locale) ]

            else
                []

        columns =
            [ Table.text (Table.columnId "number") (T.number locale) .number [ Table.width 110 ]
            , Table.link (Table.columnId "title") (T.orderCustomer locale) { text = .title, target = \r -> Link.internal (Route.href (Route.forRecord org "orders" r.id)) } [ Table.minWidth 240 ]
            , Table.text (Table.columnId "date") (T.promised locale) (.date >> Date.Text.short locale) [ Table.width 120 ]
            , Table.money (Table.columnId "amount") (T.netTotal locale) .amount []
            , Table.status (Table.columnId "status") (T.fulfilment locale) (\r -> ( Ui.statusTone r.status, Status.name locale r.status )) [ Table.width 120 ]
            ]
                ++ (if quickOf (ServerList.params model.list) == "at-risk" then
                        [ Table.text (Table.columnId "why") (R.why locale) (whyAtRisk locale) [ Table.unsortable, Table.minWidth 160, Table.wrap ] ]

                    else
                        [ Table.status (Table.columnId "financial") (T.financial locale) (\r -> ( Theme.Neutral, Status.name locale (financialOf r) )) [ Table.unsortable, Table.width 120 ]
                        , Table.status (Table.columnId "exception") (T.exception locale) (\r -> ( exceptionTone (exceptionOf r), Status.name locale (exceptionOf r) )) [ Table.unsortable, Table.width 110 ]
                        ]
                   )
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.kind locale "orders")
            , PageHeader.subtitle (T.ordersIntro locale)
            , PageHeader.actions
                (exportButton
                    ++ (model.create
                            |> Maybe.map (\action -> [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "order-new", Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings settings ] (O.newOrder locale) ])
                            |> Maybe.withDefault []
                       )
                )
            ]
        , config.editor
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ ServerList.viewSavedViews (ListMsg >> config.toMsg) (Views.attributes settings (ViewsMsg >> config.toMsg) model.views) model.list
            , SegmentedControl.view
                [ SegmentedControl.id "orders-quick"
                , SegmentedControl.label (T.quickFilter locale)
                , SegmentedControl.options (SegmentedControl.option "" (T.allOrders locale) :: List.map (\q -> SegmentedControl.option q (T.quickName locale q)) quickFilters)
                , SegmentedControl.selected (quickOf (ServerList.params model.list))
                , SegmentedControl.onChange (SetQuick >> config.toMsg)
                , SegmentedControl.settings settings
                ]
            ]
        , Narrowed.note ctx "orders" (Route.listHref org "orders" "") (List.filter (\( name, value ) -> name /= "quick" || not (List.member value quickFilters)) (ServerList.params model.list))
        , releasedView ctx config model
        , ServerList.viewTable (ListMsg >> config.toMsg)
            [ Table.ariaLabel (T.orderList locale)
            , Table.settings settings
            , Table.columns columns
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.selectable
            , Table.bulkActions
                (List.filterMap identity
                    [ if List.member ctx.user.actor.role [ "warehouse", "planner", "manager" ] then
                        Just (Button.view [ Button.small, Button.id "orders-release", Button.onClick (config.toMsg (Ask "release")), Button.settings settings ] (D.releaseButton locale))

                      else
                        Nothing
                    , if List.member ctx.user.actor.role [ "finance", "manager" ] then
                        Just (Button.view [ Button.small, Button.id "orders-invoice", Button.onClick (config.toMsg (Ask "invoice")), Button.settings settings ] (D.invoiceButton locale))

                      else
                        Nothing
                    ]
                )
            , Table.searchable
            , Table.searchPlaceholder (T.searchOrders locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title", "date", "amount", "status" ])
            , Table.emptyState
                [ EmptyState.title (T.noOrders locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "orders-clear", Button.onClick (config.toMsg ClearFilters), Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]


{-| What the last bulk release did, order by order: the refused ones with their reasons.
-}
releasedView : Context -> { a | toMsg : Msg -> msg } -> Model -> Html msg
releasedView ctx config model =
    case model.released of
        Nothing ->
            Html.text ""

        Just ( action, results ) ->
            let
                refused =
                    List.filter (not << .done) results

                done =
                    List.length results - List.length refused
            in
            Alert.viewWith
                [ Alert.id "orders-release-result"
                , Alert.tone
                    (if List.isEmpty refused then
                        Theme.Success

                     else
                        Theme.Warning
                    )
                , Alert.onDismiss (config.toMsg DismissReleased)
                , Alert.settings ctx.settings
                ]
                [ Html.text (actionSummary action ctx.locale done (List.length refused))
                , Html.ul [] (List.map (\r -> Html.li [] [ Html.text (D.releaseRefused ctx.locale r.title r.reason) ]) refused)
                ]


{-| The release wording or the invoice wording, by the action of the bulk run.
-}
actionText : String -> (a -> b) -> (a -> b) -> a -> b
actionText action release invoice =
    if action == "invoice" then
        invoice

    else
        release


actionSummary : String -> Locale -> Int -> Int -> String
actionSummary action =
    actionText action D.releaseSummary D.invoiceSummary
