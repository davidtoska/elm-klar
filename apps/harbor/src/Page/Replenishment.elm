module Page.Replenishment exposing (Model, Msg, Out(..), enter, init, overlays, update, view)

{-| Screen 13, Replenishment (H17): the server's suggestions (`P/replenishment`) in a client
`Table` grouped by supplier, selectable, with the cost summed in the footer. "Create purchases"
asks in a `ConfirmDialog` how many purchases will be made (one per supplier, warehouse and
currency) with their totals, then sends the one command `create-purchases`. Empty: "Nothing is
below its reorder point".
-}

import Api
import Api.Supply as Supply exposing (Suggestion)
import Context exposing (Context)
import Copy
import Copy.Sourcing as S
import Copy.Supply as T
import Date.Text
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Theme as Theme
import Route
import Wish exposing (Wish)


type alias Model =
    { rows : Remote (List Suggestion)
    , table : Table.State String
    , dialog : ConfirmDialog.State
    , wish : Wish
    , created : Maybe Int
    , query : String
    }


type Msg
    = Loaded (Result Remote.Problem (List Suggestion))
    | TableMsg Table.Msg
    | Ask
    | DialogMsg ConfirmDialog.Msg
    | Confirm
    | Cancel
    | Created (Result Remote.Problem (List String))
    | Retry
    | NoOp


type Out
    = Stay
    | SignedOut Remote.Problem


init : Model
init =
    { rows = Remote.NotAsked
    , table = Table.init "replenishment"
    , dialog = ConfirmDialog.init "replenishment-confirm"
    , wish = Wish.first
    , created = Nothing
    , query = ""
    }


load : (String -> String) -> String -> Cmd Msg
load scope query =
    Api.get (scope ("replenishment" ++ Route.withQuery query)) Supply.suggestionsDecoder Loaded


{-| A visit loads the suggestions fresh; the old rows stay on screen until the new ones come.
-}
enter : (String -> String) -> String -> Model -> ( Model, Cmd Msg )
enter scope query model =
    ( { model | query = query, rows = Remote.refresh model.rows |> loading }, load scope query )


loading : Remote a -> Remote a
loading remote =
    case remote of
        Remote.NotAsked ->
            Remote.Loading

        other ->
            other


update : (String -> String) -> String -> Msg -> Model -> ( Model, Cmd Msg, Out )
update scope keySeed msg model =
    case msg of
        Loaded result ->
            case result of
                Err failure ->
                    if Api.endsSession failure then
                        ( model, Cmd.none, SignedOut failure )

                    else
                        ( { model | rows = Remote.settle model.rows (Err failure) }, Cmd.none, Stay )

                Ok rows ->
                    ( { model | rows = Remote.settle model.rows (Ok rows) }, Cmd.none, Stay )

        NoOp ->
            ( model, Cmd.none, Stay )

        Retry ->
            ( { model | rows = Remote.Loading }, load scope model.query, Stay )

        TableMsg inner ->
            Table.update inner model.table |> (\( state, cmd ) -> ( { model | table = state }, Cmd.map TableMsg cmd, Stay ))

        Ask ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "replenishment-create" model.dialog
            in
            ( { model | dialog = dialog, created = Nothing, wish = Wish.next model.wish }, Cmd.map DialogMsg cmd, Stay )

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Stay ))

        Cancel ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, Stay )

            else
                closed model

        Confirm ->
            let
                key =
                    keySeed ++ "-replenish-" ++ Wish.number model.wish
            in
            ( { model | dialog = ConfirmDialog.setBusy model.dialog }
            , Supply.createPurchases scope key (selected model) Created
            , Stay
            )

        Created result ->
            case result of
                Err failure ->
                    ( { model | dialog = ConfirmDialog.setFailed failure model.dialog }
                    , Cmd.none
                    , if Api.endsSession failure then
                        SignedOut failure

                      else
                        Stay
                    )

                Ok records ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dialog
                    in
                    ( { model | dialog = dialog, table = Table.init "replenishment", created = Just (List.length records), rows = Remote.refresh model.rows }
                    , Cmd.batch [ Cmd.map DialogMsg cmd, Klar.focus "replenishment-created" NoOp, load scope model.query ]
                    , Stay
                    )


closed : Model -> ( Model, Cmd Msg, Out )
closed model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Stay )


selected : Model -> List Suggestion
selected model =
    let
        ids =
            Table.selectedIds Ids.string model.table
    in
    Remote.toMaybe model.rows
        |> Maybe.withDefault []
        |> List.filter (\s -> List.member s.id ids)


{-| What the command will make: one purchase per supplier, warehouse and currency, with its
lines and its total in NOK.
-}
groups : List Suggestion -> List { supplier : String, lines : Int, total : Int }
groups rows =
    let
        add s =
            Dict.update (String.join "|" [ s.supplier, s.warehouse, s.currency ])
                (\current ->
                    case current of
                        Just g ->
                            Just { g | lines = g.lines + 1, total = g.total + Money.toMinor s.amount }

                        Nothing ->
                            Just { supplier = s.supplierTitle, lines = 1, total = Money.toMinor s.amount }
                )
    in
    List.foldl add Dict.empty rows |> Dict.values


nok : Int -> Money.Money
nok minor =
    Money.fromMinor Money.nok minor |> Maybe.withDefault (Money.zero Money.nok)


overlays : Context -> (Msg -> msg) -> Model -> List (Overlay.Overlay msg)
overlays ctx toMsg model =
    let
        locale =
            ctx.locale

        made =
            groups (selected model)
    in
    [ ConfirmDialog.view (DialogMsg >> toMsg)
        [ ConfirmDialog.tone Theme.Info
        , ConfirmDialog.message (T.confirmMessage locale (List.length (selected model)))
        , ConfirmDialog.consequences (List.map (\g -> T.confirmConsequence locale g.supplier g.lines (Money.toString locale (nok g.total))) made)
        , ConfirmDialog.confirmLabel (T.confirmLabel locale)
        , ConfirmDialog.onConfirm (toMsg Confirm)
        , ConfirmDialog.onCancel (toMsg Cancel)
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (T.confirmQuestion locale (List.length made))
    ]


view : Context -> { toMsg : Msg -> msg } -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        picked =
            selected model

        canCreate =
            ctx.can "purchases.create-purchases" || ctx.user.actor.role == "procurement"
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.kind locale "replenishment")
            , PageHeader.subtitle (T.replenishmentIntro locale)
            , PageHeader.actions
                (if canCreate then
                    [ Button.view
                        [ Button.primary
                        , Button.icon Icon.plus
                        , Button.id "replenishment-create"
                        , Button.disabled (List.isEmpty picked)
                        , Button.onClick (config.toMsg Ask)
                        , Button.settings settings
                        ]
                        (T.createPurchases locale)
                    ]

                 else
                    []
                )
            ]
        , case model.created of
            Just n ->
                Alert.view [ Alert.tone Theme.Success, Alert.id "replenishment-created", Alert.settings settings ] (T.createdPurchases locale n)

            Nothing ->
                Html.text ""
        , Layout.stack [] (RemoteView.view [ RemoteView.id "replenishment-rows", RemoteView.onRetry (config.toMsg Retry), RemoteView.settings settings ] model.rows (table config ctx model org))
        ]


table : { toMsg : Msg -> msg } -> Context -> Model -> String -> List Suggestion -> List (Html msg)
table config ctx model org rows =
    let
        locale =
            ctx.locale

        int key label read =
            Table.int (Table.columnId key) label read [ Table.width 100 ]
    in
    [ Table.view (TableMsg >> config.toMsg)
        [ Table.ariaLabel (T.replenishmentList locale)
        , Table.rowId Ids.string .id
        , Table.rowLabel .title
        , Table.remote (Remote.Loaded rows)
        , Table.columns
            [ Table.link (Table.columnId "title") (T.product locale) { text = \s -> s.number ++ " · " ++ s.title, target = \s -> Link.internal (Route.href (Route.forRecord org "products" s.product)) } [ Table.minWidth 240 ]
            , Table.text (Table.columnId "supplier") (T.supplier locale) .supplierTitle [ Table.minWidth 160 ]
            , Table.text (Table.columnId "warehouse") (T.warehouse locale) .warehouseTitle [ Table.width 150 ]
            , int "available" (T.available locale) .available
            , int "demand" (T.demand locale) .demand
            , int "incoming" (T.incoming locale) .incoming
            , int "drafted" (T.drafted locale) .drafted
            , int "point" (T.point locale) .point
            , int "projected" (T.projected locale) .projected
            , Table.int (Table.columnId "quantity") (T.suggested locale) .quantity [ Table.width 100, Table.footerSum ]
            , Table.text (Table.columnId "currency") (T.currency locale) .currency [ Table.width 90 ]
            , Table.money (Table.columnId "amount") (T.amountNok locale) .amount [ Table.footerSum ]
            , Table.text (Table.columnId "due") (T.due locale) (.due >> Date.Text.short locale) [ Table.width 120 ]
            , Table.link (Table.columnId "offers")
                (S.offers locale)
                { text =
                    \_ ->
                        if ctx.can "rfqs.create" then
                            S.requestOffers locale

                        else
                            ""
                , target = \s -> Link.internal (Route.newRfq org { product = s.product, quantity = s.quantity, warehouse = s.warehouse, needBy = s.due, order = "" })
                }
                [ Table.unsortable, Table.width 150 ]
            ]
        , Table.groupBy (Table.columnId "supplier")
        , Table.selectable
        , Table.searchable
        , Table.searchPlaceholder (T.replenishmentList locale)
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.emptyState
            [ EmptyState.title (T.nothingBelow locale)
            , EmptyState.description (T.nothingBelowHint locale)
            ]
        , Table.settings ctx.settings
        ]
        model.table
    ]
