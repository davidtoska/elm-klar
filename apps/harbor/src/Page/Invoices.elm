module Page.Invoices exposing (Model, Msg, Out, enter, init, update, view)

{-| Screen 21, Invoices (H20): a `ServerList` over `P/invoices` (customer and supplier invoices) with
search, sort, pages, a state filter and an "overdue" switch as parameters of the list and the whole
query in the address. A row opens the invoice page.
-}

import Api exposing (Failure)
import Api.Finance
import Api.Records exposing (Action)
import Command
import Context exposing (Context)
import Copy.Finance as T
import Copy.Invoice as I
import Date.Text
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money exposing (Money)
import Klar.PageHeader as PageHeader
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Switch as Switch
import Klar.Table as Table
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
    , date : String
    , amount : Money
    , supplier : Bool
    , open : Money
    , party : String
    , flags : List String
    }


type alias Model =
    { list : ServerList.State String Row
    , views : Views.Model
    , asked : Bool
    , create : Maybe Action
    }


type Msg
    = ViewsMsg Views.Msg
    | ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Failure Answer)
    | SetParam String String
    | ClearFilters


{-| The list's own filters: the state, whose invoice, past due and a difference found by the match.
-}
filterNames : List String
filterNames =
    [ "status", "direction", "overdue", "variance", "customer", "quick" ]


statuses : List String
statuses =
    [ "issued", "matched", "disputed", "partially settled", "settled", "credited", "voided" ]


init : Model
init =
    { list =
        (ServerList.init "invoices" []).state
            |> ServerList.setParamNames filterNames
            |> ServerList.setViewParamNames filterNames
            |> ServerList.setDefaultSort [ ( Table.columnId "date", Table.Descending ) ]
            |> .state
    , views = Views.init
    , asked = False
    , create = Nothing
    }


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


update : Views.Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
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

                Ok answer ->
                    follow env { model | create = answer.create } (ServerList.update (ServerList.got request (Ok answer.page)) model.list)

        SetParam name value ->
            follow env model (ServerList.setParams (( name, value ) :: List.filter (\( n, _ ) -> n /= name) (ServerList.params model.list)) model.list)

        ClearFilters ->
            follow env model (ServerList.fromQueryString "" model.list)


follow : Views.Env -> Model -> ServerList.Step String Row -> ( Model, Cmd Msg, Out )
follow env model step =
    let
        ( views, viewsCmd ) =
            Views.sync env "invoices" step.save (ServerList.savedViews step.state) model.views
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


paramOf : String -> List ( String, String ) -> String
paramOf name params =
    params |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""


filters : List ( String, String ) -> List Url.Builder.QueryParameter
filters params =
    List.filterMap
        (\( name, value ) ->
            case ( name, value ) of
                ( _, "" ) ->
                    Nothing

                ( "direction", side ) ->
                    Just (Url.Builder.string "flag" ("dir:" ++ side))

                ( "variance", _ ) ->
                    Just (Url.Builder.string "variance" "true")

                _ ->
                    Just (Url.Builder.string name value)
        )
        params


requestPath : ServerList.Request -> String
requestPath request =
    Api.listUrl "invoices" request.query
        ++ (case Url.Builder.toQuery (filters request.params) of
                "" ->
                    ""

                query ->
                    "&" ++ String.dropLeft 1 query
           )


type alias Answer =
    { page : ServerList.Answer Row, create : Maybe Action }


answerDecoder : Decoder Answer
answerDecoder =
    D.map3 (\rows total create -> { page = { rows = rows, total = Just total }, create = create })
        (D.field "items" (D.list rowDecoder))
        (D.field "total" D.int)
        (D.oneOf [ D.field "create" (D.nullable Api.Records.actionDecoder), D.succeed Nothing ])


rowDecoder : Decoder Row
rowDecoder =
    let
        currency =
            D.oneOf [ D.field "currency" D.string, D.succeed "NOK" ]
    in
    D.map8 (\id number title status date amount supplier ( open, party, flags ) -> Row id number title status date amount supplier open party flags)
        (D.field "id" D.string)
        (D.field "number" D.string)
        (D.field "title" D.string)
        (D.field "status" D.string)
        (D.field "date" D.string)
        (D.map2 Api.Finance.money currency (D.field "amount" D.int))
        (D.map (\supplier -> supplier /= "") (D.oneOf [ D.field "supplier" D.string, D.succeed "" ]))
        (D.map3 (\open party flags -> ( open, party, flags ))
            (D.map2 Api.Finance.money currency (D.field "open" D.int))
            (D.field "party" D.string)
            (D.field "flags" (D.list D.string))
        )


view : Context -> { toMsg : Msg -> msg, command : Command.Msg -> msg, editor : Html msg, blocked : Bool, scope : String -> String } -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        customer =
            ctx.user.actor.role == "customer"

        value name =
            paramOf name (ServerList.params model.list)

        segmented name label options =
            SegmentedControl.view
                [ SegmentedControl.id ("invoices-" ++ name)
                , SegmentedControl.label label
                , SegmentedControl.options options
                , SegmentedControl.selected (value name)
                , SegmentedControl.onChange (SetParam name >> config.toMsg)
                , SegmentedControl.settings settings
                ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (T.invoices locale)
            , PageHeader.subtitle
                (if customer then
                    T.invoicesOwnIntro locale

                 else
                    T.invoicesIntro locale
                )
            , PageHeader.actions
                (List.filterMap identity
                    [ if ctx.can "export.csv" then
                        Just (Button.view [ Button.secondary, Button.icon Icon.download, Button.newTab, Button.id "invoices-export", Button.settings settings, Button.href (Link.internal ("/api/v1/" ++ config.scope (exportPath model))) ] (T.exportCsv locale))

                      else
                        Nothing
                    , model.create
                        |> Maybe.map (\action -> Button.view [ Button.primary, Button.icon Icon.plus, Button.id "invoice-new", Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings settings ] action.label)
                    ]
                )
            ]
        , config.editor
        , if customer then
            Html.text ""

          else
            segmented "direction"
                (T.direction locale)
                [ SegmentedControl.option "" (T.allInvoices locale), SegmentedControl.option "customer" (T.toCustomers locale), SegmentedControl.option "supplier" (T.fromSuppliers locale) ]
        , segmented "status"
            (T.stateLabel locale)
            (SegmentedControl.option "" (T.allInvoices locale) :: List.map (\s -> SegmentedControl.option s (T.stateName locale s)) statuses)
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            (ServerList.viewSavedViews (ListMsg >> config.toMsg) (Views.attributes settings (ViewsMsg >> config.toMsg) model.views) model.list
                :: toggle ctx config "overdue" (value "overdue") (T.overdueOnly locale)
                :: (if customer then
                        []

                    else
                        [ toggle ctx config "variance" (value "variance") (T.varianceOnly locale) ]
                   )
            )
        , Narrowed.note ctx "invoices" (Route.listHref org "invoices" "") (List.filter (\( name, _ ) -> List.member name [ "customer", "quick" ]) (ServerList.params model.list))
        , ServerList.viewTable (ListMsg >> config.toMsg)
            [ Table.ariaLabel (T.invoicesList locale)
            , Table.settings settings
            , Table.columns
                ([ Table.link (Table.columnId "number") (T.numberLabel locale) { text = .number, target = \r -> Link.internal (Route.href (Route.forRecord org "invoices" r.id)) } [ Table.width 120 ]
                 ]
                    ++ (if customer then
                            []

                        else
                            [ Table.text (Table.columnId "party") (T.partyLabel locale) .party [ Table.unsortable, Table.minWidth 160 ] ]
                       )
                    ++ [ Table.status (Table.columnId "status") (T.stateLabel locale) (\r -> ( Ui.statusTone r.status, T.stateName locale r.status )) [ Table.width 150 ]
                       , Table.text (Table.columnId "date") (T.dueLabel locale) (.date >> Date.Text.short locale) [ Table.width 120 ]
                       , Table.money (Table.columnId "amount") (T.netLabel locale) .amount []
                       , Table.money (Table.columnId "open") (T.openLabel locale) .open [ Table.unsortable ]
                       ]
                    ++ (if customer then
                            []

                        else
                            [ Table.text (Table.columnId "variance") (I.variance locale) (.flags >> remark locale) [ Table.unsortable, Table.width 110 ] ]
                       )
                )
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.searchable
            , Table.searchPlaceholder (T.searchInvoices locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "date", "amount", "status" ])
            , Table.emptyState
                [ EmptyState.title (T.noInvoices locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "invoices-clear", Button.onClick (config.toMsg ClearFilters), Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]


toggle : Context -> { config | toMsg : Msg -> msg } -> String -> String -> String -> Html msg
toggle ctx config name value label =
    Switch.view
        [ Switch.id ("invoices-" ++ name)
        , Switch.checked (value == "true")
        , Switch.onCheck
            (\on ->
                config.toMsg
                    (SetParam name
                        (if on then
                            "true"

                         else
                            ""
                        )
                    )
            )
        , Switch.label label
        , Switch.settings ctx.settings
        ]


{-| The difference the match found, or that the reference is used before.
-}
remark : Locale -> List String -> String
remark locale flags =
    if List.member "dup" flags then
        I.duplicate locale

    else
        flags
            |> List.filter (String.startsWith "var:")
            |> List.head
            |> Maybe.map (String.dropLeft 4 >> I.varianceKind locale)
            |> Maybe.withDefault ""


exportPath : Model -> String
exportPath model =
    Url.Builder.relative [ "invoices", "export.csv" ] (Url.Builder.string "q" (ServerList.query model.list).search :: filters (ServerList.params model.list))
