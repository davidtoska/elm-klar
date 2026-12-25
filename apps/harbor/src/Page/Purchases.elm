module Page.Purchases exposing (Model, Msg, Out, enter, init, overlays, update, view)

{-| Screen 14, Purchases (H17): a `ServerList` over `P/purchases` with search, sort, pages, a
state filter as a parameter of the list and the whole query in the address. A row opens the
purchase page; the late ones say so in a column. The buyer places the approved ones of the picked
rows in one step (H30); the answer names each that was refused, and why.
-}

import Api exposing (Failure)
import Api.Delivery exposing (Released)
import Api.Records
import Context exposing (Context)
import Copy
import Copy.Status as Status
import Copy.Supply as T
import Date.Text
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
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


type alias Row =
    { id : String
    , number : String
    , title : String
    , status : String
    , date : String
    , amount : Money
    , lines : Int
    , late : Bool
    }


type alias Model =
    { list : ServerList.State String Row
    , asked : Bool
    , dialog : ConfirmDialog.State
    , pending : List String
    , placed : Maybe (List Released)
    , sequence : Int
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Failure (ServerList.Answer Row))
    | SetStatus String
    | ClearFilters
    | Ask
    | Confirm
    | Cancel
    | DialogMsg ConfirmDialog.Msg
    | Placed (Result Failure (List Released))
    | Dismiss
    | NoOp


{-| The states to filter by; a supplier sees a purchase from the day it is placed.
-}
statuses : Context -> List String
statuses ctx =
    if Context.outside ctx then
        [ "placed", "partially received", "received" ]

    else
        [ "draft", "awaiting approval", "approved", "placed", "partially received", "received" ]


init : Model
init =
    { list =
        (ServerList.init "purchases" []).state
            |> ServerList.setParamNames (Narrowed.names "purchases")
            |> ServerList.setDefaultSort [ ( Table.columnId "date", Table.Descending ) ]
            |> .state
    , asked = False
    , dialog = ConfirmDialog.init "purchases-place-dialog"
    , pending = []
    , placed = Nothing
    , sequence = 0
    }


type alias Out =
    Result () (Maybe String)


enter : (String -> String) -> String -> Model -> ( Model, Cmd Msg, Out )
enter scope query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    follow scope
        model
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh step.state

         else
            step
        )


update : String -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update seed scope msg model =
    case msg of
        ListMsg inner ->
            follow scope model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Err () )

                    else
                        follow scope model (ServerList.update (ServerList.got request (Err (Api.failureProblem failure))) model.list)

                Ok answer ->
                    follow scope model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        SetStatus value ->
            follow scope model (ServerList.setParams [ ( "status", value ) ] model.list)

        ClearFilters ->
            follow scope model (ServerList.fromQueryString "" model.list)

        Ask ->
            case ServerList.target Ids.string model.list of
                Just (ServerList.Picked ids) ->
                    ConfirmDialog.open "purchases-place" model.dialog
                        |> (\( dialog, cmd ) -> ( { model | dialog = dialog, pending = ids, placed = Nothing }, Cmd.map DialogMsg cmd, Ok Nothing ))

                _ ->
                    ( model, Cmd.none, Ok Nothing )

        Confirm ->
            ( { model | dialog = ConfirmDialog.setBusy model.dialog, sequence = model.sequence + 1 }
            , Api.Delivery.bulk scope "purchases" "place" (seed ++ "-place-" ++ String.fromInt model.sequence) model.pending Placed
            , Ok Nothing
            )

        Cancel ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, Ok Nothing )

            else
                close model

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Ok Nothing ))

        Placed (Ok results) ->
            let
                ( closed, closeCmd, _ ) =
                    close { model | placed = Just results }

                ( refreshed, listCmd, out ) =
                    follow scope closed (ServerList.refresh (ServerList.mapTable Table.clearSelection closed.list).state)
            in
            ( refreshed, Cmd.batch [ closeCmd, listCmd, Klar.focus "purchases-place-result" NoOp ], out )

        Placed (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, Err () )

            else
                ( { model | dialog = ConfirmDialog.setFailed (Api.failureProblem failure) model.dialog }, Cmd.none, Ok Nothing )

        Dismiss ->
            ( { model | placed = Nothing }, Klar.focus "purchases-search" NoOp, Ok Nothing )

        NoOp ->
            ( model, Cmd.none, Ok Nothing )


close : Model -> ( Model, Cmd Msg, Out )
close model =
    ConfirmDialog.close model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog, pending = [] }, Cmd.map DialogMsg cmd, Ok Nothing ))


overlays : Context -> (Msg -> msg) -> Model -> List (Overlay.Overlay msg)
overlays ctx toMsg model =
    [ ConfirmDialog.view (DialogMsg >> toMsg)
        [ ConfirmDialog.tone Theme.Info
        , ConfirmDialog.message (T.placeMessage ctx.locale (List.length model.pending))
        , ConfirmDialog.consequences [ T.placeConsequence ctx.locale ]
        , ConfirmDialog.confirmLabel (T.place ctx.locale)
        , ConfirmDialog.onConfirm (toMsg Confirm)
        , ConfirmDialog.onCancel (toMsg Cancel)
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (T.placeTitle ctx.locale)
    ]


{-| What the last placement did: how many, and the refused ones with their reasons.
-}
placedView : Context -> (Msg -> msg) -> List Released -> Html msg
placedView ctx toMsg results =
    let
        refused =
            List.filter (not << .done) results
    in
    Alert.viewWith
        [ Alert.id "purchases-place-result"
        , Alert.tone
            (if List.isEmpty refused then
                Theme.Success

             else
                Theme.Warning
            )
        , Alert.onDismiss (toMsg Dismiss)
        , Alert.settings ctx.settings
        ]
        [ Html.text (T.placeSummary ctx.locale (List.length results - List.length refused) (List.length refused))
        , Html.ul [] (List.map (\r -> Html.li [] [ Html.text (r.title ++ ": " ++ r.reason) ]) refused)
        ]


follow : (String -> String) -> Model -> ServerList.Step String Row -> ( Model, Cmd Msg, Out )
follow scope model step =
    ( { model | list = step.state, asked = model.asked || not (List.isEmpty step.requests) }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map (\request -> Api.get (scope (requestPath request)) answerDecoder (Answered request)) step.requests
        )
    , Ok
        (if List.isEmpty step.requests then
            Nothing

         else
            Just (ServerList.toQueryString step.state)
        )
    )


statusOf : List ( String, String ) -> String
statusOf params =
    params |> List.filter (\( n, _ ) -> n == "status") |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""


requestPath : ServerList.Request -> String
requestPath request =
    case Narrowed.parameters request.params of
        [] ->
            Api.listUrl "purchases" request.query

        own ->
            Api.listUrl "purchases" request.query ++ "&" ++ String.dropLeft 1 (Url.Builder.toQuery own)


answerDecoder : Decoder (ServerList.Answer Row)
answerDecoder =
    D.map2 (\rows total -> { rows = rows, total = Just total })
        (D.field "items" (D.list rowDecoder))
        (D.field "total" D.int)


rowDecoder : Decoder Row
rowDecoder =
    D.map8 Row
        (D.field "id" D.string)
        (D.field "number" D.string)
        (D.field "title" D.string)
        (D.field "status" D.string)
        (D.field "date" D.string)
        (D.map2 (\code minor -> ( code, minor )) (D.oneOf [ D.field "currency" D.string, D.succeed "NOK" ]) (D.field "amount" D.int) |> D.map toMoney)
        (D.field "lines" D.int)
        (D.field "late" D.bool)


toMoney : ( String, Int ) -> Money
toMoney ( code, minor ) =
    Money.currency code
        |> Maybe.withDefault Money.nok
        |> (\c -> Money.fromMinor c minor)
        |> Maybe.withDefault (Money.zero Money.nok)


view : Context -> { toMsg : Msg -> msg } -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.kind locale "purchases")
            , PageHeader.subtitle (Copy.describe (Context.outside ctx) locale "purchases")
            ]
        , SegmentedControl.view
            [ SegmentedControl.id "purchases-status"
            , SegmentedControl.label (T.statusLabel locale)
            , SegmentedControl.options (SegmentedControl.option "" (Copy.all locale) :: List.map (\s -> SegmentedControl.option s (T.stepLabel locale s)) (statuses ctx))
            , SegmentedControl.selected (statusOf (ServerList.params model.list))
            , SegmentedControl.onChange (SetStatus >> config.toMsg)
            , SegmentedControl.settings settings
            ]
        , Narrowed.note ctx "purchases" (Route.listHref org "purchases" "") (List.filter (\( name, _ ) -> name /= "status") (ServerList.params model.list))
        , Maybe.map (placedView ctx config.toMsg) model.placed |> Maybe.withDefault (Html.text "")
        , ServerList.viewTable (ListMsg >> config.toMsg)
            [ if ctx.can "purchases.place" then
                Table.bulkActions [ Button.view [ Button.small, Button.id "purchases-place", Button.onClick (config.toMsg Ask), Button.settings settings ] (T.place locale) ]

              else
                Table.rowLabel .title
            , Table.ariaLabel (T.purchasesList locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "number") (T.number locale) .number [ Table.width 110 ]
                , Table.link (Table.columnId "title") (T.supplier locale) { text = .title, target = \r -> Link.internal (Route.href (Route.forRecord org "purchases" r.id)) } [ Table.minWidth 240 ]
                , Table.text (Table.columnId "lines") (T.lines locale) (.lines >> String.fromInt) [ Table.unsortable, Table.alignRight, Table.width 80 ]
                , Table.text (Table.columnId "date") (T.expected locale) (.date >> Date.Text.short locale) [ Table.width 120 ]
                , Table.money (Table.columnId "amount") (T.total locale) .amount []
                , Table.status (Table.columnId "status") (T.statusLabel locale) (\r -> ( Ui.statusTone r.status, Status.name locale r.status )) [ Table.width 160 ]
                , Table.text (Table.columnId "late")
                    (T.lateLabel locale)
                    (\r ->
                        if r.late then
                            T.lateLabel locale

                        else
                            ""
                    )
                    [ Table.unsortable, Table.width 100 ]
                ]
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.searchable
            , Table.searchPlaceholder (T.searchPurchases locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title", "date", "amount", "status" ])
            , Table.emptyState
                [ EmptyState.title (T.noPurchases locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "purchases-clear", Button.onClick (config.toMsg ClearFilters), Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]
