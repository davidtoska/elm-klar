module Page.Kb exposing (Msg, Out(..), State, init, openArticle, openList, update, view, viewArticle)

{-| The knowledge base (screen 13): a `Splitter` with the category `Tree` (counts, filter
box) beside the article list of the selected category, and a search over title, keywords
and text that the server does. The article page (screen 14) is `Page.Article`; its state
lives here so the two share the categories.
-}

import Api
import Api.Kb as Kb
import Copy
import Fmt
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Pagination as Pagination
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SearchInput as SearchInput
import Klar.Settings as Settings exposing (Settings)
import Klar.Splitter as Splitter
import Klar.Theme as Theme
import Klar.Tree as Tree
import Page.Article
import Route exposing (Route)


type Out
    = Stay
    | Expired
    | Push Route


type alias State =
    { categories : Remote (List Kb.Category)
    , tree : Tree.State Int
    , split : Splitter.State
    , input : SearchInput.State
    , text : String
    , selected : Maybe Int
    , page : Int
    , list : Remote (Api.Page Kb.Article)
    , article : Page.Article.State
    }


type Msg
    = GotCategories (Result Api.Failure (List Kb.Category))
    | GotList Int String Int (Result Api.Failure (Api.Page Kb.Article))
    | TreeMsg Tree.Msg
    | SplitMsg Splitter.Msg
    | InputMsg SearchInput.Msg
    | GoToPage Int
    | Retry
    | ArticleMsg Page.Article.Msg


init : State
init =
    { categories = Remote.NotAsked
    , tree = Tree.init "kb-tree"
    , split = Splitter.init "kb-split" [ Splitter.percent 30, Splitter.percent 70 ]
    , input = SearchInput.init "kb-search"
    , text = ""
    , selected = Nothing
    , page = 1
    , list = Remote.NotAsked
    , article = Page.Article.init
    }


loadCategories : Locale -> State -> ( State, Cmd Msg )
loadCategories l state =
    if Remote.isLoaded state.categories || Remote.isLoading state.categories then
        ( state, Cmd.none )

    else
        ( { state | categories = Remote.Loading }, Api.get l "/api/kb/categories" Kb.categories GotCategories )


{-| The list screen, for `/kb` and `/kb/category/:id`.
-}
openList : Locale -> Maybe Int -> State -> ( State, Cmd Msg )
openList l selected state0 =
    let
        ( state, catCmd ) =
            loadCategories l state0

        next =
            { state
                | selected = selected
                , page = 1
                , list = Remote.refresh state.list
                , tree = Tree.setSelectedIds Ids.int (Maybe.map List.singleton selected |> Maybe.withDefault []) state.tree
            }
    in
    ( { next | list = Remote.Loading }, Cmd.batch [ catCmd, fetch l selected next.text 1 ] )


{-| The article screen, for `/kb/:id`.
-}
openArticle : Locale -> Int -> State -> ( State, Cmd Msg )
openArticle l id state0 =
    let
        ( state, catCmd ) =
            loadCategories l state0

        ( article, cmd ) =
            Page.Article.open l id state.article
    in
    ( { state | article = article }, Cmd.batch [ catCmd, Cmd.map ArticleMsg cmd ] )


fetch : Locale -> Maybe Int -> String -> Int -> Cmd Msg
fetch l category text page =
    Api.get l (Kb.articleUrl category text page) Kb.articles (GotList (Maybe.withDefault 0 category) text page)


update : Locale -> Msg -> State -> ( State, Cmd Msg, Out )
update l msg state =
    case msg of
        GotCategories (Ok list) ->
            ( { state | categories = Remote.Loaded list, tree = Tree.expandAll (nodes l list) state.tree }, Cmd.none, Stay )

        GotCategories (Err error) ->
            ( { state | categories = Remote.settle state.categories (Err error.problem) }, Cmd.none, expired error )

        GotList category text page result ->
            if category /= Maybe.withDefault 0 state.selected || text /= state.text || page /= state.page then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Ok answer ->
                        ( { state | list = Remote.settle state.list (Ok answer) }, Cmd.none, Stay )

                    Err error ->
                        ( { state | list = Remote.settle state.list (Err error.problem) }, Cmd.none, expired error )

        TreeMsg inner ->
            let
                ( tree, cmd ) =
                    Tree.update inner state.tree

                chosen =
                    Tree.selectedId Ids.int tree
            in
            ( { state | tree = tree }
            , Cmd.map TreeMsg cmd
            , if chosen /= state.selected then
                Push (Route.Kb chosen)

              else
                Stay
            )

        SplitMsg inner ->
            let
                ( split, cmd ) =
                    Splitter.update inner state.split
            in
            ( { state | split = split }, Cmd.map SplitMsg cmd, Stay )

        InputMsg inner ->
            let
                ( input, cmd ) =
                    SearchInput.update inner state.input

                text =
                    SearchInput.committed input
            in
            if text /= state.text then
                ( { state | input = input, text = text, page = 1, list = Remote.Loading }
                , Cmd.batch [ Cmd.map InputMsg cmd, fetch l state.selected text 1 ]
                , Stay
                )

            else
                ( { state | input = input }, Cmd.map InputMsg cmd, Stay )

        GoToPage page ->
            ( { state | page = page, list = Remote.refresh state.list }, fetch l state.selected state.text page, Stay )

        Retry ->
            ( { state | list = Remote.Loading }, fetch l state.selected state.text state.page, Stay )

        ArticleMsg inner ->
            let
                ( article, cmd, ended ) =
                    Page.Article.update l inner state.article
            in
            ( { state | article = article }
            , Cmd.map ArticleMsg cmd
            , if ended then
                Expired

              else
                Stay
            )


expired : Api.Failure -> Out
expired error =
    if Remote.kind error.problem == Remote.unauthorized then
        Expired

    else
        Stay


{-| The tree: one node per category, the count of a parent adds its children's.
-}
nodes : Locale -> List Kb.Category -> List (Tree.Node Int)
nodes l categories =
    let
        total c =
            c.articles + (List.filter (\x -> x.parentId == Just c.id) categories |> List.map .articles |> List.sum)
    in
    Tree.fromFlat Ids.int
        { id = .id
        , parent = .parentId
        , label = \c -> Copy.p l c.nameNb c.name
        , decorate = \c node -> Tree.withCount (total c) node
        }
        categories


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Kunnskapsbase" "Knowledge base")
            , PageHeader.subtitle (Copy.p l "Artikler som hjelper kunder og kolleger. Søk i tittel, nøkkelord og tekst." "Articles that help customers and colleagues. Search title, keywords and text.")
            ]
        , Splitter.view SplitMsg
            [ Splitter.height 640, Splitter.stackBelow 900, Splitter.settings settings ]
            state.split
            [ Splitter.pane (Copy.p l "Kategorier" "Categories") (treeView settings state) |> Splitter.minPixels 220
            , Splitter.pane (Copy.p l "Artikler" "Articles") (listView settings state) |> Splitter.minPixels 320
            ]
        ]


treeView : Settings -> State -> Html Msg
treeView settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack []
        (RemoteView.view
            [ RemoteView.onRetry Retry, RemoteView.settings settings ]
            state.categories
            (\list ->
                [ Tree.view TreeMsg
                    [ Tree.ariaLabel (Copy.p l "Kategorier" "Categories")
                    , Tree.filterBox
                    , Tree.filterPlaceholder (Copy.p l "Filtrer kategorier" "Filter categories")
                    , Tree.allowEmptySelection
                    , Tree.settings settings
                    ]
                    state.tree
                    (nodes l list)
                ]
            )
        )


listView : Settings -> State -> Html Msg
listView settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 12 ]
        (SearchInput.view InputMsg
            [ SearchInput.label (Copy.p l "Søk i artikler" "Search articles")
            , SearchInput.labelHidden
            , SearchInput.placeholder (Copy.p l "Søk i artikler" "Search articles")
            , SearchInput.busy (Remote.isLoading state.list)
            , SearchInput.settings settings
            ]
            state.input
            :: RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.loadingLabel (Copy.p l "Henter artikler" "Loading articles"), RemoteView.settings settings ]
                state.list
                (\answer ->
                    if List.isEmpty answer.items then
                        [ EmptyState.view
                            [ EmptyState.title (Copy.p l "Ingen artikler" "No articles")
                            , EmptyState.description (Copy.p l "Prøv en annen kategori eller et annet søk." "Try another category or another search.")
                            , EmptyState.icon Icon.search
                            , EmptyState.settings settings
                            ]
                        ]

                    else
                        [ ListItem.list [ ListItem.ariaLabel (Copy.p l "Artikler" "Articles") ] (List.map (row settings state.text) answer.items)
                        , Pagination.view
                            [ Pagination.onPage GoToPage, Pagination.ariaLabel (Copy.p l "Artikler" "Articles"), Pagination.id "kb-pager", Pagination.settings settings ]
                            { page = answer.page, pageSize = answer.pageSize, total = answer.total }
                        ]
                )
        )


row : Settings -> String -> Kb.Article -> Html Msg
row settings text article =
    let
        l =
            Settings.locale settings
    in
    ListItem.view
        [ ListItem.href (Route.href (Route.KbArticle article.id))
        , ListItem.secondary (String.left 140 (plain article.summary))
        , ListItem.meta (Fmt.dateTime settings article.updatedAt)
        , ListItem.trailing
            [ Badge.status (Kb.statusTone article.status) (Page.Article.statusLabel l article.status)
            , Badge.status Theme.Neutral (String.toUpper article.locale)
            ]
        , ListItem.highlight text
        ]
        article.title


{-| The article screen.
-}
viewArticle : Settings -> State -> Html Msg
viewArticle settings state =
    Page.Article.view settings (Remote.withDefault [] state.categories) state.article |> Html.map ArticleMsg


{-| The start of a Markdown text without its markers, for the second line of a row.
-}
plain : String -> String
plain text =
    text
        |> String.replace "## " ""
        |> String.replace "**" ""
        |> String.replace "\n" " "
