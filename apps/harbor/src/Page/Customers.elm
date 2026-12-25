module Page.Customers exposing (Model, Msg, Out, Row, enter, init, update, view)

{-| Screen 3, Customers (H10): the pattern later lists copy. A `ServerList` over
`P/customers`: search, sort, pages, the page's own filters (segment, on hold, has overdue)
as parameters of the list, the whole query in the address (`#/harbor/customers?search=..`),
the CSV link with the same filters, and an empty state that clears them.

The address loop guard is the library's: every address goes to `ServerList.fromQueryString`,
and an address the list wrote itself asks for nothing.

-}

import Api exposing (Failure)
import Api.Records exposing (Action)
import Context exposing (Context)
import Copy
import Copy.Sales as T
import Copy.Status as Status
import Date.Text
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
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Switch as Switch
import Klar.Table as Table
import Route
import Ui
import Url.Builder


type alias Row =
    { id : String
    , number : String
    , title : String
    , status : String
    , flags : List String
    , owner : String
    , city : String
    , openOrders : Int
    , balanceDue : Money
    , lastOrder : String
    }


type alias Model =
    { list : ServerList.State String Row
    , asked : Bool
    , create : Maybe Action
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Failure ( ServerList.Answer Row, Maybe Action ))
    | SetParam String String
    | ClearFilters


paramNames : List String
paramNames =
    [ "hold", "overdue", "segment" ]


segments : List String
segments =
    [ "private", "public", "education", "health", "export" ]


init : Model
init =
    { list =
        (ServerList.init "customers" []).state
            |> ServerList.setParamNames paramNames
            |> ServerList.setDefaultSort [ ( Table.columnId "title", Table.Ascending ) ]
            |> .state
    , asked = False
    , create = Nothing
    }


{-| What Main gives the page: the scoped path of the API, and what the page gives back: the
query the address should carry now (`Just`), or that the session ended (`Err`).
-}
type alias Out =
    Result () (Maybe String)


{-| An address arrived (the route was entered, Back, a reload): the list goes where it says.
-}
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
            follow scope model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Err () )

                    else
                        follow scope model (ServerList.update (ServerList.got request (Err (Api.failureProblem failure))) model.list)

                Ok ( answer, create ) ->
                    follow scope { model | create = create } (ServerList.update (ServerList.got request (Ok answer)) model.list)

        SetParam name value ->
            let
                others =
                    ServerList.params model.list |> List.filter (\( n, _ ) -> n /= name)
            in
            follow scope model (ServerList.setParams (( name, value ) :: others) model.list)

        ClearFilters ->
            follow scope model (ServerList.fromQueryString "" model.list)


follow : (String -> String) -> Model -> ServerList.Step String Row -> ( Model, Cmd Msg, Out )
follow scope model step =
    ( { model | list = step.state, asked = model.asked || not (List.isEmpty step.requests) }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map (\request -> Api.get (scope (requestPath "customers" request)) answerDecoder (Answered request)) step.requests
        )
    , Ok
        (if List.isEmpty step.requests then
            Nothing

         else
            Just (ServerList.toQueryString step.state)
        )
    )


{-| The server's names for the page's own filters: `flag` (segment:x, hold) and `overdue`.
-}
serverParams : List ( String, String ) -> List Url.Builder.QueryParameter
serverParams params =
    let
        value name =
            params |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""

        flags =
            List.filterMap identity
                [ if value "segment" /= "" then
                    Just ("segment:" ++ value "segment")

                  else
                    Nothing
                , if value "hold" == "true" then
                    Just "hold"

                  else
                    Nothing
                ]
    in
    (if List.isEmpty flags then
        []

     else
        [ Url.Builder.string "flag" (String.join "," flags) ]
    )
        ++ (if value "overdue" == "true" then
                [ Url.Builder.string "overdue" "true" ]

            else
                []
           )


requestPath : String -> ServerList.Request -> String
requestPath path request =
    case serverParams request.params of
        [] ->
            Api.listUrl path request.query

        own ->
            Api.listUrl path request.query ++ "&" ++ String.dropLeft 1 (Url.Builder.toQuery own)


exportPath : Model -> String
exportPath model =
    let
        query =
            ServerList.query model.list
    in
    Url.Builder.relative [ "customers", "export.csv" ] (Url.Builder.string "q" query.search :: serverParams (ServerList.params model.list))


answerDecoder : Decoder ( ServerList.Answer Row, Maybe Action )
answerDecoder =
    D.map3 (\rows total create -> ( { rows = rows, total = Just total }, create ))
        (D.field "items" (D.list rowDecoder))
        (D.field "total" D.int)
        (D.maybe (D.field "create" Api.Records.actionDecoder))


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> field "id" D.string
        |> field "number" D.string
        |> field "title" D.string
        |> field "status" D.string
        |> field "flags" (D.list D.string)
        |> field "owner" D.string
        |> field "city" D.string
        |> field "openOrders" D.int
        |> field "balanceDue" (Money.minorDecoder Money.nok)
        |> field "lastOrder" D.string


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)


segmentOf : Row -> String
segmentOf row =
    row.flags |> List.filter (String.startsWith "segment:") |> List.head |> Maybe.map (String.dropLeft 8) |> Maybe.withDefault ""


view : Context -> { toMsg : Msg -> msg, editor : Html msg, scope : String -> String } -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        param name =
            ServerList.params model.list |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""

        createButton =
            case model.create of
                Just _ ->
                    [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "customer-new", Button.href (Link.internal (Route.href (Route.Route org (Route.Item "customers" "new")))), Button.settings settings ] (T.newCustomer locale) ]

                Nothing ->
                    []

        exportButton =
            if ctx.can "export.csv" then
                [ Button.view [ Button.secondary, Button.icon Icon.download, Button.id "customers-export", Button.newTab, Button.href (Link.internal ("/api/v1/" ++ config.scope (exportPath model))), Button.settings settings ] (T.exportCsv locale) ]

            else
                []

        columns =
            [ Table.text (Table.columnId "number") (T.number locale) .number [ Table.width 110 ]
            , Table.link (Table.columnId "title") (T.name locale) { text = .title, target = \r -> Link.internal (Route.href (Route.forRecord org "customers" r.id)) } [ Table.minWidth 220 ]
            , Table.text (Table.columnId "segment") (T.segment locale) (segmentOf >> T.segmentName locale) [ Table.unsortable, Table.width 120 ]
            , Table.text (Table.columnId "city") (T.city locale) .city [ Table.unsortable, Table.width 130 ]
            , Table.text (Table.columnId "owner") (T.manager locale) .owner [ Table.width 140 ]
            , Table.status (Table.columnId "status") (Copy.state locale) (\r -> ( Ui.statusTone r.status, Status.name locale r.status )) [ Table.width 110 ]
            , Table.int (Table.columnId "openOrders") (T.openOrders locale) .openOrders [ Table.unsortable, Table.alignRight, Table.width 110 ]
            , Table.money (Table.columnId "balanceDue") (T.balanceDue locale) .balanceDue [ Table.unsortable ]
            , Table.text (Table.columnId "lastOrder") (T.lastOrder locale) (.lastOrder >> Date.Text.short locale) [ Table.unsortable, Table.width 120 ]
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (T.customers locale)
            , PageHeader.subtitle (T.customersIntro locale)
            , PageHeader.actions (createButton ++ exportButton)
            ]
        , config.editor
        , Layout.row [ Layout.gap 4, Layout.wrap ]
            [ SegmentedControl.view
                [ SegmentedControl.id "customers-segment"
                , SegmentedControl.label (T.segment locale)
                , SegmentedControl.options (SegmentedControl.option "" (T.allSegments locale) :: List.map (\s -> SegmentedControl.option s (T.segmentName locale s)) segments)
                , SegmentedControl.selected (param "segment")
                , SegmentedControl.onChange (SetParam "segment" >> config.toMsg)
                , SegmentedControl.settings settings
                ]
            , Switch.view [ Switch.id "customers-hold", Switch.label (T.onHold locale), Switch.checked (param "hold" == "true"), Switch.onCheck (boolParam "hold" >> config.toMsg), Switch.settings settings ]
            , Switch.view [ Switch.id "customers-overdue", Switch.label (T.hasOverdue locale), Switch.checked (param "overdue" == "true"), Switch.onCheck (boolParam "overdue" >> config.toMsg), Switch.settings settings ]
            ]
        , ServerList.viewTable (ListMsg >> config.toMsg)
            [ Table.ariaLabel (T.customerList locale)
            , Table.settings settings
            , Table.columns columns
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.searchable
            , Table.searchPlaceholder (T.searchCustomers locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title", "owner", "status" ])
            , Table.emptyState
                [ EmptyState.title (T.noCustomers locale)
                , EmptyState.description (T.noCustomersHint locale)
                , EmptyState.actions
                    (Button.view [ Button.secondary, Button.id "customers-clear", Button.onClick (config.toMsg ClearFilters), Button.settings settings ] (T.clearFilters locale)
                        :: createButton
                    )
                ]
            ]
            model.list
        ]


boolParam : String -> Bool -> Msg
boolParam name on =
    SetParam name
        (if on then
            "true"

         else
            ""
        )
