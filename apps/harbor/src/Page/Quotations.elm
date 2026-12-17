module Page.Quotations exposing (Model, Msg, Out, Row, enter, init, update, view)

{-| Screen 6, Quotations (H13), copied from `Page.Orders`: a `ServerList` over `P/quotations` with
search, sort, pages, the pipeline views (mine in draft, waiting for approval, expiring this
week, lost) as the `quick` parameter, and the whole query in the address. The views are kept in
the model until H24 stores them per user.
-}

import Api exposing (Failure)
import Context exposing (Context)
import Copy
import Copy.Quotation as Q
import Copy.Sales as T
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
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
import Route
import Ui
import Url.Builder


type alias Row =
    { id : String
    , number : String
    , title : String
    , status : String
    , owner : String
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
    [ "mine-draft", "review", "expiring", "lost" ]


init : Model
init =
    { list =
        (ServerList.init "quotations" startingViews).state
            |> ServerList.setParamNames [ "quick" ]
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


{-| As on Orders: a view's rule carries the quick filter, which is a parameter of the list.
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
    [ SavedViews.savedView "Mine, in draft" (quickRule "mine-draft")
    , SavedViews.savedView "Waiting for approval" (quickRule "review")
    , SavedViews.savedView "Expiring this week" (quickRule "expiring")
    , SavedViews.savedView "Lost" (quickRule "lost")
    ]


quickOf : List ( String, String ) -> String
quickOf params =
    params |> List.filter (\( n, _ ) -> n == "quick") |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""


requestPath : ServerList.Request -> String
requestPath request =
    case quickOf request.params of
        "" ->
            Api.listUrl "quotations" request.query

        quick ->
            Api.listUrl "quotations" request.query ++ "&" ++ String.dropLeft 1 (Url.Builder.toQuery [ Url.Builder.string "quick" quick ])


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
        (D.oneOf [ D.field "owner" D.string, D.succeed "" ])
        (D.field "date" D.string)
        (D.field "amount" (Money.minorDecoder Money.nok))


view : Context -> { toMsg : Msg -> msg } -> Model -> Html msg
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
            , Table.text (Table.columnId "date") (Q.validUntilColumn locale) .date [ Table.width 120 ]
            , Table.status (Table.columnId "status") (Copy.state locale) (\r -> ( Ui.statusTone r.status, r.status )) [ Table.width 120 ]
            , Table.text (Table.columnId "owner") (Q.preparer locale) .owner [ Table.width 110 ]
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.kind locale "quotations")
            , PageHeader.subtitle (Q.quotationsIntro locale)
            ]
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ ServerList.viewSavedViews (ListMsg >> config.toMsg) [ SavedViews.currentRule (quickRule (quickOf (ServerList.params model.list))), SavedViews.settings settings ] model.list
            , SegmentedControl.view
                [ SegmentedControl.id "quotations-quick"
                , SegmentedControl.label (T.quickFilter locale)
                , SegmentedControl.options (SegmentedControl.option "" (Q.allQuotations locale) :: List.map (\q -> SegmentedControl.option q (Q.quickName locale q)) quickFilters)
                , SegmentedControl.selected (quickOf (ServerList.params model.list))
                , SegmentedControl.onChange (SetQuick >> config.toMsg)
                , SegmentedControl.settings settings
                ]
            ]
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
