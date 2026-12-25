module Page.Invoices exposing (Model, Msg, enter, init, statusTone, update, view)

{-| All invoices (screen 34, staff): a `ServerList` whose query lives in the address
(a rule; `/invoices?tenant=12` is read as one), a filter bar on the server's filters, and above the table a
line of totals per currency taken from the server's `totals` (the sum over every matching row, not
only this page). The CSV export is the same query at `export.csv`.
-}

import Api
import Api.Billing as Billing exposing (Invoice, Total)
import Billing.TenantScope as TenantScope
import Context exposing (Context, Out(..))
import Copy.Invoices as Texts
import Html exposing (Html)
import Html.Attributes
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui


type alias Model =
    { list : ServerList.State Int Invoice
    , asked : Maybe ServerList.Request
    , totals : List Total
    , tenant : Maybe { id : String, name : String }
    , busy : Bool
    , keys : Api.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Invoice)
    | Answered ServerList.Request (Result Api.Failure ( ServerList.Answer Invoice, List Total ))
    | Open Invoice
    | GotTenant String (Result Api.Failure String)
    | RunBilling
    | Ran (Result Api.Failure ( Int, Int, Int ))


init : Model
init =
    { list = (ServerList.init "invoices" []).state
    , asked = Nothing
    , totals = []
    , tenant = Nothing
    , busy = False
    , keys = Api.initKeys
    }


enter : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context query model =
    let
        step =
            ServerList.fromQueryString (TenantScope.fromQuery query) model.list

        ( scoped, name ) =
            nameTenant context (TenantScope.tenantOf (ServerList.rule step.state)) model

        ( next, cmd, out ) =
            follow context scoped step
    in
    ( next, Cmd.batch [ cmd, name ], out )


{-| The filter bar offers the organisation the address named, by its name; the name comes a moment after
the id.
-}
nameTenant : Context -> Maybe String -> Model -> ( Model, Cmd Msg )
nameTenant context wanted model =
    case wanted of
        Just id ->
            if Maybe.map .id model.tenant == Just id then
                ( model, Cmd.none )

            else
                ( { model | tenant = Just { id = id, name = id } }
                , Api.request
                    { locale = Settings.locale context.settings
                    , method = "GET"
                    , path = "/api/tenants/" ++ id
                    , key = ""
                    , body = Nothing
                    , decoder = Decode.field "name" Decode.string
                    , toMsg = GotTenant id
                    }
                )

        Nothing ->
            ( model, Cmd.none )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, [ SessionEnded ] )

                    else
                        follow context model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

                Ok ( answer, totals ) ->
                    follow context { model | totals = totals } (ServerList.update (ServerList.got request (Ok answer)) model.list)

        GotTenant id result ->
            case result of
                Ok name ->
                    if Maybe.map .id model.tenant == Just id then
                        ( { model | tenant = Just { id = id, name = name } }, Cmd.none, [] )

                    else
                        ( model, Cmd.none, [] )

                Err _ ->
                    -- the chip keeps the number
                    ( model, Cmd.none, [] )

        RunBilling ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    ( key, keys ) =
                        Api.takeKey context.keySeed model.keys
                in
                ( { model | busy = True, keys = keys }
                , Api.request
                    { locale = Settings.locale context.settings
                    , method = "POST"
                    , path = "/api/billing/run"
                    , key = key
                    , body = Just (Encode.object [])
                    , decoder = Decode.map3 (\a b c -> ( a, b, c )) (Decode.field "created" Decode.int) (Decode.field "skipped" Decode.int) (Decode.field "applied" Decode.int)
                    , toMsg = Ran
                    }
                , []
                )

        Ran result ->
            let
                settled =
                    { model | busy = False, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok ( created, skipped, applied ) ->
                    let
                        ( next, cmd, out ) =
                            follow context settled (ServerList.refresh settled.list)
                    in
                    ( next, cmd, Notify Theme.Success (Texts.runResult (Settings.locale context.settings) created skipped applied) :: out )

                Err failure ->
                    if failure.status == 401 then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else
                        ( settled, Cmd.none, [ Notify Theme.Danger failure.message ] )

        Open invoice ->
            ( model, Cmd.none, [ Go (Route.href (Route.Invoice invoice.id)) ] )


follow : Context -> Model -> ServerList.Step Int Invoice -> ( Model, Cmd Msg, List Out )
follow context model step =
    let
        locale =
            Settings.locale context.settings
    in
    ( { model
        | list = step.state
        , asked = List.head (List.reverse step.requests) |> Maybe.map Just |> Maybe.withDefault model.asked
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map
                (\request ->
                    Api.request
                        { locale = locale
                        , method = "GET"
                        , path = Api.listUrl "invoices" (Billing.listParams (fields locale model.tenant) request ++ request.params) request
                        , key = ""
                        , body = Nothing
                        , decoder = Billing.answerDecoder
                        , toMsg = Answered request
                        }
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (withQuery (ServerList.toQueryString step.state)) ]
    )


withQuery : String -> String
withQuery query =
    if String.isEmpty query then
        Route.href Route.Invoices

    else
        Route.href Route.Invoices ++ "?" ++ query


fields : Locale -> Maybe { id : String, name : String } -> List (Rule.Field Invoice)
fields locale tenant =
    let
        pick id label options read =
            Rule.choiceField id label options read |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    in
    (case tenant of
        Just one ->
            [ Rule.choiceField "tenant" (Texts.colTenant locale) [ { value = one.id, label = one.name } ] (.tenantId >> String.fromInt)
                |> Rule.withOperators [ Rule.Is ]
            ]

        Nothing ->
            []
    )
        ++ [ pick "status" (Texts.filterStatus locale) (List.map (\s -> { value = s, label = Texts.statusName locale s }) Billing.statuses) .status
           , pick "currency" (Texts.filterCurrency locale) (List.map (\c -> { value = c, label = c }) Billing.currencies) (\i -> Money.currencyCode i.currency)
           , Rule.choiceField "overdue" (Texts.filterOverdue locale) [ { value = "true", label = Texts.overdueYes locale } ] (\i -> boolText i.overdue)
                |> Rule.withOperators [ Rule.Is ]
           , Rule.choiceField "dunning" (Texts.filterDunning locale) (List.map (\n -> { value = String.fromInt n, label = Texts.dunningStepName locale n }) [ 0, 1, 2, 3 ]) (\i -> String.fromInt i.dunningStep)
                |> Rule.withOperators [ Rule.Is ]
           , Rule.dateField "issued" (Texts.filterIssued locale) (\_ -> Nothing)
                |> Rule.withOperators [ Rule.OnOrAfter, Rule.OnOrBefore ]
           ]


boolText : Bool -> String
boolText flag =
    if flag then
        "true"

    else
        "false"


quick : Locale -> List ( String, Rule.Rule )
quick locale =
    [ ( Texts.statusName locale "open", Rule.allOf [ Rule.is "status" "open" ] )
    , ( Texts.quickOverdue locale, Rule.allOf [ Rule.is "overdue" "true" ] )
    , ( Texts.statusName locale "uncollectible", Rule.allOf [ Rule.is "status" "uncollectible" ] )
    ]


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "paid" ->
            Theme.Success

        "open" ->
            Theme.Info

        "uncollectible" ->
            Theme.Danger

        "void" ->
            Theme.Neutral

        _ ->
            Theme.Neutral


columns : Locale -> List (Table.Column Invoice Msg)
columns locale =
    [ Table.text (Table.columnId "number") (Texts.colNumber locale) .number [ Table.width 170 ]
    , Table.text (Table.columnId "tenant") (Texts.colTenant locale) .tenantName [ Table.minWidth 220 ]
    , Table.badge (Table.columnId "status") (Texts.colStatus locale) (\i -> ( statusTone i.status, Texts.statusName locale i.status )) [ Table.width 140 ]
    , Table.date (Table.columnId "issued") (Texts.colIssued locale) .issuedOn [ Table.width 120 ]
    , Table.date (Table.columnId "due") (Texts.colDue locale) .dueOn [ Table.width 120 ]
    , Table.money (Table.columnId "net") (Texts.colNet locale) .net [ Table.unsortable, Table.width 130 ]
    , Table.money (Table.columnId "vat") (Texts.colVat locale) .vat [ Table.unsortable, Table.width 120 ]
    , Table.money (Table.columnId "total") (Texts.colTotal locale) .total [ Table.width 140 ]
    , Table.money (Table.columnId "remaining") (Texts.colRemaining locale) .remaining [ Table.width 140 ]
    ]


totalsLine : Context -> Model -> Html Msg
totalsLine context model =
    let
        locale =
            Settings.locale context.settings

        one t =
            Html.span
                [ Html.Attributes.attribute "data-currency" (Money.currencyCode (Money.currencyOf t.total))
                , Html.Attributes.attribute "data-total-minor" (String.fromInt (Money.toMinor t.total))
                , Html.Attributes.attribute "data-net-minor" (String.fromInt (Money.toMinor t.net))
                , Html.Attributes.attribute "data-remaining-minor" (String.fromInt (Money.toMinor t.remaining))
                ]
                [ Text.caption (Texts.totalsOf locale { net = Money.toString locale t.net, total = Money.toString locale t.total, remaining = Money.toString locale t.remaining }) ]
    in
    Html.div [ Html.Attributes.id "invoice-totals" ]
        [ Layout.row [ Layout.gap 4, Layout.wrap ]
            (if List.isEmpty model.totals then
                [ Text.caption (Texts.totalsNone locale) ]

             else
                Text.caption (Texts.totalsLabel locale) :: List.map one model.totals
            )
        ]


exportLink : Context -> Model -> List (Html Msg)
exportLink context model =
    runButton context model ++ exportOnly context model


runButton : Context -> Model -> List (Html Msg)
runButton context model =
    if context.user.kind == "staff" && Context.can context "billing.run" then
        [ Button.view
            [ Button.primary
            , Button.id "invoices-run-billing"
            , Button.loading model.busy
            , Button.onClick RunBilling
            , Button.settings context.settings
            ]
            (Texts.runBilling (Settings.locale context.settings))
        ]

    else
        []


exportOnly : Context -> Model -> List (Html Msg)
exportOnly context model =
    case model.asked of
        Just request ->
            let
                locale =
                    Settings.locale context.settings
            in
            [ Button.view
                [ Button.secondary
                , Button.id "invoices-export"
                , Button.icon Icon.download
                , Button.href
                    (Link.serverFile
                        { url = Api.listUrl "invoices/export.csv" (Billing.listParams (fields locale model.tenant) request ++ request.params) request
                        , fileName = "invoices.csv"
                        }
                    )
                , Button.settings context.settings
                ]
                (Texts.exportCsv locale)
            ]

        Nothing ->
            []


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header = Ui.pageHeader { title = Texts.title locale, subtitle = Texts.intro locale, actions = exportLink context model }
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale model.tenant)
                , FilterBar.quick (quick locale)
                , FilterBar.ariaLabel (Texts.filterBarLabel locale)
                , FilterBar.settings context.settings
                ]
                model.list
            , totalsLine context model
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (Texts.tableLabel locale)
                , Table.settings context.settings
                , Table.columns (columns locale)
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (Texts.searchPlaceholder locale)
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.onRowClick Open
                , Table.emptyState [ EmptyState.title (Texts.emptyTitle locale), EmptyState.description (Texts.emptyText locale) ]
                ]
                model.list
            ]
    }
