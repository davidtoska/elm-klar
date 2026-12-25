module Page.Kb exposing (Msg, State, init, isDirty, keepDraft, openArticle, openEdit, openHistory, openList, overlays, update, view, viewArticle, viewEdit, viewHistory)

{-| The knowledge base (screen 13): a `Splitter` with the category `Tree` (counts, filter
box) beside the article list of the selected category, and a search over title, keywords
and text that the server does. The article page (screen 14) is `Page.Article`; its state
lives here so the two share the categories, as do those of the form (`Page.ArticleEdit`),
the history (`Page.ArticleHistory`) and the category dialog (`Page.KbCategory`).
-}

import Api
import Api.Kb as Kb
import Context exposing (Context, Out(..))
import Copy
import Copy.Names as Names
import Fmt
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay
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
import Page.ArticleEdit
import Page.ArticleHistory
import Page.KbCategory
import Route


type alias State =
    { categories : Remote (List Kb.Category)
    , tree : Tree.State Int
    , split : Splitter.State
    , input : SearchInput.State
    , text : String
    , selected : Maybe Int
    , page : Int
    , list : Remote (Api.Page Kb.Article)
    , waiting : Maybe (Api.Page Kb.Article)
    , article : Page.Article.State
    , edit : Page.ArticleEdit.State
    , history : Page.ArticleHistory.State
    , category : Page.KbCategory.State
    }


type Msg
    = GotCategories (Result Api.Failure (List Kb.Category))
    | GotList Int String Int (Result Api.Failure (Api.Page Kb.Article))
    | TreeMsg Tree.Msg
    | SplitMsg Splitter.Msg
    | InputMsg SearchInput.Msg
    | GoToPage Int
    | Retry
    | GotWaiting (Result Api.Failure (Api.Page Kb.Article))
    | OpenCategory String (Maybe Kb.Category)
    | CategoryMsg Page.KbCategory.Msg
    | EditMsg Page.ArticleEdit.Msg
    | HistoryMsg Page.ArticleHistory.Msg
    | ArticleMsg Page.Article.Msg


init : Locale -> State
init l =
    { categories = Remote.NotAsked
    , tree = Tree.init "kb-tree"
    , split = Splitter.init "kb-split" [ Splitter.percent 30, Splitter.percent 70 ]
    , input = SearchInput.init "kb-search"
    , text = ""
    , selected = Nothing
    , page = 1
    , list = Remote.NotAsked
    , waiting = Nothing
    , article = Page.Article.init
    , edit = Page.ArticleEdit.init l
    , history = Page.ArticleHistory.init
    , category = Page.KbCategory.init l
    }


isDirty : State -> Bool
isDirty state =
    Page.ArticleEdit.isDirty state.edit


{-| A fresh knowledge base that keeps the article someone was writing when the session ended.
-}
keepDraft : Locale -> State -> State
keepDraft l old =
    let
        fresh =
            init l
    in
    { fresh | edit = old.edit }


loadCategories : Locale -> State -> ( State, Cmd Msg )
loadCategories l state =
    if Remote.isLoaded state.categories || Remote.isLoading state.categories then
        ( state, Cmd.none )

    else
        ( { state | categories = Remote.Loading }, Api.get l "/api/kb/categories" Kb.categories GotCategories )


{-| The list screen, for `/kb` and `/kb/category/:id`.
-}
openList : Context -> Maybe Int -> State -> ( State, Cmd Msg )
openList context selected state0 =
    let
        l =
            Context.locale context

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
    ( { next | list = Remote.Loading }
    , Cmd.batch
        [ catCmd
        , fetch l selected next.text 1
        , if context.can "kb.publish" then
            Api.get l Kb.reviewUrl Kb.articles GotWaiting

          else
            Cmd.none
        ]
    )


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


{-| The form, for `/kb/new` and `/kb/:id/edit`.
-}
openEdit : Locale -> Page.ArticleEdit.Target -> State -> ( State, Cmd Msg )
openEdit l target state0 =
    let
        ( state, catCmd ) =
            loadCategories l state0

        ( edit, cmd ) =
            Page.ArticleEdit.open l target state.selected state.edit
    in
    ( { state | edit = edit }, Cmd.batch [ catCmd, Cmd.map EditMsg cmd ] )


openHistory : Locale -> Int -> State -> ( State, Cmd Msg )
openHistory l id state =
    let
        ( history, cmd ) =
            Page.ArticleHistory.open l id state.history
    in
    ( { state | history = history }, Cmd.map HistoryMsg cmd )


fetch : Locale -> Maybe Int -> String -> Int -> Cmd Msg
fetch l category text page =
    Api.get l (Kb.articleUrl category text page) Kb.articles (GotList (Maybe.withDefault 0 category) text page)


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    let
        l =
            Context.locale context
    in
    case msg of
        GotCategories (Ok list) ->
            ( { state | categories = Remote.Loaded list, tree = Tree.expandAll (nodes l list) state.tree }, Cmd.none, Nothing )

        GotCategories (Err error) ->
            ( { state | categories = Remote.settle state.categories (Err error.problem) }, Cmd.none, expired error )

        GotList category text page result ->
            if category /= Maybe.withDefault 0 state.selected || text /= state.text || page /= state.page then
                ( state, Cmd.none, Nothing )

            else
                case result of
                    Ok answer ->
                        ( { state | list = Remote.settle state.list (Ok answer) }, Cmd.none, Nothing )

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
                Just (Go (Route.Kb chosen))

              else
                Nothing
            )

        SplitMsg inner ->
            let
                ( split, cmd ) =
                    Splitter.update inner state.split
            in
            ( { state | split = split }, Cmd.map SplitMsg cmd, Nothing )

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
                , Nothing
                )

            else
                ( { state | input = input }, Cmd.map InputMsg cmd, Nothing )

        GoToPage page ->
            ( { state | page = page, list = Remote.refresh state.list }, fetch l state.selected state.text page, Nothing )

        Retry ->
            ( { state | list = Remote.Loading }, fetch l state.selected state.text state.page, Nothing )

        ArticleMsg inner ->
            let
                ( article, cmd, out ) =
                    Page.Article.update context inner state.article
            in
            ( { state | article = article }, Cmd.map ArticleMsg cmd, out )

        HistoryMsg inner ->
            let
                ( history, cmd, out ) =
                    Page.ArticleHistory.update context inner state.history
            in
            ( { state | history = history }, Cmd.map HistoryMsg cmd, out )

        EditMsg inner ->
            let
                ( edit, cmd, out ) =
                    Page.ArticleEdit.update context inner state.edit
            in
            ( { state | edit = edit }
            , Cmd.map EditMsg cmd
            , case out of
                Page.ArticleEdit.Stay ->
                    Nothing

                Page.ArticleEdit.Expired ->
                    Just SessionEnded

                Page.ArticleEdit.Done id ->
                    Just (Go (Route.KbArticle id))
            )

        GotWaiting result ->
            ( { state | waiting = Result.toMaybe result }, Cmd.none, Nothing )

        OpenCategory opener editing ->
            let
                ( category, cmd ) =
                    Page.KbCategory.open l opener editing state.category
            in
            ( { state | category = category }, Cmd.map CategoryMsg cmd, Nothing )

        CategoryMsg inner ->
            let
                ( category, cmd, out ) =
                    Page.KbCategory.update context inner state.category

                next =
                    { state | category = category }
            in
            case out of
                Page.KbCategory.Stay ->
                    ( next, Cmd.map CategoryMsg cmd, Nothing )

                Page.KbCategory.Expired ->
                    ( next, Cmd.map CategoryMsg cmd, Just SessionEnded )

                Page.KbCategory.Saved ->
                    ( { next | categories = Remote.refresh next.categories }
                    , Cmd.batch [ Cmd.map CategoryMsg cmd, Api.get l "/api/kb/categories" Kb.categories GotCategories ]
                    , Just (Notify Theme.Success (Copy.p l "Kategorien er lagret." "The category is saved."))
                    )


expired : Api.Failure -> Maybe Out
expired error =
    if Api.expired error then
        Just SessionEnded

    else
        Nothing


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


view : Context -> State -> Html Msg
view context state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Kunnskapsbase" "Knowledge base")
            , PageHeader.subtitle (Copy.p l "Artikler som hjelper kunder og kolleger. Søk i tittel, nøkkelord og tekst." "Articles that help customers and colleagues. Search title, keywords and text.")
            , PageHeader.actions (actions context state)
            ]
        , waitingFor settings state
        , Splitter.view SplitMsg
            [ Splitter.height 640, Splitter.stackBelow 900, Splitter.settings settings ]
            state.split
            [ Splitter.pane (Copy.p l "Kategorier" "Categories") (treeView settings state) |> Splitter.minPixels 220
            , Splitter.pane (Copy.p l "Artikler" "Articles") (listView settings state) |> Splitter.minPixels 320
            ]
        ]


{-| New article for those who write; for those who publish also the categories: a new one, or
the one that is selected.
-}
actions : Context -> State -> List (Html Msg)
actions context state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        selected =
            Remote.withDefault [] state.categories |> List.filter (\c -> Just c.id == state.selected) |> List.head

        button id opened text =
            Button.view [ Button.id id, Button.onClick (OpenCategory id opened), Button.settings settings ] text
    in
    (if context.can "kb.publish" then
        (Maybe.map (\c -> [ button "edit-category" (Just c) (Copy.p l "Endre kategori" "Edit category") ]) selected |> Maybe.withDefault [])
            ++ [ button "new-category" Nothing (Copy.p l "Ny kategori" "New category") ]

     else
        []
    )
        ++ (if context.can "kb.write" then
                [ Button.view [ Button.id "new-article", Button.primary, Button.icon Icon.plus, Button.href (Link.internal (Route.href Route.KbNew)), Button.settings settings ] (Copy.p l "Ny artikkel" "New article") ]

            else
                []
           )


{-| The articles that wait for this person's review; nothing when there are none.
-}
waitingFor : Settings -> State -> Html Msg
waitingFor settings state =
    let
        l =
            Settings.locale settings
    in
    case state.waiting of
        Just answer ->
            if List.isEmpty answer.items then
                Html.text ""

            else
                Card.view [ Card.title (Copy.p l "Venter på din vurdering" "Waiting for your review"), Card.headingLevel 2, Card.id "kb-waiting" ]
                    [ ListItem.list [ ListItem.ariaLabel (Copy.p l "Venter på din vurdering" "Waiting for your review") ]
                        (List.map
                            (\a ->
                                ListItem.view
                                    [ ListItem.href (Route.href (Route.KbArticle a.id))
                                    , ListItem.secondary (Copy.p l "Skrevet av " "Written by " ++ a.authorName)
                                    , ListItem.meta (Fmt.dateTime settings a.updatedAt)
                                    ]
                                    a.title
                            )
                            answer.items
                        )
                    ]

        Nothing ->
            Html.text ""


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
    Layout.stack [ Layout.gap 3 ]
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
        , ListItem.secondary
            ((if article.linkedTickets == 0 then
                ""

              else if article.linkedTickets == 1 then
                Copy.p l "Lenket i 1 sak" "Linked in 1 ticket" ++ " · "

              else
                Copy.p l ("Lenket i " ++ String.fromInt article.linkedTickets ++ " saker") ("Linked in " ++ String.fromInt article.linkedTickets ++ " tickets") ++ " · "
             )
                ++ Copy.excerpt 140 (plain article.summary)
            )
        , ListItem.trailing
            [ Badge.status (Kb.statusTone article.status) (Names.articleStatus l article.status)
            , Badge.status Theme.Neutral (String.toUpper article.locale)
            ]
        , ListItem.highlight text
        ]
        article.title


{-| The article screen.
-}
viewArticle : Context -> State -> Html Msg
viewArticle context state =
    Page.Article.view context (Remote.withDefault [] state.categories) state.article |> Html.map ArticleMsg


viewEdit : Context -> State -> Html Msg
viewEdit context state =
    Page.ArticleEdit.view context state.categories state.edit |> Html.map EditMsg


viewHistory : Context -> State -> Html Msg
viewHistory context state =
    Page.ArticleHistory.view context state.history |> Html.map HistoryMsg


overlays : Settings -> State -> List (Overlay.Overlay Msg)
overlays settings state =
    Page.KbCategory.overlays settings (Remote.withDefault [] state.categories) state.category |> List.map (Overlay.map CategoryMsg)


{-| The start of a Markdown text without its markers, for the second line of a row.
-}
plain : String -> String
plain text =
    text
        |> String.replace "## " ""
        |> String.replace "**" ""
        |> String.replace "\n" " "
