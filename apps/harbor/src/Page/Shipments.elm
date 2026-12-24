module Page.Shipments exposing (Model, Msg, Out, enter, init, update, view)

{-| Screen 17, Deliveries (H19): a `ServerList` over `P/shipments` with search, sort, pages, a
state filter as a parameter of the list and the whole query in the address. A row opens the
shipment (pick lines, actions, history); the board is one link away.
-}

import Api exposing (Failure)
import Context exposing (Context)
import Copy.Delivery as T
import Date.Text
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Table as Table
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
    , warehouse : String
    }


type alias Model =
    { list : ServerList.State String Row
    , asked : Bool
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Failure (ServerList.Answer Row))
    | SetStatus String
    | ClearFilters


statuses : List String
statuses =
    [ "planned", "picking", "packed", "dispatched", "delivered" ]


init : Model
init =
    { list =
        (ServerList.init "shipments" []).state
            |> ServerList.setParamNames (Narrowed.names "shipments")
            |> ServerList.setDefaultSort [ ( Table.columnId "date", Table.Ascending ) ]
            |> .state
    , asked = False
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

                Ok answer ->
                    follow scope model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        SetStatus value ->
            follow scope model (ServerList.setParams [ ( "status", value ) ] model.list)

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


statusOf : List ( String, String ) -> String
statusOf params =
    params |> List.filter (\( n, _ ) -> n == "status") |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""


requestPath : ServerList.Request -> String
requestPath request =
    case Narrowed.parameters request.params of
        [] ->
            Api.listUrl "shipments" request.query

        own ->
            Api.listUrl "shipments" request.query ++ "&" ++ String.dropLeft 1 (Url.Builder.toQuery own)


answerDecoder : Decoder (ServerList.Answer Row)
answerDecoder =
    D.map2 (\rows total -> { rows = rows, total = Just total })
        (D.field "items" (D.list rowDecoder))
        (D.field "total" D.int)


rowDecoder : Decoder Row
rowDecoder =
    D.map6 Row
        (D.field "id" D.string)
        (D.field "number" D.string)
        (D.field "title" D.string)
        (D.field "status" D.string)
        (D.field "date" D.string)
        (D.field "warehouseTitle" D.string)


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
            [ PageHeader.title (T.deliveries locale)
            , PageHeader.subtitle (T.deliveriesIntro locale)
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.id "shipments-board", Button.icon Icon.calendar, Button.href (Link.internal (Route.href { org = org, page = Route.Kind "delivery-board" })), Button.settings settings ] (T.openBoard locale) ]
            ]
        , SegmentedControl.view
            [ SegmentedControl.id "shipments-status"
            , SegmentedControl.label (T.stateLabel locale)
            , SegmentedControl.options (SegmentedControl.option "" (T.allDeliveries locale) :: List.map (\s -> SegmentedControl.option s (T.column locale s)) statuses)
            , SegmentedControl.selected (statusOf (ServerList.params model.list))
            , SegmentedControl.onChange (SetStatus >> config.toMsg)
            , SegmentedControl.settings settings
            ]
        , Narrowed.note ctx "shipments" (Route.listHref org "shipments" "") (List.filter (\( name, _ ) -> name /= "status") (ServerList.params model.list))
        , ServerList.viewTable (ListMsg >> config.toMsg)
            [ Table.ariaLabel (T.deliveriesList locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "number") (T.numberLabel locale) .number [ Table.width 120 ]
                , Table.link (Table.columnId "title") (T.shipment locale) { text = .title, target = \r -> Link.internal (Route.href (Route.forRecord org "shipments" r.id)) } [ Table.minWidth 240 ]
                , Table.text (Table.columnId "date") (T.date locale) (.date >> Date.Text.short locale) [ Table.width 120 ]
                , Table.text (Table.columnId "warehouse") (T.warehouse locale) .warehouse [ Table.unsortable, Table.width 160 ]
                , Table.status (Table.columnId "status") (T.stateLabel locale) (\r -> ( Ui.statusTone r.status, T.column locale r.status )) [ Table.width 140 ]
                ]
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.searchable
            , Table.searchPlaceholder (T.searchDeliveries locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title", "date", "status" ])
            , Table.emptyState
                [ EmptyState.title (T.noDeliveries locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "shipments-clear", Button.onClick (config.toMsg ClearFilters), Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]
