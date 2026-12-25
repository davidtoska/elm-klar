module Page.Requests exposing (Model, Msg, Out, enter, init, update, view)

{-| Screen 24, Requests (H15), copied from `Page.Quotations`: a `ServerList` over `P/requests`
with search, sort, pages, a status filter as a parameter of the list and the whole query in the
address. A row opens the request page; "New request" is the server's own `create` action.
-}

import Api exposing (Failure)
import Api.Records exposing (Action)
import Command
import Context exposing (Context)
import Copy
import Copy.Portal as P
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
import Klar.Table as Table
import Route
import Ui
import Url.Builder


type alias Row =
    { id : String
    , number : String
    , title : String
    , party : String
    , status : String
    , owner : String
    , date : String
    , amount : Money
    }


type alias Model =
    { list : ServerList.State String Row
    , asked : Bool
    , create : Maybe Action
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Failure ( ServerList.Answer Row, Maybe Action ))
    | SetStatus String
    | ClearFilters


{-| The states to filter by; how a request is qualified is the seller's own work.
-}
statuses : Context -> List String
statuses ctx =
    if Context.outside ctx then
        [ "received", "clarification needed", "quoted" ]

    else
        [ "received", "qualified", "clarification needed", "quoted" ]


init : Model
init =
    { list =
        (ServerList.init "requests" []).state
            |> ServerList.setParamNames [ "status" ]
            |> ServerList.setDefaultSort [ ( Table.columnId "date", Table.Descending ) ]
            |> .state
    , asked = False
    , create = Nothing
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

                Ok ( answer, create ) ->
                    follow scope { model | create = create } (ServerList.update (ServerList.got request (Ok answer)) model.list)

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
    case statusOf request.params of
        "" ->
            Api.listUrl "requests" request.query

        status ->
            Api.listUrl "requests" request.query ++ "&" ++ String.dropLeft 1 (Url.Builder.toQuery [ Url.Builder.string "status" status ])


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
        (D.map2 (\number title -> String.replace (number ++ " · ") "" title) (D.field "number" D.string) (D.field "title" D.string))
        (D.field "party" D.string)
        (D.field "status" D.string)
        (D.oneOf [ D.field "owner" D.string, D.succeed "" ])
        (D.field "date" D.string)
        (D.field "amount" (Money.minorDecoder Money.nok))


view : Context -> { toMsg : Msg -> msg, command : Command.Msg -> msg, editor : Html msg, blocked : Bool } -> Model -> Html msg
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
            [ PageHeader.title (Copy.kind locale "requests")
            , PageHeader.subtitle (Copy.describe (Context.outside ctx) locale "requests")
            , PageHeader.actions
                (case model.create of
                    Just action ->
                        [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "request-new", Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings settings ] action.label ]

                    Nothing ->
                        []
                )
            ]
        , config.editor
        , SegmentedControl.view
            [ SegmentedControl.id "requests-status"
            , SegmentedControl.label (P.status locale)
            , SegmentedControl.options (SegmentedControl.option "" (Copy.all locale) :: List.map (\s -> SegmentedControl.option s (Status.name locale s)) (statuses ctx))
            , SegmentedControl.selected (statusOf (ServerList.params model.list))
            , SegmentedControl.onChange (SetStatus >> config.toMsg)
            , SegmentedControl.settings settings
            ]
        , ServerList.viewTable (ListMsg >> config.toMsg)
            [ Table.ariaLabel (P.requestsList locale)
            , Table.settings settings
            , Table.columns
                ([ Table.text (Table.columnId "number") (T.number locale) .number [ Table.width 110 ]
                 , Table.link (Table.columnId "title") (P.requestColumn locale) { text = .title, target = \r -> Link.internal (Route.href (Route.forRecord org "requests" r.id)) } [ Table.minWidth 240 ]
                 ]
                    ++ (if Context.outside ctx then
                            []

                        else
                            [ Table.text (Table.columnId "party") (P.customerFact locale) .party [ Table.minWidth 180, Table.unsortable ] ]
                       )
                    ++ [ Table.money (Table.columnId "amount") (P.amount locale) .amount []
                       , Table.text (Table.columnId "date") (P.due locale) (.date >> Date.Text.short locale) [ Table.width 120 ]
                       , Table.status (Table.columnId "status") (P.status locale) (\r -> ( Ui.statusTone r.status, Status.name locale r.status )) [ Table.width 140 ]
                       , Table.text (Table.columnId "owner") (P.owner locale) .owner [ Table.width 110 ]
                       ]
                )
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.searchable
            , Table.searchPlaceholder (P.searchRequests locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title", "date", "amount", "status" ])
            , Table.emptyState
                [ EmptyState.title (P.noRequests locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "requests-clear", Button.onClick (config.toMsg ClearFilters), Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]
