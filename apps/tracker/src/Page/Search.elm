module Page.Search exposing (Event(..), Model, Msg, init, update, view)

{-| Screen 21: the search behind the palette's "See all results". Tabs for issues, projects,
people and comments with the counts of the server, matches highlighted, paged. The address holds the text,
the tab and the page (`/search?q=ada&kind=people&page=2`).
-}

import Api exposing (Failure)
import Api.Search exposing (Hits)
import Browser.Dom as Dom
import Context exposing (Context)
import Copy.Admin as CopyAdmin
import Copy.Frame as F
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.EmptyState as EmptyState
import Klar.ListItem as ListItem
import Klar.PageHeader as PageHeader
import Klar.Pagination as Pagination
import Klar.Remote as Remote exposing (Remote)
import Klar.Search as Search
import Klar.SearchInput as SearchInput
import Klar.Settings as Settings
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Route exposing (Route(..))
import Task
import Ui
import Url


type Kind
    = Issues
    | Projects
    | People
    | Comments


type alias Model =
    { input : SearchInput.State
    , tabs : Tabs.State Kind
    , page : Int
    , asked : String
    , hits : Remote Hits
    , generation : Int
    }


type Msg
    = InputMsg SearchInput.Msg
    | TabsMsg (Tabs.Msg Kind)
    | PageTo Int
    | Got Int (Result Failure Hits)
    | NoFocus


{-| What Main must do: end the session, or write the address.
-}
type Event
    = Expired
    | Address String


kindName : Kind -> String
kindName kind =
    case kind of
        Issues ->
            "issues"

        Projects ->
            "projects"

        People ->
            "people"

        Comments ->
            "comments"


kindOf : String -> Kind
kindOf text =
    case text of
        "projects" ->
            Projects

        "people" ->
            People

        "comments" ->
            Comments

        _ ->
            Issues


params : String -> Dict.Dict String String
params query =
    String.split "&" query
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    [ k, v ] ->
                        Just ( k, Url.percentDecode (String.replace "+" " " v) |> Maybe.withDefault v )

                    _ ->
                        Nothing
            )
        |> Dict.fromList


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        p =
            params ctx.query

        text =
            Dict.get "q" p |> Maybe.withDefault ""

        model =
            { input = SearchInput.init "search-text" |> SearchInput.setValue text
            , tabs = Tabs.init "search-tabs" (Dict.get "kind" p |> Maybe.withDefault "" |> kindOf)
            , page = Dict.get "page" p |> Maybe.andThen String.toInt |> Maybe.withDefault 1 |> max 1
            , asked = ""
            , hits = Remote.NotAsked
            , generation = 0
            }

        ( asked, cmd ) =
            ask text model
    in
    ( asked, Cmd.batch [ cmd, Task.attempt (\_ -> NoFocus) (Dom.focus "search-text") ] )


ask : String -> Model -> ( Model, Cmd Msg )
ask text model =
    if String.length (String.trim text) < 2 then
        ( { model | asked = text, hits = Remote.NotAsked }, Cmd.none )

    else
        let
            generation =
                model.generation + 1
        in
        ( { model | asked = text, generation = generation, hits = refreshed model.hits }
        , Api.get
            ("search?q=" ++ Url.percentEncode (String.trim text) ++ "&kind=" ++ kindName (Tabs.active model.tabs) ++ "&page=" ++ String.fromInt model.page)
            Api.Search.hitsDecoder
            (Got generation)
        )


refreshed : Remote a -> Remote a
refreshed hits =
    if Remote.toMaybe hits /= Nothing then
        Remote.refresh hits

    else
        Remote.Loading


address : Model -> String
address model =
    let
        text =
            String.trim model.asked
    in
    if text == "" then
        Route.href SearchRoute

    else
        Route.href SearchRoute
            ++ "?q="
            ++ Url.percentEncode text
            ++ (if Tabs.active model.tabs == Issues then
                    ""

                else
                    "&kind=" ++ kindName (Tabs.active model.tabs)
               )
            ++ (if model.page > 1 then
                    "&page=" ++ String.fromInt model.page

                else
                    ""
               )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update _ msg model =
    case msg of
        InputMsg inner ->
            let
                ( input, cmd ) =
                    SearchInput.update inner model.input

                moved =
                    { model | input = input }
            in
            if SearchInput.committed input /= model.asked then
                let
                    ( asked, askCmd ) =
                        ask (SearchInput.committed input) { moved | page = 1 }
                in
                ( asked, Cmd.batch [ Cmd.map InputMsg cmd, askCmd ], Just (Address (address asked)) )

            else
                ( moved, Cmd.map InputMsg cmd, Nothing )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                moved =
                    { model | tabs = tabs }
            in
            if Tabs.active tabs /= Tabs.active model.tabs then
                let
                    ( asked, askCmd ) =
                        ask model.asked { moved | page = 1 }
                in
                ( asked, Cmd.batch [ Cmd.map TabsMsg cmd, askCmd ], Just (Address (address asked)) )

            else
                ( moved, Cmd.map TabsMsg cmd, Nothing )

        PageTo page ->
            let
                ( asked, cmd ) =
                    ask model.asked { model | page = page }
            in
            ( asked, cmd, Just (Address (address asked)) )

        Got generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                ( { model | hits = Remote.settle model.hits (Result.mapError Api.failureProblem result) }
                , Cmd.none
                , case result of
                    Err failure ->
                        if failure.status == 401 then
                            Just Expired

                        else
                            Nothing

                    Ok _ ->
                        Nothing
                )

        NoFocus ->
            ( model, Cmd.none, Nothing )


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        text =
            String.trim model.asked

        counts =
            case Remote.toMaybe model.hits of
                Just hits ->
                    hits.counts

                Nothing ->
                    { issues = 0, projects = 0, people = 0, comments = 0 }

        tab kind label count =
            Tabs.tab kind label
                |> (if Remote.toMaybe model.hits /= Nothing then
                        Tabs.withCount count

                    else
                        identity
                   )
                |> Tabs.withPanel (\() -> panel ctx model kind)
    in
    Html.div [ Attr.id "search-page", Attr.tabindex -1 ]
        [ PageHeader.view [ PageHeader.title (F.searchTitle l), PageHeader.subtitle (F.searchHint l) ]
        , SearchInput.view InputMsg
            [ SearchInput.label (F.searchLabel l)
            , SearchInput.placeholder (F.searchPlaceholder l)
            , SearchInput.busy (Remote.isLoading model.hits)
            , SearchInput.settings ctx.settings
            ]
            model.input
        , if text == "" then
            Html.text ""

          else
            Tabs.view TabsMsg
                [ Tabs.ariaLabel (F.searchTitle l)
                , Tabs.settings ctx.settings
                , Tabs.tabs
                    [ tab Issues (F.searchIssuesTab l) counts.issues
                    , tab Projects (F.projectsTab l) counts.projects
                    , tab People (F.peopleTab l) counts.people
                    , tab Comments (F.commentsTab l) counts.comments
                    ]
                ]
                model.tabs
        ]


panel : Context -> Model -> Kind -> Html Msg
panel ctx model kind =
    let
        l =
            Settings.locale ctx.settings

        text =
            String.trim model.asked

        highlighted value =
            Html.span [] (Search.highlight text value)

        rows hits =
            case kind of
                Issues ->
                    List.map
                        (\i ->
                            ( i.key
                            , ListItem.view
                                [ ListItem.leading (highlighted i.key)
                                , ListItem.href (Route.href (IssueRoute i.key))
                                , ListItem.secondary
                                    (Dict.get (String.fromInt i.id) hits.snippets
                                        |> Maybe.withDefault (i.statusName ++ " - " ++ Ui.assigneeText l i.assigneeName)
                                    )
                                ]
                                i.title
                            )
                        )
                        hits.issues

                Projects ->
                    List.map
                        (\p ->
                            ( p.key
                            , ListItem.view
                                [ ListItem.leading (highlighted p.key)
                                , ListItem.href (Route.href (ProjectsRoute (Route.ProjectsOverview p.key)))
                                , ListItem.secondary p.description
                                ]
                                p.name
                            )
                        )
                        hits.projects

                People ->
                    List.map
                        (\u ->
                            ( String.fromInt u.id
                            , ListItem.view
                                [ ListItem.avatar u.name
                                , ListItem.href (Route.issuesWhere [ ( "assignee", String.fromInt u.id ), ( "category", "open" ) ])
                                , ListItem.secondary (CopyAdmin.roleName l u.role)
                                ]
                                u.name
                            )
                        )
                        hits.people

                Comments ->
                    List.map
                        (\c ->
                            ( String.fromInt c.id
                            , ListItem.view
                                [ ListItem.leading (Html.text c.issueKey)
                                , ListItem.href (Route.href (IssueRoute c.issueKey))
                                , ListItem.secondary (c.author ++ ": " ++ c.snippet)
                                , ListItem.meta (Ui.timeText ctx.settings c.at)
                                ]
                                c.issueTitle
                            )
                        )
                        hits.comments

        total hits =
            case kind of
                Issues ->
                    hits.counts.issues

                Projects ->
                    hits.counts.projects

                People ->
                    hits.counts.people

                Comments ->
                    hits.counts.comments
    in
    case Remote.toMaybe model.hits of
        Just hits ->
            Html.div []
                [ ListItem.viewRemote
                    [ ListItem.ariaLabel (F.searchTitle l)
                    , ListItem.emptyState [ EmptyState.title (F.searchNothing l), EmptyState.settings ctx.settings ]
                    , ListItem.settings ctx.settings
                    ]
                    (Remote.Loaded (rows hits))
                , if total hits > 20 then
                    Pagination.view [ Pagination.onPage PageTo, Pagination.settings ctx.settings ]
                        { page = model.page, pageSize = 20, total = total hits }

                  else
                    Html.text ""
                ]

        Nothing ->
            if Remote.isFailed model.hits then
                Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] (F.searchFailed l)

            else
                ListItem.viewRemote [ ListItem.settings ctx.settings ] Remote.Loading
