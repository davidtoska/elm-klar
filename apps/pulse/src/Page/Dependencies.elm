module Page.Dependencies exposing (Model, Msg, init, update, view)

{-| Screen 6: the dependency tree. Left, a lazy `Tree` rooted at the tier 1 services, with a switch
between "Depends on" and "Used by"; each level is fetched when a node opens. Right, the selected
service's facts and its blast radius, from the server (plan X11). Enter opens the service.
-}

import Api
import Api.Catalogue as Catalogue exposing (ServiceDetail)
import Api.Deploys as Deploys exposing (BlastItem, DepNode)
import Context exposing (Context, Out(..))
import Copy as CopyAll
import Copy.Catalogue as CatalogueCopy
import Copy.Deploys as Copy exposing (pick)
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Klar.DescriptionList as DescriptionList
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings
import Klar.Splitter as Splitter
import Klar.Text as Text
import Klar.Tree as Tree
import Route
import Ui


type alias Model =
    { direction : String
    , tree : Tree.State String
    , roots : Remote (List Catalogue.ServiceRow)
    , kids : Dict String (Remote (List DepNode))
    , selected : Maybe String
    , facts : Remote ServiceDetail
    , blast : Remote (List BlastItem)
    , split : Splitter.State
    }


type Msg
    = TreeMsg Tree.Msg
    | GotRoots (Result Remote.Problem (List Catalogue.ServiceRow))
    | GotKids String String (Result Remote.Problem (List DepNode))
    | RetryKids String
    | RetryRoots
    | RetrySelected
    | Direction String
    | GotFacts String (Result Remote.Problem ServiceDetail)
    | GotBlast String (Result Remote.Problem (List BlastItem))
    | SplitMsg Splitter.Msg
    | Opened String


init : Context -> ( Model, Cmd Msg, List Out )
init ctx =
    ( { direction = "down"
      , tree = Tree.init "dependency-tree"
      , roots = Remote.Loading
      , kids = Dict.empty
      , selected = Nothing
      , facts = Remote.NotAsked
      , blast = Remote.NotAsked
      , split = Splitter.init "dependency-split" [ Splitter.percent 50, Splitter.percent 50 ]
      }
    , loadRoots ctx
    , []
    )


loadRoots : Context -> Cmd Msg
loadRoots ctx =
    Api.get (Settings.locale ctx.settings)
        "/services?pageSize=100&sort=name"
        (D.field "items" (D.list Catalogue.serviceRowDecoder))
        GotRoots


loadKids : Context -> String -> String -> String -> Cmd Msg
loadKids ctx direction id key =
    Api.get (Settings.locale ctx.settings)
        ("/services/" ++ key ++ "/dependencies?direction=" ++ direction)
        Deploys.depNodesDecoder
        (GotKids direction id)


{-| A node id is the path from its root, so a service reached two ways is two nodes.
-}
keyOf : String -> String
keyOf id =
    String.split "/" id |> List.reverse |> List.head |> Maybe.withDefault id


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        TreeMsg inner ->
            let
                ( tree, cmd ) =
                    Tree.update inner model.tree

                requests =
                    Tree.loadRequests Ids.string tree

                chosen =
                    Tree.selectedId Ids.string tree

                ( withSelection, selectCmd ) =
                    if chosen /= model.selected then
                        select ctx chosen { model | tree = tree }

                    else
                        ( { model | tree = tree }, Cmd.none )
            in
            ( { withSelection | kids = List.foldl (\id -> Dict.insert id Remote.Loading) model.kids requests }
            , Cmd.batch (Cmd.map TreeMsg cmd :: selectCmd :: List.map (\id -> loadKids ctx model.direction id (keyOf id)) requests)
            , []
            )

        GotRoots result ->
            let
                ( roots, ended ) =
                    Api.settle model.roots (Result.map (List.filter (\r -> r.tier == 1)) result)
            in
            ( { model | roots = roots }, Cmd.none, endIf ended )

        GotKids direction id result ->
            if direction /= model.direction then
                ( model, Cmd.none, [] )

            else
                let
                    ( kids, ended ) =
                        Api.settle (Dict.get id model.kids |> Maybe.withDefault Remote.Loading) result
                in
                ( { model | kids = Dict.insert id kids model.kids }, Cmd.none, endIf ended )

        RetryKids id ->
            ( { model | kids = Dict.insert id Remote.Loading model.kids }, loadKids ctx model.direction id (keyOf id), [] )

        RetryRoots ->
            ( { model | roots = Remote.refresh model.roots }, loadRoots ctx, [] )

        RetrySelected ->
            select ctx model.selected model |> (\( m, cmd ) -> ( m, cmd, [] ))

        Direction direction ->
            if direction == model.direction then
                ( model, Cmd.none, [] )

            else
                ( { model
                    | direction = direction
                    , tree = Tree.init "dependency-tree"
                    , kids = Dict.empty
                    , selected = Nothing
                    , facts = Remote.NotAsked
                    , blast = Remote.NotAsked
                  }
                , Cmd.none
                , []
                )

        GotFacts key result ->
            if Maybe.map keyOf model.selected /= Just key then
                ( model, Cmd.none, [] )

            else
                let
                    ( facts, ended ) =
                        Api.settle model.facts result
                in
                ( { model | facts = facts }, Cmd.none, endIf ended )

        GotBlast key result ->
            if Maybe.map keyOf model.selected /= Just key then
                ( model, Cmd.none, [] )

            else
                let
                    ( blast, ended ) =
                        Api.settle model.blast result
                in
                ( { model | blast = blast }, Cmd.none, endIf ended )

        SplitMsg inner ->
            Splitter.update inner model.split |> (\( s, c ) -> ( { model | split = s }, Cmd.map SplitMsg c, [] ))

        Opened id ->
            ( model, Cmd.none, [ Go (Route.Service (keyOf id)) ] )


select : Context -> Maybe String -> Model -> ( Model, Cmd Msg )
select ctx chosen model =
    case chosen of
        Nothing ->
            ( { model | selected = Nothing, facts = Remote.NotAsked, blast = Remote.NotAsked }, Cmd.none )

        Just id ->
            let
                key =
                    keyOf id

                l =
                    Settings.locale ctx.settings
            in
            ( { model | selected = Just id, facts = Remote.Loading, blast = Remote.Loading }
            , Cmd.batch
                [ Api.get l ("/services/" ++ key) Catalogue.serviceDecoder (GotFacts key)
                , Api.get l ("/services/" ++ key ++ "/impact") Deploys.blastDecoder (GotBlast key)
                ]
            )


endIf : Bool -> List Out
endIf ended =
    if ended then
        [ SessionEnded ]

    else
        []



-- VIEW


nodeOf : Locale -> Dict String (Remote (List DepNode)) -> String -> String -> String -> Bool -> Tree.Node String
nodeOf l kids id name status expandable =
    (if expandable then
        Tree.lazy Ids.string
            id
            name
            (Dict.get id kids
                |> Maybe.withDefault Remote.NotAsked
                |> Remote.map (List.map (\n -> nodeOf l kids (id ++ "/" ++ n.key) n.name n.status n.hasMore))
            )

     else
        Tree.leaf Ids.string id name
    )
        |> Tree.withBadge (Ui.statusTone status) (CopyAll.statusName l status)


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.dependenciesTitle l)
            , PageHeader.subtitle (Copy.dependenciesLead l)
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ SegmentedControl.view
                [ SegmentedControl.label (Copy.directionLabel l)
                , SegmentedControl.id "dependency-direction"
                , SegmentedControl.options [ SegmentedControl.option "down" (Copy.directionDown l), SegmentedControl.option "up" (Copy.directionUp l) ]
                , SegmentedControl.selected model.direction
                , SegmentedControl.onChange Direction
                , SegmentedControl.settings ctx.settings
                ]
            , Splitter.view SplitMsg
                [ Splitter.height 560, Splitter.stackBelow 800, Splitter.stackedAsContent, Splitter.settings ctx.settings ]
                model.split
                [ Splitter.pane (Copy.dependenciesAria l) (treeView ctx model) |> Splitter.minPixels 240
                , Splitter.pane (Copy.factsHeading l) (detail ctx model) |> Splitter.minPixels 240
                ]
            ]
    , overlays = []
    }


treeView : Context -> Model -> Html Msg
treeView ctx model =
    let
        l =
            Settings.locale ctx.settings

        nodes rows =
            List.map
                (\r ->
                    nodeOf l model.kids r.key r.name r.status True
                )
                rows
    in
    Tree.viewRemote TreeMsg
        [ Tree.ariaLabel (Copy.dependenciesAria l)
        , Tree.onOpen Opened
        , Tree.onRetry RetryRoots
        , Tree.onRetryChildren RetryKids
        , Tree.settings ctx.settings
        ]
        model.tree
        (Remote.map nodes model.roots)


detail : Context -> Model -> Html Msg
detail ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    case model.selected of
        Nothing ->
            Text.text (Copy.noSelection l)

        Just id ->
            Layout.stack [ Layout.gap 4, Layout.padding 3 ]
                (Text.headingAt 2 (Copy.factsHeading l)
                    :: RemoteView.view [ RemoteView.id "dependency-facts", RemoteView.onRetry RetrySelected, RemoteView.settings ctx.settings ]
                        model.facts
                        (\d ->
                            [ Layout.stack [ Layout.gap 2 ]
                                [ Text.headingAt 3 d.row.name
                                , DescriptionList.view [ DescriptionList.settings ctx.settings ]
                                    [ DescriptionList.text (CatalogueCopy.kindColumn l) (CopyAll.kindName l d.row.kind)
                                    , DescriptionList.text (CatalogueCopy.tierColumn l) (CopyAll.tierName l d.row.tier)
                                    , DescriptionList.text (CatalogueCopy.teamColumn l) d.row.team.name
                                    , DescriptionList.html (CatalogueCopy.statusColumn l) (Ui.statusBadge ctx.settings d.row.status)
                                    ]
                                , Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Service (keyOf id)))) (Copy.openService l)
                                ]
                            ]
                        )
                    ++ Text.headingAt 2 (Copy.blastHeading l)
                    :: blastView ctx model.blast
                )


{-| The services that go down with the selected one (a chain of critical dependencies leads to them) apart from those
that only lose a part of what they do.
-}
blastView : Context -> Remote (List BlastItem) -> List (Html Msg)
blastView ctx blast =
    let
        l =
            Settings.locale ctx.settings

        list id label items =
            [ Text.headingAt 3 label
            , ListItem.viewRemote [ ListItem.ariaLabel label, ListItem.listId id, ListItem.settings ctx.settings ]
                (Remote.Loaded (List.map (blastRow ctx) items))
            ]
    in
    RemoteView.view [ RemoteView.id "dependency-blast", RemoteView.onRetry RetrySelected, RemoteView.settings ctx.settings ]
        blast
        (\items ->
            let
                ( fails, loses ) =
                    List.partition .critical items
            in
            if List.isEmpty items then
                [ Text.muted (Copy.blastEmpty l) ]

            else
                (if List.isEmpty fails then
                    [ Text.muted (Copy.blastFailsNone l) ]

                 else
                    list "dependency-fails" (Copy.blastFails l (List.length fails)) fails
                )
                    ++ (if List.isEmpty loses then
                            []

                        else
                            list "dependency-loses" (Copy.blastLoses l (List.length loses)) loses
                       )
        )


blastRow : Context -> BlastItem -> ( String, Html Msg )
blastRow ctx item =
    let
        l =
            Settings.locale ctx.settings
    in
    ( item.key
    , ListItem.view
        [ ListItem.meta (Copy.hopsLabel l item.hops)
        , ListItem.href (Route.href (Route.Service item.key))
        , ListItem.trailing [ Ui.statusBadge ctx.settings item.status ]
        ]
        item.name
    )
