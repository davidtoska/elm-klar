module Workflow exposing
    ( Event(..)
    , Problem(..)
    , addStatus
    , editMachine
    , problems
    , removeStatus
    , removedInUse
    , setInitial
    , setTarget
    , toMachine
    , unreachable
    , updateStatus
    )

{-| A project's workflow as the machine the issue page draws. Pure: no view, no requests.

In a strict project the events are the transitions out of the current status, named as the
workflow names them ("Start work"). In a free project every other status can be reached, so the
machine offers one "Move to <name>" event per other status (at most 11 arrows, not 132); the
status control is then the main way to move.

-}

import Api exposing (Status, Transition)
import Api.Workflow exposing (Flow)
import Dict exposing (Dict)
import Klar.Locale as Locale exposing (Locale)
import Klar.StateMachine exposing (Machine)
import Set


type Event
    = MoveTo String


toMachine :
    Locale
    -> { mode : String, statuses : List Status, transitions : List Transition, current : String }
    -> Machine String Event
toMachine locale { mode, statuses, transitions, current } =
    let
        states =
            List.map (\s -> { id = s.key, label = s.name, terminal = False }) statuses

        nameOf key =
            List.filter (\s -> s.key == key) statuses |> List.head |> Maybe.map .name |> Maybe.withDefault key

        arrows =
            if mode == "strict" then
                transitions
                    |> List.filter (\t -> t.from == current)
                    |> List.map (\t -> { from = t.from, to = t.to, event = MoveTo t.to, label = t.name })

            else
                statuses
                    |> List.filter (\s -> s.key /= current)
                    |> List.map
                        (\s ->
                            { from = current
                            , to = s.key
                            , event = MoveTo s.key
                            , label = Locale.pick locale { en = "Move to " ++ nameOf s.key, nb = "Flytt til " ++ nameOf s.key }
                            }
                        )
    in
    { states = states, transitions = arrows, current = current }



-- EDITING (screen 18): pure steps on a whole workflow, each one an entry of the editor's History.


{-| What the editor refuses before it asks the server (the server checks the same rules again).
-}
type Problem
    = StatusCount
    | NeedsTodoAndDone
    | OneInitial
    | EmptyName String
    | LimitOnDone String
    | LimitRange String
    | Unreachable String


problems : Flow -> List Problem
problems flow =
    let
        n =
            List.length flow.statuses

        cats =
            List.map .category flow.statuses

        perStatus s =
            List.filterMap identity
                [ if String.trim s.name == "" then
                    Just (EmptyName s.key)

                  else
                    Nothing
                , case s.wipLimit of
                    Just limit ->
                        if s.category == "done" then
                            Just (LimitOnDone s.key)

                        else if limit < 1 || limit > 50 then
                            Just (LimitRange s.key)

                        else
                            Nothing

                    Nothing ->
                        Nothing
                ]
    in
    List.filterMap identity
        [ if n < 2 || n > 12 then
            Just StatusCount

          else
            Nothing
        , if List.member "todo" cats && List.member "done" cats then
            Nothing

          else
            Just NeedsTodoAndDone
        , if List.length (List.filter .initial flow.statuses) == 1 then
            Nothing

          else
            Just OneInitial
        ]
        ++ List.concatMap perStatus flow.statuses
        ++ List.map Unreachable (unreachable flow)


{-| The statuses a strict workflow cannot reach from its initial status. A free one reaches all.
-}
unreachable : Flow -> List String
unreachable flow =
    if flow.mode /= "strict" then
        []

    else
        case List.filter .initial flow.statuses |> List.head of
            Nothing ->
                []

            Just start ->
                let
                    walk seen queue =
                        case queue of
                            [] ->
                                seen

                            k :: rest ->
                                let
                                    new =
                                        flow.transitions
                                            |> List.filter (\t -> t.from == k && not (Set.member t.to seen))
                                            |> List.map .to
                                in
                                walk (List.foldl Set.insert seen new) (rest ++ new)

                    reached =
                        walk (Set.singleton start.key) [ start.key ]
                in
                flow.statuses |> List.map .key |> List.filter (\k -> not (Set.member k reached))


{-| A new status in progress at the end, with a key no other status has.
-}
addStatus : String -> Flow -> ( Flow, String )
addStatus name flow =
    let
        taken =
            List.map .key flow.statuses

        key =
            List.range 1 99
                |> List.map (\i -> "status_" ++ String.fromInt i)
                |> List.filter (\k -> not (List.member k taken))
                |> List.head
                |> Maybe.withDefault "status_x"
    in
    ( { flow | statuses = flow.statuses ++ [ { key = key, name = name, category = "doing", wipLimit = Nothing, resolution = "", initial = False } ] }
    , key
    )


{-| Removes a status and every transition to or from it; the first left becomes initial when it was.
-}
removeStatus : String -> Flow -> Flow
removeStatus key flow =
    let
        left =
            List.filter (\s -> s.key /= key) flow.statuses

        fixed =
            if List.any .initial left then
                left

            else
                List.indexedMap (\i s -> { s | initial = i == 0 }) left
    in
    { flow | statuses = fixed, transitions = List.filter (\t -> t.from /= key && t.to /= key) flow.transitions }


updateStatus : String -> (Api.Workflow.Status -> Api.Workflow.Status) -> Flow -> Flow
updateStatus key change flow =
    { flow
        | statuses =
            List.map
                (\s ->
                    if s.key == key then
                        let
                            next =
                                change s
                        in
                        if next.category == "done" then
                            { next | wipLimit = Nothing }

                        else
                            next

                    else
                        s
                )
                flow.statuses
    }


setInitial : String -> Flow -> Flow
setInitial key flow =
    { flow | statuses = List.map (\s -> { s | initial = s.key == key }) flow.statuses }


{-| Adds, renames or removes the transition from one status to another: `Nothing` removes it.
-}
setTarget : String -> String -> Maybe String -> Flow -> Flow
setTarget from to name flow =
    let
        others =
            List.filter (\t -> not (t.from == from && t.to == to)) flow.transitions

        exists =
            List.any (\t -> t.from == from && t.to == to) flow.transitions
    in
    case name of
        Nothing ->
            { flow | transitions = others }

        Just n ->
            if exists then
                { flow
                    | transitions =
                        List.map
                            (\t ->
                                if t.from == from && t.to == to then
                                    { t | name = n }

                                else
                                    t
                            )
                            flow.transitions
                }

            else
                { flow | transitions = flow.transitions ++ [ { from = from, to = to, name = n } ] }


{-| The statuses the saved workflow has, this one no longer has, and that hold issues.
-}
removedInUse : Dict String Int -> Flow -> Flow -> List ( String, Int )
removedInUse counts saved flow =
    let
        kept =
            List.map .key flow.statuses
    in
    saved.statuses
        |> List.filter (\s -> not (List.member s.key kept))
        |> List.filterMap
            (\s ->
                case Dict.get s.key counts of
                    Just n ->
                        if n > 0 then
                            Just ( s.key, n )

                        else
                            Nothing

                    Nothing ->
                        Nothing
            )


{-| The editor's live diagram: every transition of the workflow, the initial status current.
-}
editMachine : Locale -> Flow -> Machine String Event
editMachine locale flow =
    let
        current =
            List.filter .initial flow.statuses |> List.head |> Maybe.map .key |> Maybe.withDefault ""

        base =
            toMachine locale
                { mode = flow.mode
                , statuses = List.map (\s -> { key = s.key, name = s.name, category = s.category }) flow.statuses
                , transitions = flow.transitions
                , current = current
                }
    in
    if flow.mode == "strict" then
        { base | transitions = List.map (\t -> { from = t.from, to = t.to, event = MoveTo t.to, label = t.name }) flow.transitions }

    else
        base
