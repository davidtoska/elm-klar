module Page.Journal exposing (Model, Msg, enter, init, update, view)

{-| The journal (screen 6): a `ServerList` with a filter bar and saved views. The filters are the
bar's rule, kept in the address (`/journal?rule=...&page=2`; an address of the old kind,
`/journal?source=manual`, still opens the list with that filter on). The server takes one
parameter for each filter (`ListFilters.paramsOf`). Saved views are kept on the server per
person; the CSV link is the server's file of everything that matches the filters and the search.
-}

import Api.Journal
import Context exposing (Context)
import Copy
import Copy.Journal as Words
import Copy.Lists as Lists
import Html exposing (Html)
import Json.Decode as Decode
import Klar.Button as Button
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListFilters as ListFilters
import Page.ListKit as ListKit
import Page.ListViews as ListViews
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int Api.Journal.EntryRow
    , asked : Bool
    , views : ListViews.Model
    , authors : Remote (List (Select.Option Int))
    }


type Msg
    = ListMsg (ServerList.Msg Api.Journal.EntryRow)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer Api.Journal.EntryRow))
    | GotAuthors (Result Remote.Problem (List (Select.Option Int)))
    | ViewsMsg ListViews.Msg


sources : List String
sources =
    [ "manual", "invoice", "credit_note", "payment", "bank", "vat", "bill", "bill_payment", "reminder", "writeoff" ]


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "journal" []).state
    , asked = False
    , views = ListViews.init
    , authors = Remote.NotAsked
    }


{-| The parameters of the server and what each accepts.
-}
paramSpecs : List ListFilters.Param
paramSpecs =
    [ { name = "source", accepts = \v -> List.member v sources }
    , { name = "status", accepts = \v -> List.member v [ "posted", "reversed" ] }
    , { name = "author", accepts = \v -> v /= "" && String.all Char.isDigit v }
    , { name = "numberFrom", accepts = numberOk }
    , { name = "numberTo", accepts = numberOk }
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


{-| The fields of the filter bar: what the server can filter on, one `is` condition each.
-}
fields : Locale -> Remote (List (Select.Option Int)) -> List (Rule.Field Api.Journal.EntryRow)
fields locale authors =
    [ Rule.choiceField "source" (Words.sourceFilter locale) (List.map (\s -> { value = s, label = Words.sourceName locale s }) sources) (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "status"
        (Words.statusFilter locale)
        [ { value = "posted", label = Lists.posted locale }, { value = "reversed", label = Lists.reversed locale } ]
        (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceFieldOf Ids.int "author" (Words.authorFilter locale) (Remote.withDefault [] authors) (\_ -> Nothing)
        |> Rule.withOperators [ Rule.Is ]
    , Rule.textField "numberFrom" (Words.numberFrom locale) (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    , Rule.textField "numberTo" (Words.numberTo locale) (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    ]


{-| The route was entered, or its address changed: put the list where the address says.
-}
enter : Settings.Settings -> String -> String -> Model -> ( Model, Cmd Msg, Effect )
enter settings seed query model =
    let
        first =
            ServerList.fromQueryString query model.list

        step =
            case ListFilters.legacyRule paramSpecs query of
                Just rule ->
                    if ListFilters.hasRule query then
                        first

                    else
                        let
                            second =
                                ServerList.setRule rule first.state
                        in
                        if List.isEmpty second.requests then
                            first

                        else
                            { second | cmd = Cmd.batch [ first.cmd, second.cmd ] }

                Nothing ->
                    first

        ( views, viewsCmd ) =
            ListViews.open viewsSource settings seed model.views

        ( authors, authorsCmd ) =
            case model.authors of
                Remote.NotAsked ->
                    ( Remote.Loading, loadAuthors )

                _ ->
                    ( model.authors, Cmd.none )

        ( next, cmd, effect ) =
            follow { model | views = views, authors = authors }
                (if List.isEmpty step.requests && not model.asked then
                    ServerList.refresh step.state

                 else
                    step
                )
    in
    ( next, Cmd.batch [ cmd, Cmd.map ViewsMsg viewsCmd, authorsCmd ], effect )


viewsSource : ListViews.Source
viewsSource =
    { list = "journal", builtIn = \_ -> [] }


loadAuthors : Cmd Msg
loadAuthors =
    Ui.get "/api/journal/authors"
        (Decode.field "items"
            (Decode.list
                (Decode.map2 (\id name -> Select.option id name) (Decode.field "id" Decode.int) (Decode.field "name" Decode.string))
            )
        )
        GotAuthors


update : Settings.Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update _ msg model =
    case msg of
        ListMsg inner ->
            follow model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        ViewsMsg inner ->
            let
                answer =
                    ListViews.update viewsSource inner model.list model.views

                ( next, cmd, effect ) =
                    follow { model | views = answer.views } answer.step
            in
            ( next
            , Cmd.batch [ cmd, Cmd.map ViewsMsg answer.cmd ]
            , if answer.ended then
                Unauthorized

              else
                effect
            )

        GotAuthors result ->
            let
                ( authors, effect ) =
                    Ui.settle model.authors result
            in
            ( { model | authors = authors }, Cmd.none, effect )


follow : Model -> ServerList.Step Int Api.Journal.EntryRow -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( views, viewsCmd ) =
            ListViews.keep viewsSource step.save model.views

        ( state, cmd, effect ) =
            ListKit.followRule
                { path = "journal"
                , route = Route.Journal
                , params = ListFilters.paramsOf paramSpecs (ServerList.rule step.state)
                , decoder = Api.Journal.entryRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model
        | list = state
        , views = views
        , asked = model.asked || not (List.isEmpty step.requests)
      }
    , Cmd.batch [ cmd, Cmd.map ViewsMsg viewsCmd ]
    , effect
    )


{-| The server's CSV for what the list shows: the same filters, search and sort, every page.
-}
exportUrl : Model -> String
exportUrl model =
    ListKit.exportUrl "journal" (ListFilters.paramsOf paramSpecs (ServerList.rule model.list)) model.list


columns : Settings.Settings -> Locale -> List (Table.Column Api.Journal.EntryRow Msg)
columns settings locale =
    [ Table.text (Table.columnId "number") (Lists.number locale) .number [ Table.width 130, Table.cell (\e -> ListKit.link settings (Route.JournalDetail e.id) e.number) ]
    , Table.text (Table.columnId "date") (Lists.date locale) (\e -> Ui.date settings e.date) [ Table.width 130 ]
    , Table.text (Table.columnId "memo") (Lists.memo locale) (Ui.memo locale) [ Table.minWidth 260 ]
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
    , Table.text (Table.columnId "author") (Lists.createdBy locale) .createdBy [ Table.width 150 ]
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    ListKit.frame context
        { title = Copy.journal locale
        , intro = Lists.journalIntro locale
        , actions = ListKit.newButton context "journal.post" Route.JournalNew (Copy.newEntry locale)
        }
        (Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ ListViews.view { label = Words.views, list = ListMsg, views = ViewsMsg } settings model.views model.list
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
            , ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale model.authors)
                , FilterBar.settings settings
                ]
                model.list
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
