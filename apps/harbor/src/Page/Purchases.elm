module Page.Purchases exposing (Model, Msg, Out, enter, init, update, view)

{-| Screen 14, Purchases (H17): a `ServerList` over `P/purchases` with search, sort, pages, a
state filter as a parameter of the list and the whole query in the address. A row opens the
purchase page; the late ones say so in a column.
-}

import Api exposing (Failure)
import Api.Records
import Context exposing (Context)
import Copy
import Copy.Supply as T
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money exposing (Money)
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
    , amount : Money
    , lines : Int
    , late : Bool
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
    [ "draft", "awaiting approval", "approved", "placed", "partially received", "received" ]


init : Model
init =
    { list =
        (ServerList.init "purchases" []).state
            |> ServerList.setParamNames (Narrowed.names "purchases")
            |> ServerList.setDefaultSort [ ( Table.columnId "date", Table.Descending ) ]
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
            , PageHeader.subtitle (Copy.description locale "purchases")
            ]
        , SegmentedControl.view
            [ SegmentedControl.id "purchases-status"
            , SegmentedControl.label (T.statusLabel locale)
            , SegmentedControl.options (SegmentedControl.option "" (Copy.kind locale "purchases") :: List.map (\s -> SegmentedControl.option s (T.stepLabel locale s)) statuses)
            , SegmentedControl.selected (statusOf (ServerList.params model.list))
            , SegmentedControl.onChange (SetStatus >> config.toMsg)
            , SegmentedControl.settings settings
            ]
        , Narrowed.note ctx "purchases" (Route.listHref org "purchases" "") (List.filter (\( name, _ ) -> name /= "status") (ServerList.params model.list))
        , ServerList.viewTable (ListMsg >> config.toMsg)
            [ Table.ariaLabel (T.purchasesList locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "number") (T.number locale) .number [ Table.width 110 ]
                , Table.link (Table.columnId "title") (T.supplier locale) { text = .title, target = \r -> Link.internal (Route.href (Route.forRecord org "purchases" r.id)) } [ Table.minWidth 240 ]
                , Table.text (Table.columnId "lines") (T.lines locale) (.lines >> String.fromInt) [ Table.unsortable, Table.alignRight, Table.width 80 ]
                , Table.text (Table.columnId "date") (T.expected locale) .date [ Table.width 120 ]
                , Table.money (Table.columnId "amount") (T.total locale) .amount []
                , Table.status (Table.columnId "status") (T.statusLabel locale) (\r -> ( Ui.statusTone r.status, r.status )) [ Table.width 160 ]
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
