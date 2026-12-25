module Page.Products exposing (Model, Msg, Out, enter, init, update, view)

{-| Screen 40, Catalogue (H28): the category tree with its counts at the left and the products of
the chosen branch at the right, in a `Splitter`. The branch, the state, the supplier and "below
reorder point" are parameters of the `ServerList`, so the address keeps all of them and a deep link
opens the tree at its category. The counts come from `P/categories` and equal the list's total for
the branch alone.
-}

import Api exposing (Failure)
import Api.Catalog as Catalog exposing (Categories, Category, Row)
import Api.Records exposing (Action)
import Context exposing (Context)
import Copy.Catalog as T
import Copy.Sales
import Dict
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Splitter as Splitter
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Tree as Tree
import Narrowed
import Route
import Url.Builder


{-| `opened`: the category whose parents were opened last, so a branch the person closes stays closed.
-}
type alias Model =
    { list : ServerList.State String Row
    , create : Maybe Action
    , categories : Remote Categories
    , tree : Tree.State String
    , opened : String
    , split : Splitter.State
    , supplier : Select.State String
    , suppliers : Remote (List (Select.Option String))
    , asked : Bool
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Failure ( ServerList.Answer Row, Maybe Action ))
    | GotCategories (Result Failure Categories)
    | TreeMsg Tree.Msg
    | SplitMsg Splitter.Msg
    | SupplierMsg (Select.Msg String)
    | GotSuppliers String (Result Failure (List (Select.Option String)))
    | SetState String
    | ClearFilters
    | RetryCategories


type alias Out =
    Result () (Maybe String)


init : Model
init =
    { list =
        (ServerList.init "products" []).state
            |> ServerList.setParamNames (Narrowed.names "products")
            |> ServerList.setDefaultSort [ ( Table.columnId "title", Table.Ascending ) ]
            |> .state
    , create = Nothing
    , categories = Remote.NotAsked
    , tree = Tree.init "category-tree"
    , opened = ""
    , split = Splitter.init "catalogue-split" [ Splitter.percent 27, Splitter.percent 73 ]
    , supplier = Select.init "products-supplier"
    , suppliers = Remote.NotAsked
    , asked = False
    }


{-| The page came up, or its address changed. The counts are asked for once a visit.
-}
enter : (String -> String) -> String -> Model -> ( Model, Cmd Msg, Out )
enter scope query model =
    let
        step =
            ServerList.fromQueryString query model.list

        ( next, cmd, out ) =
            follow scope
                model
                (if List.isEmpty step.requests && not model.asked then
                    ServerList.refresh step.state

                 else
                    step
                )
    in
    if model.asked then
        ( next, cmd, out )

    else
        ( { next | categories = Remote.refresh model.categories }, Cmd.batch [ cmd, getCategories scope ], out )


getCategories : (String -> String) -> Cmd Msg
getCategories scope =
    Api.get (scope "categories") Catalog.categoriesDecoder GotCategories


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

        GotCategories result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Err () )

                    else
                        ( { model | categories = Remote.settle model.categories (Err (Api.failureProblem failure)) }, Cmd.none, Ok Nothing )

                Ok categories ->
                    ( showBranch { model | categories = Remote.Loaded categories }, Cmd.none, Ok Nothing )

        RetryCategories ->
            ( { model | categories = Remote.Loading }, getCategories scope, Ok Nothing )

        TreeMsg inner ->
            let
                ( tree, cmd ) =
                    Tree.update inner model.tree

                ( next, listCmd, out ) =
                    follow scope { model | tree = tree } (setParam "branch" (Tree.selectedId Ids.string tree |> Maybe.withDefault "") model.list)
            in
            ( next, Cmd.batch [ Cmd.map TreeMsg cmd, listCmd ], out )

        SplitMsg inner ->
            Splitter.update inner model.split |> (\( split, cmd ) -> ( { model | split = split }, Cmd.map SplitMsg cmd, Ok Nothing ))

        SupplierMsg inner ->
            let
                ( supplier, cmd ) =
                    Select.update inner model.supplier

                asks =
                    Select.isOpen supplier && (not (Select.isOpen model.supplier) || Select.query supplier /= Select.query model.supplier)

                ( next, listCmd, out ) =
                    follow scope
                        { model
                            | supplier = supplier
                            , suppliers =
                                if asks then
                                    Remote.refresh model.suppliers

                                else
                                    model.suppliers
                        }
                        (setParam "supplier" (Select.value supplier |> Maybe.withDefault "") model.list)
            in
            ( next
            , Cmd.batch
                [ Cmd.map SupplierMsg cmd
                , listCmd
                , if asks then
                    Catalog.lookup scope "suppliers" (Select.query supplier) (GotSuppliers (Select.query supplier))

                  else
                    Cmd.none
                ]
            , out
            )

        GotSuppliers query result ->
            ( if query == Select.query model.supplier then
                { model | suppliers = Remote.settle model.suppliers (Result.mapError Api.failureProblem result) }

              else
                model
            , Cmd.none
            , Ok Nothing
            )

        SetState value ->
            follow scope
                model
                (ServerList.setParams
                    (( if value == "below" then
                        "quick"

                       else
                        "status"
                     , value
                     )
                        :: List.filter (\( name, _ ) -> name /= "quick" && name /= "status") (ServerList.params model.list)
                    )
                    model.list
                )

        ClearFilters ->
            follow scope model (ServerList.fromQueryString "" model.list)


setParam : String -> String -> ServerList.State String Row -> ServerList.Step String Row
setParam name value list =
    ServerList.setParams (( name, value ) :: List.filter (\( n, _ ) -> n /= name) (ServerList.params list)) list


param : String -> Model -> String
param name model =
    ServerList.params model.list |> Dict.fromList |> Dict.get name |> Maybe.withDefault ""


follow : (String -> String) -> Model -> ServerList.Step String Row -> ( Model, Cmd Msg, Out )
follow scope model step =
    ( showBranch { model | list = step.state, asked = model.asked || not (List.isEmpty step.requests) }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map (\request -> Api.get (scope (requestPath request)) Catalog.answerDecoder (Answered request)) step.requests
        )
    , Ok
        (if List.isEmpty step.requests then
            Nothing

         else
            Just (ServerList.toQueryString step.state)
        )
    )


{-| The tree and the supplier control show what the address says; the branches above a category
that came with a link are opened.
-}
showBranch : Model -> Model
showBranch model =
    let
        branch =
            param "branch" model

        supplier =
            param "supplier" model

        selected =
            Tree.select Ids.string branch model.tree

        parents =
            Remote.toMaybe model.categories |> Maybe.map (.items >> List.map (\c -> ( c.id, c.parent )) >> Dict.fromList)
    in
    { model
        | tree =
            case ( parents, model.opened == branch ) of
                ( Just all, False ) ->
                    List.foldl (Tree.expand Ids.string) selected (ancestors all branch)

                _ ->
                    selected
        , opened =
            if parents == Nothing then
                model.opened

            else
                branch
        , supplier =
            if (Select.value model.supplier |> Maybe.withDefault "") == supplier then
                model.supplier

            else
                Select.setValue
                    (if supplier == "" then
                        Nothing

                     else
                        Just supplier
                    )
                    model.supplier
    }


ancestors : Dict.Dict String String -> String -> List String
ancestors parents id =
    case Dict.get id parents of
        Just "" ->
            []

        Just parent ->
            parent :: ancestors parents parent

        Nothing ->
            []


requestPath : ServerList.Request -> String
requestPath request =
    case Narrowed.parameters request.params of
        [] ->
            Api.listUrl "products" request.query

        own ->
            Api.listUrl "products" request.query ++ "&" ++ String.dropLeft 1 (Url.Builder.toQuery own)


exportPath : Model -> String
exportPath model =
    Url.Builder.relative [ "products", "export.csv" ] (Url.Builder.string "q" (ServerList.query model.list).search :: Narrowed.parameters (ServerList.params model.list))


view : Context -> (Msg -> msg) -> (String -> String) -> Model -> Html msg
view ctx toMsg scope model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        createButton =
            case model.create of
                Just _ ->
                    [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "product-new", Button.href (Link.internal (Route.href (Route.forRecord ctx.user.actor.org "products" "new"))), Button.settings settings ] (T.newProduct locale) ]

                Nothing ->
                    []

        exportButton =
            if ctx.can "export.csv" then
                [ Button.view [ Button.secondary, Button.icon Icon.download, Button.id "products-export", Button.newTab, Button.href (Link.internal ("/api/v1/" ++ scope (exportPath model))), Button.settings settings ] (Copy.Sales.exportCsv locale) ]

            else
                []
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (T.catalogue locale)
            , PageHeader.subtitle (T.intro locale)
            , PageHeader.actions (createButton ++ exportButton)
            ]
        , Splitter.view (SplitMsg >> toMsg)
            [ Splitter.height 720, Splitter.stackBelow 760, Splitter.stackedAsContent, Splitter.settings settings ]
            model.split
            [ Splitter.pane (T.categories locale) (treeView ctx toMsg model) |> Splitter.minPixels 220
            , Splitter.pane (T.products locale) (listView ctx toMsg createButton model) |> Splitter.minPixels 420
            ]
        ]


treeView : Context -> (Msg -> msg) -> Model -> Html msg
treeView ctx toMsg model =
    Tree.viewRemote (TreeMsg >> toMsg)
        [ Tree.ariaLabel (T.categories ctx.locale)
        , Tree.filterBox
        , Tree.filterPlaceholder (T.filterCategories ctx.locale)
        , Tree.onRetry (toMsg RetryCategories)
        , Tree.settings ctx.settings
        ]
        model.tree
        (Remote.map (nodes ctx.locale) model.categories)


nodes : Locale -> Categories -> List (Tree.Node String)
nodes locale categories =
    (Tree.leaf Ids.string "" (T.allProducts locale) |> Tree.withCount categories.total)
        :: Tree.fromFlat Ids.string
            { id = .id
            , parent =
                \c ->
                    if c.parent == "" then
                        Nothing

                    else
                        Just c.parent
            , label = nameOf locale
            , decorate = \c -> Tree.withCount c.count
            }
            categories.items


nameOf : Locale -> Category -> String
nameOf locale c =
    Locale.pick locale { en = c.nameEn, nb = c.nameNb }


listView : Context -> (Msg -> msg) -> List (Html msg) -> Model -> Html msg
listView ctx toMsg createButton model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        shown =
            if param "quick" model == "below" then
                "below"

            else
                param "status" model

        supplierName id =
            -- The rows of a list narrowed to one supplier name it.
            ServerList.rows model.list |> Remote.toMaybe |> Maybe.andThen List.head |> Maybe.map .supplierTitle |> Maybe.withDefault id

        belowMark row =
            if row.below && row.status == "active" then
                Badge.status Theme.Warning (T.below locale)

            else
                Html.text ""
    in
    Layout.stack [ Layout.gap 4, Layout.padding 2 ]
        [ Layout.row [ Layout.gap 3, Layout.wrap ]
            [ SegmentedControl.view
                [ SegmentedControl.id "products-state"
                , SegmentedControl.label (T.state locale)
                , SegmentedControl.options
                    [ SegmentedControl.option "" (T.anyState locale)
                    , SegmentedControl.option "active" (T.stateName locale "active")
                    , SegmentedControl.option "discontinued" (T.stateName locale "discontinued")
                    , SegmentedControl.option "below" (T.below locale)
                    ]
                , SegmentedControl.selected shown
                , SegmentedControl.onChange (SetState >> toMsg)
                , SegmentedControl.settings settings
                ]
            , if ctx.can "supply.read" then
                Select.view (SupplierMsg >> toMsg)
                    [ Select.label (T.supplier locale)
                    , Select.serverSearch
                    , Select.remote model.suppliers
                    , Select.placeholder (T.anySupplier locale)
                    , Select.valueText supplierName
                    , Select.clearable
                    , Select.settings settings
                    ]
                    model.supplier

              else
                Html.text ""
            ]
        , ServerList.viewTable (ListMsg >> toMsg)
            [ Table.ariaLabel (T.products locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "number") (T.sku locale) .number [ Table.width 130 ]
                , Table.link (Table.columnId "title") (T.name locale) { text = .title, target = \r -> Link.internal (Route.href (Route.forRecord org "products" r.id)) } [ Table.minWidth 200 ]
                , Table.text (Table.columnId "amount") (T.price locale) (.price >> Maybe.map (Money.toString locale) >> Maybe.withDefault "") [ Table.alignRight, Table.width 125 ]
                , Table.int (Table.columnId "available") (T.available locale) .available [ Table.unsortable, Table.alignRight, Table.width 90 ]
                , Table.status (Table.columnId "status") (T.state locale) (\r -> ( stateTone r.status, T.stateName locale r.status )) [ Table.width 120 ]
                , Table.text (Table.columnId "category") (T.category locale) (\r -> Locale.pick locale { en = r.categoryEn, nb = r.categoryNb }) [ Table.unsortable, Table.width 160 ]
                , Table.custom (Table.columnId "below") (T.point locale) belowMark [ Table.unsortable, Table.width 180 ]
                , Table.text (Table.columnId "supplier") (T.supplier locale) .supplierTitle [ Table.unsortable, Table.width 200 ]
                ]
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.searchable
            , Table.searchPlaceholder (T.searchProducts locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title", "amount", "status" ])
            , Table.emptyState
                [ EmptyState.title (T.noProducts locale)
                , EmptyState.description (T.noProductsHint locale)
                , EmptyState.actions
                    (Button.view [ Button.secondary, Button.id "products-clear", Button.onClick (toMsg ClearFilters), Button.settings settings ] (Copy.Sales.clearFilters locale)
                        :: createButton
                    )
                ]
            ]
            model.list
        ]


stateTone : String -> Theme.Tone
stateTone status =
    if status == "active" then
        Theme.Success

    else
        Theme.Neutral
