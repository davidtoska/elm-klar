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
import Html.Attributes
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
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url
import Url.Builder


type alias Model =
    { list : ServerList.State Int Api.Journal.EntryRow
    , filters : Filters
    , asked : Filters
    , views : SavedViews.State
    , viewsLoad : Remote (List SavedViews.SavedView)
    , authors : Remote (List (Select.Option Int))
    , author : Select.State Int
    , fromText : String
    , toText : String
    , keys : Api.Keys
    }


type alias Filters =
    { source : String
    , status : String
    , author : String
    , numberFrom : String
    , numberTo : String
    }


noFilters : Filters
noFilters =
    { source = "", status = "", author = "", numberFrom = "", numberTo = "" }


sources : List String
sources =
    [ "manual", "invoice", "credit_note", "payment", "bank" ]


type Msg
    = ListMsg (ServerList.Msg Api.Journal.EntryRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Api.Journal.EntryRow))
    | SourceChosen String
    | StatusChosen String
    | GotAuthors (Result Api.Failure (List (Select.Option Int)))
    | AuthorMsg (Select.Msg Int)
    | FromTyped String
    | ToTyped String
    | NumbersCommitted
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
    , asked = noFilters
    , views = SavedViews.init "journal-views"
    , viewsLoad = Remote.NotAsked
    , authors = Remote.NotAsked
    , author = Select.init "journal-author"
    , fromText = ""
    , toText = ""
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
            { model
                | filters = wanted
                , author = Select.setValue (String.toInt wanted.author) model.author
                , fromText = wanted.numberFrom
                , toText = wanted.numberTo
            }

        step =
            ServerList.fromQueryString query model.list

        ( withViews, viewsCmd ) =
            case model.viewsLoad of
                Remote.NotAsked ->
                    ( { synced | viewsLoad = Remote.refresh Remote.NotAsked, authors = Remote.refresh Remote.NotAsked }, Cmd.batch [ loadViews, loadAuthors ] )

                _ ->
                    ( synced, Cmd.none )
    in
    if List.isEmpty step.requests && wanted /= model.asked then
        follow withViews (ServerList.refresh model.list) |> withCmd viewsCmd

    else
        follow withViews step |> withCmd viewsCmd


withCmd : Cmd Msg -> ( Model, Cmd Msg, Effect ) -> ( Model, Cmd Msg, Effect )
withCmd extra ( model, cmd, effect ) =
    ( model, Cmd.batch [ cmd, extra ], effect )


loadViews : Cmd Msg
loadViews =
    Ui.get "/api/views/journal" (Decode.field "views" (Decode.oneOf [ Decode.list SavedViews.decoder, Decode.null [] ])) GotViews


loadAuthors : Cmd Msg
loadAuthors =
    Ui.get "/api/journal/authors"
        (Decode.field "items"
            (Decode.list
                (Decode.map2 (\id name -> Select.option id name) (Decode.field "id" Decode.int) (Decode.field "name" Decode.string))
            )
        )
        GotAuthors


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
    { noFilters | source = one "source", status = one "status" }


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
                    active =
                        SavedViews.active views

                    rule =
                        active |> Maybe.map .rule |> Maybe.withDefault Rule.emptyGroup

                    extra name =
                        active |> Maybe.andThen .params |> Maybe.andThen (List.filter (\( n, _ ) -> n == name) >> List.head) |> Maybe.map Tuple.second |> Maybe.withDefault ""

                    base =
                        filtersOf (Settings.locale settings) rule

                    wanted =
                        { base | author = extra "author", numberFrom = extra "numberFrom", numberTo = extra "numberTo" }

                    ( applied, applyCmd, effect ) =
                        toAddressWith (ListKit.queryOfView active stored.list) { stored | filters = wanted }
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
            toAddress { model | filters = setSource source model.filters }

        StatusChosen status ->
            toAddress { model | filters = setStatus status model.filters }

        GotAuthors result ->
            let
                ( authors, effect ) =
                    Ui.settle model.authors result
            in
            ( { model | authors = authors }, Cmd.none, effect )

        AuthorMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.author

                chosen =
                    Select.value select |> Maybe.map String.fromInt |> Maybe.withDefault ""

                f =
                    model.filters
            in
            if chosen /= f.author then
                let
                    ( next, _, effect ) =
                        toAddress { model | author = select, filters = { f | author = chosen } }
                in
                ( next, Cmd.map AuthorMsg cmd, effect )

            else
                ( { model | author = select }, Cmd.map AuthorMsg cmd, NoEffect )

        FromTyped text ->
            ( { model | fromText = text }, Cmd.none, NoEffect )

        ToTyped text ->
            ( { model | toText = text }, Cmd.none, NoEffect )

        NumbersCommitted ->
            let
                f =
                    model.filters

                from =
                    String.trim model.fromText

                to =
                    String.trim model.toText
            in
            if from == f.numberFrom && to == f.numberTo then
                ( model, Cmd.none, NoEffect )

            else
                toAddress { model | filters = { f | numberFrom = from, numberTo = to } }

        ClearFilters ->
            toAddress { model | filters = noFilters }


{-| A changed filter goes to the address; `enter` then asks the server (page 1).
-}
toAddress : Model -> ( Model, Cmd Msg, Effect )
toAddress =
    toAddressWith []


{-| The same, with list parameters (search, sort, page size) written ahead of the filters.
-}
toAddressWith : List ( String, String ) -> Model -> ( Model, Cmd Msg, Effect )
toAddressWith listParams wanted =
    ( wanted, Cmd.none, GoTo (Route.href Route.Journal ++ Url.Builder.toQuery (List.map (\( n, v ) -> Url.Builder.string n v) (listParams ++ params wanted.filters))) )


setSource : String -> Filters -> Filters
setSource source f =
    { f | source = source }


setStatus : String -> Filters -> Filters
setStatus status f =
    { f | status = status }


params : Filters -> List ( String, String )
params f =
    List.filter (\( _, value ) -> value /= "")
        [ ( "source", f.source )
        , ( "status", f.status )
        , ( "author", f.author )
        , ( "numberFrom", f.numberFrom )
        , ( "numberTo", f.numberTo )
        ]


{-| An entry number as typed: `123` or `JE-000123`; anything else is not asked.
-}
numberOk : String -> Bool
numberOk text =
    let
        digits =
            if String.startsWith "JE-" (String.toUpper text) then
                String.dropLeft 3 text

            else
                text
    in
    digits /= "" && String.all Char.isDigit digits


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

        raw name =
            pairs |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""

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
    , author =
        if String.all Char.isDigit (raw "author") then
            raw "author"

        else
            ""
    , numberFrom =
        if numberOk (raw "numberFrom") then
            raw "numberFrom"

        else
            ""
    , numberTo =
        if numberOk (raw "numberTo") then
            raw "numberTo"

        else
            ""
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
    ( { model
        | list = state
        , asked =
            if List.isEmpty step.requests then
                model.asked

            else
                model.filters
      }
    , cmd
    , effect
    )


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


numberInput : Settings.Settings -> String -> String -> String -> (String -> Msg) -> Html Msg
numberInput settings id label value toMsg =
    Html.div [ Html.Attributes.style "width" "9rem" ]
        [ TextInput.view
            [ TextInput.id id
            , TextInput.label label
            , TextInput.value value
            , TextInput.onInput toMsg
            , TextInput.onEnter NumbersCommitted
            , TextInput.onBlur NumbersCommitted
            , TextInput.settings settings
            ]
        ]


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
                , Select.view AuthorMsg
                    [ Select.label (Words.authorFilter locale)
                    , Select.placeholder (Words.authorAll locale)
                    , Select.remote model.authors
                    , Select.clearable
                    , Select.settings settings
                    ]
                    model.author
                , numberInput settings "journal-number-from" (Words.numberFrom locale) model.fromText FromTyped
                , numberInput settings "journal-number-to" (Words.numberTo locale) model.toText ToTyped
                , if f /= noFilters then
                    Button.view [ Button.secondary, Button.small, Button.id "journal-clear", Button.onClick ClearFilters, Button.settings settings ] (Lists.clearFilters locale)

                  else
                    Html.text ""
                , SavedViews.view ViewsMsg
                    [ SavedViews.currentRule (ruleOf f)
                    , SavedViews.currentQuery (ServerList.query model.list)
                    , SavedViews.currentParams (List.filter (\( n, _ ) -> List.member n [ "author", "numberFrom", "numberTo" ]) (params f))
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
