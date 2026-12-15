module Page.Departments exposing (Model, Msg, init, update, view)

{-| The org chart: the departments as a Klar.Tree. A click selects a department and shows
its head, size and a link to its page; Enter or a double click opens the page.
-}

import Api exposing (Department, Failure)
import Browser.Navigation as Nav
import Context exposing (Context)
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Tree as Tree
import Route
import Ui


type alias Model =
    { departments : Remote (List Department)
    , tree : Tree.State Int
    }


type Msg
    = GotDepartments (Result Failure (List Department))
    | TreeMsg Tree.Msg
    | Open Int
    | Refresh


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { departments = Remote.Loading, tree = Tree.init "org-tree" }, request ctx )


request : Context -> Cmd Msg
request ctx =
    Api.get (Ui.lang ctx) "/api/departments" Api.departmentsDecoder GotDepartments


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        GotDepartments result ->
            let
                departments =
                    Ui.settle model.departments result

                -- The first time the data arrives the top level is open.
                tree =
                    case ( model.departments, result ) of
                        ( Remote.Loading, Ok items ) ->
                            Tree.setExpandedIds Ids.int (List.filter (\d -> d.parentId == 0) items |> List.map .id) model.tree

                        _ ->
                            model.tree
            in
            ( { model | departments = departments, tree = tree }, Cmd.none, Ui.expired result )

        TreeMsg inner ->
            let
                ( tree, cmd ) =
                    Tree.update inner model.tree
            in
            ( { model | tree = tree }, Cmd.map TreeMsg cmd, False )

        Open id ->
            ( model, Nav.pushUrl ctx.key (Route.toPath (Route.Department id)), False )

        Refresh ->
            ( { model | departments = Remote.refresh model.departments }, request ctx, False )


nodes : List Department -> List (Tree.Node Int)
nodes departments =
    let
        below parent =
            List.filter (\d -> d.parentId == parent) departments
                |> List.map build

        build d =
            let
                kids =
                    below d.id

                node =
                    if List.isEmpty kids then
                        Tree.leaf Ids.int d.id d.name

                    else
                        Tree.branch Ids.int d.id d.name kids
            in
            node
                |> Tree.withIcon Icon.building
                |> Tree.withCount d.employeeCount
                |> Tree.withDescription d.headName
                |> Tree.withKeywords [ d.headName ]
    in
    below 0


view : Context -> Model -> Html Msg
view ctx model =
    let
        selected =
            Tree.selectedId Ids.int model.tree
                |> Maybe.andThen (\id -> Remote.toMaybe model.departments |> Maybe.andThen (List.filter (\d -> d.id == id) >> List.head))
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Ui.pick ctx "Organisasjon" "Organization")
            , PageHeader.subtitle (Remote.toMaybe model.departments |> Maybe.map (List.length >> String.fromInt) |> Maybe.withDefault "")
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh, Button.settings ctx.settings ] (Ui.pick ctx "Last på nytt" "Reload") ]
            ]
        , Layout.grid [ Layout.minColumn 420, Layout.gap 6 ]
            [ Card.view [ Card.title (Ui.pick ctx "Avdelinger" "Departments") ]
                [ Tree.viewRemote TreeMsg
                    [ Tree.ariaLabel (Ui.pick ctx "Avdelinger" "Departments")
                    , Tree.filterBox
                    , Tree.filterPlaceholder (Ui.pick ctx "Søk i avdelinger og ledere" "Search departments and heads")
                    , Tree.onOpen Open
                    , Tree.onRetry Refresh
                    , Tree.emptyState [ EmptyState.title (Ui.pick ctx "Ingen avdelinger" "No departments") ]
                    , Tree.settings ctx.settings
                    ]
                    model.tree
                    (Remote.map nodes model.departments)
                ]
            , Card.view [ Card.title (Ui.pick ctx "Valgt avdeling" "Selected department") ]
                [ case selected of
                    Just d ->
                        Layout.stack [ Layout.gap 4 ]
                            [ DescriptionList.view [ DescriptionList.settings ctx.settings ]
                                [ DescriptionList.text (Ui.pick ctx "Navn" "Name") d.name
                                , DescriptionList.maybe (Ui.pick ctx "Leder" "Head") (nonEmpty d.headName)
                                , DescriptionList.text (Ui.pick ctx "Ansatte" "Employees") (String.fromInt d.employeeCount)
                                ]
                            , Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Department d.id))) (Ui.pick ctx "Åpne avdelingen" "Open the department")
                            ]

                    Nothing ->
                        EmptyState.view
                            [ EmptyState.icon Icon.building
                            , EmptyState.title (Ui.pick ctx "Velg en avdeling" "Select a department")
                            , EmptyState.description (Ui.pick ctx "Bruk piltastene i treet, eller klikk på en avdeling." "Use the arrow keys in the tree, or click a department.")
                            , EmptyState.settings ctx.settings
                            ]
                ]
            ]
        ]


nonEmpty : String -> Maybe String
nonEmpty s =
    if String.trim s == "" then
        Nothing

    else
        Just s
