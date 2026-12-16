module Page.Orders exposing (Model, Msg, Out, Row, enter, init, update, view)

{-| Screen 8, Orders (H12), copied from `Page.Customers`: a `ServerList` over `P/orders` with
search, sort, pages, the quick filters (at risk, late, shortage, credit hold, to invoice) as a
parameter of the list, the whole query in the address and the CSV link with the same filter.
Three states per row: fulfilment (the record's status), financial and exception (its flags).
-}

import Api exposing (Failure)
import Context exposing (Context)
import Copy
import Copy.Sales as T
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money exposing (Money)
import Klar.PageHeader as PageHeader
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Theme as Theme
import Route
import Ui
import Url.Builder


type alias Row =
    { id : String
    , number : String
    , title : String
    , status : String
    , flags : List String
    , date : String
    , amount : Money
    }


type alias Model =
    { list : ServerList.State String Row
    , asked : Bool
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Failure (ServerList.Answer Row))
    | SetQuick String
    | ClearFilters


quickFilters : List String
quickFilters =
    [ "at-risk", "late", "shortage", "credit", "to-invoice" ]


init : Model
init =
    { list =
        (ServerList.init "orders" startingViews).state
            |> ServerList.setParamNames [ "quick" ]
            |> ServerList.setDefaultSort [ ( Table.columnId "date", Table.Ascending ) ]
            |> .state
    , asked = False
    }


{-| What the page gives back: the query the address should carry now (`Just`), or that the
session ended (`Err`).
-}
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


update : (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update scope msg model =
    case msg of
        ListMsg inner ->
            let
                step =
                    ServerList.update inner model.list

                before =
                    ServerList.activeView model.list |> Maybe.map .name

                after =
                    ServerList.activeView step.state |> Maybe.map .name
            in
            case ServerList.activeView step.state of
                Just applied ->
                    -- a view was applied: its rule carries the quick filter, which is a parameter here
                    if before /= after && viewQuick applied /= quickOf (ServerList.params step.state) then
                        follow scope model (ServerList.setParams [ ( "quick", viewQuick applied ) ] step.state)

                    else
                        follow scope model step

                Nothing ->
                    follow scope model step

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Err () )

                    else
                        follow scope model (ServerList.update (ServerList.got request (Err (Api.failureProblem failure))) model.list)

                Ok answer ->
                    follow scope model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        SetQuick value ->
            follow scope model (ServerList.setParams [ ( "quick", value ) ] model.list)

        ClearFilters ->
            follow scope model (ServerList.fromQueryString "" model.list)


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


{-| The quick filter travels in a saved view as a rule on one choice field; the list asks the server
by the `quick` parameter, so a view that is applied sets that parameter.
-}
quickRule : String -> Rule.Rule
quickRule quick =
    if quick == "" then
        Rule.emptyGroup

    else
        Rule.is "quick" quick


quickField : Rule.Field ()
quickField =
    Rule.choiceField "quick" "Quick" (List.map (\q -> { value = q, label = q }) quickFilters) (\_ -> "")


viewQuick : SavedViews.SavedView -> String
viewQuick view_ =
    Rule.valuesOf [ quickField ] "quick" view_.rule |> Maybe.andThen List.head |> Maybe.withDefault ""


startingViews : List SavedViews.SavedView
startingViews =
    [ SavedViews.savedView "Late orders" (quickRule "late"), SavedViews.savedView "Shortages" (quickRule "shortage") ]


quickOf : List ( String, String ) -> String
quickOf params =
    params |> List.filter (\( n, _ ) -> n == "quick") |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""


{-| The server's names: `late=true` is the time filter every dated kind has, the others are
`quick=<name>`.
-}
serverParams : List ( String, String ) -> List Url.Builder.QueryParameter
serverParams params =
    case quickOf params of
        "" ->
            []

        "late" ->
            [ Url.Builder.string "late" "true" ]

        quick ->
            [ Url.Builder.string "quick" quick ]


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


answerDecoder : Decoder (ServerList.Answer Row)
answerDecoder =
    D.map2 (\rows total -> { rows = rows, total = Just total })
        (D.field "items" (D.list rowDecoder))
        (D.field "total" D.int)


rowDecoder : Decoder Row
rowDecoder =
    D.map7 Row
        (D.field "id" D.string)
        (D.field "number" D.string)
        (D.field "title" D.string)
        (D.field "status" D.string)
        (D.field "flags" (D.list D.string))
        (D.field "date" D.string)
        (D.field "amount" (Money.minorDecoder Money.nok))


{-| The financial state from the flags: `fin:invoiced`, `fin:settled` or not invoiced.
-}
financialOf : Row -> String
financialOf row =
    row.flags |> List.filter (String.startsWith "fin:") |> List.head |> Maybe.map (String.dropLeft 4) |> Maybe.withDefault "not invoiced"


exceptionOf : Row -> String
exceptionOf row =
    row.flags |> List.filter (String.startsWith "exc:") |> List.head |> Maybe.map (String.dropLeft 4) |> Maybe.withDefault "none"


exceptionTone : String -> Theme.Tone
exceptionTone exception =
    if exception == "none" then
        Theme.Neutral

    else
        Theme.Warning


view : Context -> { toMsg : Msg -> msg, scope : String -> String } -> Model -> Html msg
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
            , Table.text (Table.columnId "date") (T.promised locale) .date [ Table.width 120 ]
            , Table.money (Table.columnId "amount") (T.netTotal locale) .amount []
            , Table.status (Table.columnId "status") (T.fulfilment locale) (\r -> ( Ui.statusTone r.status, r.status )) [ Table.width 120 ]
            , Table.status (Table.columnId "financial") (T.financial locale) (\r -> ( Theme.Neutral, financialOf r )) [ Table.unsortable, Table.width 120 ]
            , Table.status (Table.columnId "exception") (T.exception locale) (\r -> ( exceptionTone (exceptionOf r), exceptionOf r )) [ Table.unsortable, Table.width 110 ]
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.kind locale "orders")
            , PageHeader.subtitle (T.ordersIntro locale)
            , PageHeader.actions exportButton
            ]
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ ServerList.viewSavedViews (ListMsg >> config.toMsg) [ SavedViews.currentRule (quickRule (quickOf (ServerList.params model.list))), SavedViews.settings settings ] model.list
            , SegmentedControl.view
                [ SegmentedControl.id "orders-quick"
                , SegmentedControl.label (T.quickFilter locale)
                , SegmentedControl.options (SegmentedControl.option "" (T.allOrders locale) :: List.map (\q -> SegmentedControl.option q (T.quickName locale q)) quickFilters)
                , SegmentedControl.selected (quickOf (ServerList.params model.list))
                , SegmentedControl.onChange (SetQuick >> config.toMsg)
                , SegmentedControl.settings settings
                ]
            ]
        , ServerList.viewTable (ListMsg >> config.toMsg)
            [ Table.ariaLabel (T.orderList locale)
            , Table.settings settings
            , Table.columns columns
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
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
