module Page.PriceList exposing (Config, Model, Msg, enter, init, loaded, update, view)

{-| One price list (H37): what each product costs today by category, and the changes made for the list.
"New price change" is the server's own form with the day the prices apply from.
-}

import Api exposing (Failure)
import Api.Pricing as Pricing exposing (Change, Line, PriceList)
import Api.Sourcing exposing (money)
import Command
import Context exposing (Context)
import Copy.Import
import Copy.Pricing as T
import Date.Text
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Route
import Ui


type alias Model =
    { list : String, tabs : Tabs.State String, lines : Remote (List Line), table : Table.State String, changes : Table.State String }


type Msg
    = TabsMsg (Tabs.Msg String)
    | LinesCame String (Result Failure (List Line))
    | TableMsg Table.Msg
    | ChangesMsg Table.Msg
    | Retry


init : Model
init =
    { list = "", tabs = Tabs.init "list-categories" "", lines = Remote.NotAsked, table = Table.init "list-prices", changes = Table.init "list-changes-table" }


enter : String -> Model -> Model
enter list model =
    if model.list == list then
        model

    else
        { init | list = list }


loaded : (String -> String) -> PriceList -> Model -> ( Model, Cmd Msg )
loaded scope list model =
    ask scope
        { model
            | tabs =
                if List.any (\c -> c.id == Tabs.active model.tabs) list.categories then
                    model.tabs

                else
                    Tabs.setActive (List.head list.categories |> Maybe.map .id |> Maybe.withDefault "") model.tabs
        }


ask : (String -> String) -> Model -> ( Model, Cmd Msg )
ask scope model =
    ( { model | lines = Remote.refresh model.lines }, Pricing.pricesOf scope "price-lists" model.list (Tabs.active model.tabs) (LinesCame (Tabs.active model.tabs)) )


update : (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Maybe Failure )
update scope msg model =
    case msg of
        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs
            in
            if Tabs.active tabs == Tabs.active model.tabs then
                ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, Nothing )

            else
                ask scope { model | tabs = tabs, lines = Remote.Loading } |> (\( next, prices ) -> ( next, Cmd.batch [ Cmd.map TabsMsg cmd, prices ], Nothing ))

        LinesCame category result ->
            if category /= Tabs.active model.tabs then
                ( model, Cmd.none, Nothing )

            else
                ( { model | lines = Remote.settle model.lines (Result.mapError Api.failureProblem result) }
                , Cmd.none
                , case result of
                    Err failure ->
                        if failure.status == 401 then
                            Just failure

                        else
                            Nothing

                    Ok _ ->
                        Nothing
                )

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, Nothing ))

        ChangesMsg inner ->
            Table.update inner model.changes |> (\( table, cmd ) -> ( { model | changes = table }, Cmd.map ChangesMsg cmd, Nothing ))

        Retry ->
            ask scope model |> (\( next, cmd ) -> ( next, cmd, Nothing ))


type alias Config msg =
    { toMsg : Msg -> msg, command : Command.Msg -> msg, refresh : msg, editor : Html msg, blocked : Bool }


view : Context -> Config msg -> Model -> Remote PriceList -> Html msg
view ctx config model remote =
    let
        locale =
            ctx.locale

        list =
            Remote.toMaybe remote
    in
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (list |> Maybe.map .title |> Maybe.withDefault (T.loading locale))
            , PageHeader.subtitle (T.listIntro locale)
            , PageHeader.backLink { href = Route.href (Route.forKind ctx.user.actor.org "price-lists"), label = T.lists locale }
            , PageHeader.actions
                (list
                    |> Maybe.map .actions
                    |> Maybe.withDefault []
                    |> List.map (\action -> Button.view [ Button.primary, Button.icon Icon.plus, Button.id ("action-" ++ action.id), Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings ctx.settings ] action.label)
                    |> List.append
                        (if ctx.can "imports.create" && (Maybe.map .standard list |> Maybe.withDefault False) then
                            [ Button.view [ Button.secondary, Button.icon Icon.upload, Button.id "import-prices", Button.href (Link.internal (Route.href (Route.forRecord ctx.user.actor.org "imports" "prices"))), Button.settings ctx.settings ] (Copy.Import.title locale) ]

                         else
                            []
                        )
                )
            ]
        , config.editor
        , Layout.stack [ Layout.gap 5 ] (RemoteView.view [ RemoteView.id "price-list", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] remote (body ctx config model))
        ]


body : Context -> Config msg -> Model -> PriceList -> List (Html msg)
body ctx config model list =
    let
        locale =
            ctx.locale
    in
    [ if list.standard then
        Text.paragraph (T.standard locale)

      else
        Html.text ""
    , Card.view [ Card.title (T.changes locale), Card.id "list-changes" ]
        [ if List.isEmpty list.changes then
            Text.muted (T.noChanges locale)

          else
            changesTable ctx config model list.changes
        ]
    , Card.view [ Card.title (T.prices locale), Card.id "list-prices-card" ]
        [ Tabs.view (TabsMsg >> config.toMsg)
            [ Tabs.ariaLabel (T.categories locale)
            , Tabs.settings ctx.settings
            , Tabs.tabs (List.map (\c -> Tabs.tab c.id (Locale.pick locale { en = c.nameEn, nb = c.nameNb }) |> Tabs.withCount c.products |> Tabs.withPanel (\_ -> pricesTable ctx config model list)) list.categories)
            ]
            model.tabs
        ]
    ]


changesTable : Context -> Config msg -> Model -> List Change -> Html msg
changesTable ctx config model changes =
    let
        locale =
            ctx.locale
    in
    Table.view (ChangesMsg >> config.toMsg)
        [ Table.ariaLabel (T.changes locale)
        , Table.settings ctx.settings
        , Table.rowId Ids.string .id
        , Table.rowLabel .number
        , Table.remote (Remote.Loaded changes)
        , Table.columns
            [ Table.link (Table.columnId "number") (T.number locale) { text = .number, target = \c -> Link.internal (Route.href (Route.forRecord ctx.user.actor.org "price-changes" c.id)) } [ Table.width 130 ]
            , Table.text (Table.columnId "from") (T.validFrom locale) (.validFrom >> Date.Text.short locale) [ Table.width 130 ]
            , Table.int (Table.columnId "changed") (T.changed locale) .changed [ Table.width 130 ]
            , Table.text (Table.columnId "by") (T.by locale) .by [ Table.width 140 ]
            , Table.status (Table.columnId "status") (T.state locale) (\c -> ( Ui.statusTone c.status, T.stateName locale c.status )) [ Table.minWidth 200 ]
            ]
        , Table.sortableColumns []
        , Table.pageSizes [ 10, 25, 50 ]
        ]
        model.changes


pricesTable : Context -> Config msg -> Model -> PriceList -> Html msg
pricesTable ctx config model list =
    let
        locale =
            ctx.locale

        amount get =
            get >> money list.currency
    in
    Table.view (TableMsg >> config.toMsg)
        [ Table.ariaLabel (T.prices locale)
        , Table.settings ctx.settings
        , Table.rowId Ids.string .product
        , Table.rowLabel .title
        , Table.remote model.lines
        , Table.onRetry (config.toMsg Retry)
        , Table.searchable
        , Table.columns
            [ Table.link (Table.columnId "product") (T.product locale) { text = \l -> l.sku ++ " · " ++ l.title, target = \l -> Link.internal (Route.href (Route.forRecord ctx.user.actor.org "products" l.product)) } [ Table.minWidth 240 ]
            , Table.money (Table.columnId "cost") (T.cost locale) (amount .cost) [ Table.width 140 ]
            , Table.money (Table.columnId "price") (T.today locale) (amount .price) [ Table.width 140 ]
            , Table.int (Table.columnId "margin") (T.marginNow locale) (\l -> round (toFloat (l.price - l.cost) * 100 / toFloat (max 1 l.price))) [ Table.width 130 ]
            ]
        , Table.pageSizes [ 25, 50, 100 ]
        ]
        model.table
