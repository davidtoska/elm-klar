module Page.Journal exposing (Model, Msg, enter, init, update, view)

{-| The journal (screen 6): a `ServerList` whose query and filters live in the address
(`/journal?source=manual&status=posted&page=2`). Saved views are kept on the server per person;
the CSV link is the server's file of everything that matches the filters and the search.
-}

import Api
import Api.Journal
import Context exposing (Context)
import Copy
import Copy.Journal as Words
import Copy.Lists as Lists
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url
import Url.Builder


type alias Model =
    { list : ServerList.State Int Api.Journal.EntryRow
    , filters : Filters
    , views : SavedViews.State
    , viewsLoad : Remote (List SavedViews.SavedView)
    , keys : Api.Keys
    }


type alias Filters =
    { source : String
    , status : String
    }


noFilters : Filters
noFilters =
    { source = "", status = "" }


sources : List String
sources =
    [ "manual", "invoice", "credit_note", "payment", "bank" ]


type Msg
    = ListMsg (ServerList.Msg Api.Journal.EntryRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Api.Journal.EntryRow))
    | SourceChosen String
    | StatusChosen String
    | ClearFilters
    | ViewsMsg SavedViews.Msg
    | GotViews (Result Api.Failure (List SavedViews.SavedView))
    | ReloadViews
    | ViewsStored (Result Api.Failure ())


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "journal" []).state
    , filters = noFilters
    , views = SavedViews.init "journal-views"
    , viewsLoad = Remote.NotAsked
    , keys = Api.initKeys ""
    }


{-| The route was entered, or its address changed: put the filters and the list where the
address says. A changed filter asks again even when the list's own query is the same.
-}
enter : String -> String -> Model -> ( Model, Cmd Msg, Effect )
enter seed query start =
    let
        model =
            if start.keys.seed == "" then
                { start | keys = Api.initKeys seed }

            else
                start

        wanted =
            filtersFromQuery query

        synced =
            { model | filters = wanted }

        step =
            ServerList.fromQueryString query model.list

        ( withViews, viewsCmd ) =
            case model.viewsLoad of
                Remote.NotAsked ->
                    ( { synced | viewsLoad = Remote.refresh Remote.NotAsked }, loadViews )

                _ ->
                    ( synced, Cmd.none )
    in
    if wanted == model.filters && ListKit.written (params wanted) query model.list then
        ( withViews, viewsCmd, NoEffect )

    else if List.isEmpty step.requests && wanted /= model.filters then
        follow withViews (ServerList.refresh model.list) |> withCmd viewsCmd

    else
        follow withViews step |> withCmd viewsCmd


withCmd : Cmd Msg -> ( Model, Cmd Msg, Effect ) -> ( Model, Cmd Msg, Effect )
withCmd extra ( model, cmd, effect ) =
    ( model, Cmd.batch [ cmd, extra ], effect )


loadViews : Cmd Msg
loadViews =
    Ui.get "/api/views/journal" (Decode.field "views" (Decode.oneOf [ Decode.list SavedViews.decoder, Decode.null [] ])) GotViews


storeViews : Settings.Settings -> Model -> ( Model, Cmd Msg )
storeViews settings model =
    let
        ( key, keys ) =
            Api.takeKey model.keys
    in
    ( { model | keys = keys }
    , Api.requestIn (Settings.locale settings)
        { method = "PUT"
        , path = "/api/views/journal"
        , key = key
        , body = Just (Encode.object [ ( "views", Encode.list SavedViews.encode (SavedViews.views model.views) ) ])
        , decoder = Decode.succeed ()
        , toMsg = ViewsStored
        }
    )


fields : Locale -> List (Rule.Field Api.Journal.EntryRow)
fields locale =
    [ Rule.choiceField "source" (Words.sourceFilter locale) (List.map (\s -> { value = s, label = Words.sourceName locale s }) sources) .source
    , Rule.choiceField "status"
        (Words.statusFilter locale)
        [ { value = "posted", label = Lists.posted locale }, { value = "reversed", label = Lists.reversed locale } ]
        .status
    ]


ruleOf : Filters -> Rule.Rule
ruleOf f =
    Rule.allOf
        (List.filterMap identity
            [ if f.source == "" then
                Nothing

              else
                Just (Rule.is "source" f.source)
            , if f.status == "" then
                Nothing

              else
                Just (Rule.is "status" f.status)
            ]
        )


filtersOf : Locale -> Rule.Rule -> Filters
filtersOf locale rule =
    let
        one name =
            case Rule.valuesOf (fields locale) name rule of
                Just [ value ] ->
                    value

                _ ->
                    ""
    in
    { source = one "source", status = one "status" }


update : Settings.Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        ViewsMsg inner ->
            let
                ( views, cmd ) =
                    SavedViews.update inner model.views

                next =
                    { model | views = views }

                ( stored, storeCmd ) =
                    if SavedViews.views views /= SavedViews.views model.views then
                        storeViews settings next

                    else
                        ( next, Cmd.none )
            in
            if SavedViews.revision views /= SavedViews.revision model.views then
                let
                    rule =
                        SavedViews.active views |> Maybe.map .rule |> Maybe.withDefault Rule.emptyGroup

                    ( applied, applyCmd, effect ) =
                        toAddress { stored | filters = filtersOf (Settings.locale settings) rule }
                in
                ( applied, Cmd.batch [ Cmd.map ViewsMsg cmd, storeCmd, applyCmd ], effect )

            else
                ( stored, Cmd.batch [ Cmd.map ViewsMsg cmd, storeCmd ], NoEffect )

        GotViews result ->
            case result of
                Ok views ->
                    ( { model | viewsLoad = Remote.settle model.viewsLoad (Ok views), views = SavedViews.setViews views model.views }, Cmd.none, NoEffect )

                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Unauthorized )

                    else
                        ( { model | viewsLoad = Remote.settle model.viewsLoad (Err (Api.toProblem failure)) }, Cmd.none, NoEffect )

        ReloadViews ->
            ( { model | viewsLoad = Remote.refresh model.viewsLoad }, loadViews, NoEffect )

        ViewsStored result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Unauthorized )

                    else
                        ( { model | keys = Api.settleKey result model.keys }, Cmd.none, NoEffect )

                Ok _ ->
                    ( { model | keys = Api.settleKey result model.keys }, Cmd.none, NoEffect )

        ListMsg inner ->
            follow model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        SourceChosen source ->
            toAddress { model | filters = { source = source, status = model.filters.status } }

        StatusChosen status ->
            toAddress { model | filters = { source = model.filters.source, status = status } }

        ClearFilters ->
            toAddress { model | filters = noFilters }


{-| A changed filter goes to the address; `enter` then asks the server (page 1).
-}
toAddress : Model -> ( Model, Cmd Msg, Effect )
toAddress wanted =
    ( wanted, Cmd.none, GoTo (Route.href Route.Journal ++ Url.Builder.toQuery (List.map (\( n, v ) -> Url.Builder.string n v) (params wanted.filters))) )


params : Filters -> List ( String, String )
params f =
    List.filter (\( _, value ) -> value /= "")
        [ ( "source", f.source )
        , ( "status", f.status )
        ]


filtersFromQuery : String -> Filters
filtersFromQuery query =
    let
        pairs =
            query
                |> String.split "&"
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                Url.percentDecode value |> Maybe.map (Tuple.pair name)

                            _ ->
                                Nothing
                    )

        get name allowed =
            case pairs |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second of
                Just value ->
                    if List.member value allowed then
                        value

                    else
                        ""

                Nothing ->
                    ""
    in
    { source = get "source" sources
    , status = get "status" [ "posted", "reversed" ]
    }


follow : Model -> ServerList.Step Int Api.Journal.EntryRow -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { path = "journal"
                , route = Route.Journal
                , params = params model.filters
                , decoder = Api.Journal.entryRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state }, cmd, effect )


{-| The server's CSV for what the list shows: the same filters, search and sort, every page.
-}
exportUrl : Model -> String
exportUrl model =
    let
        query =
            ServerList.query model.list

        sort =
            case query.sort of
                ( column, direction ) :: _ ->
                    [ Url.Builder.string "sort" (Table.columnName column)
                    , Url.Builder.string "dir"
                        (if direction == Table.Descending then
                            "desc"

                         else
                            "asc"
                        )
                    ]

                [] ->
                    []

        search =
            if String.isEmpty (String.trim query.search) then
                []

            else
                [ Url.Builder.string "q" (String.trim query.search) ]
    in
    Url.Builder.absolute [ "api", "journal", "export.csv" ]
        (sort ++ search ++ List.map (\( name, value ) -> Url.Builder.string name value) (params model.filters))


columns : Settings.Settings -> Locale -> List (Table.Column Api.Journal.EntryRow Msg)
columns settings locale =
    [ Table.text (Table.columnId "number") (Lists.number locale) .number [ Table.width 130, Table.cell (\e -> ListKit.link settings (Route.JournalDetail e.id) e.number) ]
    , Table.text (Table.columnId "date") (Lists.date locale) (\e -> Ui.date settings e.date) [ Table.width 130 ]
    , Table.text (Table.columnId "memo") (Lists.memo locale) .memo [ Table.minWidth 260 ]
    , Table.text (Table.columnId "source") (Words.source locale) (\e -> Words.sourceName locale e.source) [ Table.width 130 ]
    , Table.text (Table.columnId "currency") (Lists.currency locale) .currency [ Table.width 90 ]
    , Table.money (Table.columnId "total") (Lists.total locale) .baseTotal []
    , Table.int (Table.columnId "lines") (Lists.lines locale) .lines [ Table.alignRight, Table.width 90 ]
    , Table.badge (Table.columnId "status")
        (Lists.status locale)
        (\e ->
            if e.status == "posted" then
                ( Theme.Success, Lists.posted locale )

            else
                ( Theme.Warning, Lists.reversed locale )
        )
        []
    , Table.text (Table.columnId "author") (Lists.createdBy locale) .createdBy []
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        f =
            model.filters
    in
    ListKit.frame context
        { title = Copy.journal locale
        , intro = Lists.journalIntro locale
        , actions = ListKit.newButton context "journal.post" Route.JournalNew (Copy.newEntry locale)
        }
        (Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ SegmentedControl.view
                    [ SegmentedControl.label (Words.sourceFilter locale)
                    , SegmentedControl.id "journal-source"
                    , SegmentedControl.options
                        (SegmentedControl.option "" (Lists.filterAll locale)
                            :: List.map (\s -> SegmentedControl.option s (Words.sourceName locale s)) sources
                        )
                    , SegmentedControl.selected f.source
                    , SegmentedControl.settings settings
                    , SegmentedControl.onChange SourceChosen
                    ]
                , SegmentedControl.view
                    [ SegmentedControl.label (Words.statusFilter locale)
                    , SegmentedControl.id "journal-status"
                    , SegmentedControl.options
                        [ SegmentedControl.option "" (Lists.filterAll locale)
                        , SegmentedControl.option "posted" (Lists.posted locale)
                        , SegmentedControl.option "reversed" (Lists.reversed locale)
                        ]
                    , SegmentedControl.selected f.status
                    , SegmentedControl.settings settings
                    , SegmentedControl.onChange StatusChosen
                    ]
                , if f /= noFilters then
                    Button.view [ Button.secondary, Button.small, Button.id "journal-clear", Button.onClick ClearFilters, Button.settings settings ] (Lists.clearFilters locale)

                  else
                    Html.text ""
                , SavedViews.view ViewsMsg
                    [ SavedViews.currentRule (ruleOf f)
                    , SavedViews.label (Words.views locale)
                    , SavedViews.remote model.viewsLoad
                    , SavedViews.onRetry ReloadViews
                    , SavedViews.settings settings
                    ]
                    model.views
                , Layout.spacer
                , Button.view
                    [ Button.secondary
                    , Button.small
                    , Button.icon Icon.download
                    , Button.id "journal-export"
                    , Button.href (Link.serverFile { url = exportUrl model, fileName = "journal.csv" })
                    , Button.settings settings
                    ]
                    (Words.exportCsv locale)
                ]
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (Lists.journalLabel locale)
                , Table.settings settings
                , Table.columns (columns settings locale)
                , Table.rowId Ids.int .id
                , Table.rowActions
                    (\e ->
                        Menu.link (Words.openEntry locale) (Link.internal (Route.href (Route.JournalDetail e.id)))
                            :: (if Context.can context "journal.post" then
                                    [ Menu.link (Words.copyToNew locale) (Link.internal (Route.href Route.JournalNew ++ "?copy=" ++ String.fromInt e.id)) ]

                                else
                                    []
                               )
                    )
                , Table.searchable
                , Table.searchPlaceholder (Lists.search locale)
                , Table.pageSizes [ 25, 50, 100 ]
                ]
                model.list
            ]
        )
