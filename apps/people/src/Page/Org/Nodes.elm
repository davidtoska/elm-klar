module Page.Org.Nodes exposing (NodeId(..), ancestors, departmentNodes, nodeIds, personIds, pickNodes, reportingNodes, topLevel)

{-| The nodes of the organisation tree: departments, and people from the top down
whose reports are loaded when the node opens.
-}

import Api.Employee exposing (Report)
import Api.Org as Org exposing (Dept)
import Dict exposing (Dict)
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Picking as Picking
import Klar.Remote as Remote exposing (Remote)
import Klar.Theme as Theme
import Klar.Tree as Tree


type NodeId
    = Dept Int
    | Person Int


nodeIds : Ids NodeId
nodeIds =
    Ids.make
        { toKey =
            \id ->
                case id of
                    Dept n ->
                        "d" ++ String.fromInt n

                    Person n ->
                        "p" ++ String.fromInt n
        , fromKey =
            \key ->
                case String.uncons key of
                    Just ( 'd', rest ) ->
                        Maybe.map Dept (String.toInt rest)

                    Just ( 'p', rest ) ->
                        Maybe.map Person (String.toInt rest)

                    _ ->
                        Nothing
        }


personIds : List NodeId -> List Int
personIds =
    List.filterMap
        (\id ->
            case id of
                Person n ->
                    Just n

                Dept _ ->
                    Nothing
        )


topLevel : List Dept -> List Int
topLevel depts =
    List.filter (\d -> d.parentId == 0) depts |> List.map .id


ancestors : List Dept -> Int -> List Int
ancestors depts id =
    case List.filter (\d -> d.id == id) depts of
        d :: _ ->
            if d.parentId == 0 then
                []

            else
                ancestors depts d.parentId ++ [ d.parentId ]

        [] ->
            []


departmentNodes : List Dept -> List (Tree.Node NodeId)
departmentNodes depts =
    let
        below parent =
            List.filter (\d -> d.parentId == parent) depts |> List.map build

        build d =
            let
                kids =
                    below d.id

                node =
                    if List.isEmpty kids then
                        Tree.leaf nodeIds (Dept d.id) d.name

                    else
                        Tree.branch nodeIds (Dept d.id) d.name kids
            in
            node
                |> Tree.withIcon Icon.building
                |> Tree.withCount d.people
                |> Tree.withDescription d.headName
                |> Tree.withKeywords [ d.headName ]
    in
    below 0


{-| Everyone below the top person is the sum of what each direct report brings: the
person and everyone below them. Unknown until the reports are loaded.
-}
reportingNodes : (String -> String) -> Dict Int (Remote (List Report)) -> Org.Tree -> List (Tree.Node NodeId)
reportingNodes badge reports tree =
    if tree.rootId == 0 then
        []

    else
        let
            below =
                Dict.get tree.rootId reports
                    |> Maybe.andThen Remote.toMaybe
                    |> Maybe.map (List.foldl (\r n -> n + 1 + r.belowCount) 0)
        in
        [ personNode badge reports tree.rootId tree.rootName tree.rootTitle True below Nothing ]


personNode : (String -> String) -> Dict Int (Remote (List Report)) -> Int -> String -> String -> Bool -> Maybe Int -> Maybe Report -> Tree.Node NodeId
personNode badge reports id name title hasReports below report =
    let
        child r =
            personNode badge reports r.id r.name r.title (r.reportCount > 0) (Just r.belowCount) (Just r)

        base =
            if hasReports then
                Tree.lazy nodeIds
                    (Person id)
                    name
                    (Dict.get id reports
                        |> Maybe.withDefault Remote.NotAsked
                        |> Remote.map (List.map child)
                    )

            else
                Tree.leaf nodeIds (Person id) name

        withBadge =
            case Maybe.map badgeFor report of
                Just (Just ( tone, key )) ->
                    Tree.withBadge tone (badge key)

                _ ->
                    identity
    in
    base
        |> Tree.withIcon Icon.user
        |> Tree.withDescription title
        |> Tree.withKeywords [ title ]
        |> (case below of
                Just n ->
                    if n > 0 then
                        Tree.withCount n

                    else
                        identity

                Nothing ->
                    identity
           )
        |> withBadge


{-| The badge of a person: starting, leaving, and a leaver whose reports get no new manager.
The key is looked up by the caller's `badge` function so the words live in Copy.
-}
badgeFor : Report -> Maybe ( Theme.Tone, String )
badgeFor r =
    if r.noSuccessor then
        Just ( Theme.Danger, "noSuccessor" )

    else
        case r.status of
            "starting" ->
                Just ( Theme.Info, "starting" )

            "leaving" ->
                Just ( Theme.Warning, "leaving" )

            _ ->
                Nothing


pickNodes : List Dept -> List (Picking.Node Int)
pickNodes depts =
    let
        below parent =
            List.filter (\d -> d.parentId == parent) depts |> List.map build

        build d =
            case below d.id of
                [] ->
                    Picking.leaf Ids.int d.id d.name

                kids ->
                    Picking.branch Ids.int d.id d.name kids
    in
    -- A department whose parent is left out (it sits below the one being moved) is left out too.
    below 0
