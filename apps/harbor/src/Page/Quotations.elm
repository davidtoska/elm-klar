module Page.Quotations exposing (Model, Msg, Out, Row, enter, init, update, view)

{-| Screen 6, Quotations (H13), copied from `Page.Orders`: a `ServerList` over `P/quotations` with
search, sort, pages, the pipeline views (mine in draft, waiting for approval, expiring this
week, lost) as the `quick` parameter, and the whole query in the address. The views are kept in
the model until H24 stores them per user.
-}

import Api exposing (Failure)
import Api.Records exposing (Action)
import Command
import Context exposing (Context)
import Copy
import Copy.Quotation as Q
import Copy.Report
import Copy.Sales as T
import Copy.Status as Status
import Date.Text
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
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
import Views


type alias Row =
    { id : String
    , number : String
    , title : String
    , status : String
    , owner : String
    , date : String
    , amount : Money
    , marginBp : Maybe Int
    , lostReason : String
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
    | Answered ServerList.Request (Result Failure ( ServerList.Answer Row, Maybe Action ))
    | SetQuick String
    | ClearFilters


quickFilters : List String
quickFilters =
    [ "mine-draft", "review", "expiring", "lost" ]


init : Model
init =
    { list =
        (ServerList.init "quotations" []).state
            |> ServerList.setParamNames (Narrowed.names "quotations")
            |> ServerList.setViewParamNames [ "quick" ]
            |> ServerList.setDefaultSort [ ( Table.columnId "date", Table.Ascending ) ]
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

                Ok ( answer, create ) ->
                    follow env { model | create = create } (ServerList.update (ServerList.got request (Ok answer)) model.list)

        SetQuick value ->
            follow env model (ServerList.setParams [ ( "quick", value ) ] model.list)

        ClearFilters ->
            follow env model (ServerList.fromQueryString "" model.list)


follow : Views.Env -> Model -> ServerList.Step String Row -> ( Model, Cmd Msg, Out )
follow env model step =
    let
        ( views, viewsCmd ) =
            Views.sync env "quotations" step.save (ServerList.savedViews step.state) model.views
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


quickOf : List ( String, String ) -> String
quickOf params =
    params |> List.filter (\( n, _ ) -> n == "quick") |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""


requestPath : ServerList.Request -> String
requestPath request =
    case Narrowed.parameters request.params of
        [] ->
            Api.listUrl "quotations" request.query

        own ->
            Api.listUrl "quotations" request.query ++ "&" ++ String.dropLeft 1 (Url.Builder.toQuery own)


answerDecoder : Decoder ( ServerList.Answer Row, Maybe Action )
answerDecoder =
    D.map3 (\rows total create -> ( { rows = rows, total = Just total }, create ))
        (D.field "items" (D.list rowDecoder))
        (D.field "total" D.int)
        (D.maybe (D.field "create" Api.Records.actionDecoder))


rowDecoder : Decoder Row
rowDecoder =
    D.map8 (\id number title status owner date amount margin -> Row id number title status owner date amount margin)
        (D.field "id" D.string)
        (D.field "number" D.string)
        (D.field "title" D.string)
        (D.field "status" D.string)
        (D.oneOf [ D.field "owner" D.string, D.succeed "" ])
        (D.field "date" D.string)
        (D.field "amount" (Money.minorDecoder Money.nok))
        (D.oneOf [ D.field "marginBp" (D.nullable D.int), D.succeed Nothing ])
        |> D.map2 (|>) (D.oneOf [ D.field "lostReason" D.string, D.succeed "" ])


{-| "30,0 %": the margin is null for a role without `margin.read` and a quotation without lines.
-}
marginText : Context -> Row -> String
marginText ctx row =
    Maybe.map (\bp -> Format.decimal ctx.locale 1 (toFloat bp / 100) ++ " %") row.marginBp |> Maybe.withDefault ""


view : Context -> { toMsg : Msg -> msg, command : Command.Msg -> msg, editor : Html msg, blocked : Bool } -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        columns =
            [ Table.text (Table.columnId "number") (T.number locale) .number [ Table.width 110 ]
            , Table.link (Table.columnId "title") (Q.quotationCustomer locale) { text = .title, target = \r -> Link.internal (Route.href (Route.forRecord org "quotations" r.id)) } [ Table.minWidth 240 ]
            , Table.money (Table.columnId "amount") (T.netTotal locale) .amount []
            ]
                ++ (if ctx.can "margin.read" then
                        [ Table.text (Table.columnId "margin") (Q.marginPercent locale) (marginText ctx) [ Table.width 100, Table.alignRight ] ]

                    else
                        []
                   )
                ++ [ Table.text (Table.columnId "date") (Q.validUntilColumn locale) (.date >> Date.Text.short locale) [ Table.width 120 ]
                   , Table.status (Table.columnId "status") (Copy.state locale) (\r -> ( Ui.statusTone r.status, Status.name locale r.status )) [ Table.width 120 ]
                   , Table.text (Table.columnId "owner") (Q.preparer locale) .owner [ Table.width 110 ]
                   , Table.text (Table.columnId "lostReason") (Q.lostReason locale) (.lostReason >> Copy.Report.lostReason locale) [ Table.width 140 ]
                   ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.kind locale "quotations")
            , PageHeader.subtitle (Q.quotationsIntro locale)
            , PageHeader.actions
                (case model.create of
                    Just action ->
                        -- The server's `create` (customer and title); the workspace adds the lines.
                        [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "quotation-new", Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings settings ] (Q.newQuotation locale) ]

                    Nothing ->
                        []
                )
            ]
        , config.editor
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ ServerList.viewSavedViews (ListMsg >> config.toMsg) (Views.attributes settings (ViewsMsg >> config.toMsg) model.views) model.list
            , SegmentedControl.view
                [ SegmentedControl.id "quotations-quick"
                , SegmentedControl.label (T.quickFilter locale)
                , SegmentedControl.options (SegmentedControl.option "" (Q.allQuotations locale) :: List.map (\q -> SegmentedControl.option q (Q.quickName locale q)) quickFilters)
                , SegmentedControl.selected (quickOf (ServerList.params model.list))
                , SegmentedControl.onChange (SetQuick >> config.toMsg)
                , SegmentedControl.settings settings
                ]
            ]
        , Narrowed.note ctx "quotations" (Route.listHref org "quotations" "") (List.filter (\( name, value ) -> name /= "quick" || not (List.member value quickFilters)) (ServerList.params model.list))
        , ServerList.viewTable (ListMsg >> config.toMsg)
            [ Table.ariaLabel (Q.quotationList locale)
            , Table.settings settings
            , Table.columns columns
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.searchable
            , Table.searchPlaceholder (Q.searchQuotations locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title", "date", "amount", "status", "owner" ])
            , Table.emptyState
                [ EmptyState.title (Q.noQuotations locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "quotations-clear", Button.onClick (config.toMsg ClearFilters), Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]
