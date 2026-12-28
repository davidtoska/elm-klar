module StatusDraft exposing (Draft, Part, add, encode, fromPage, groups, idsAfterSave, idsOf, moveGroup, nameTaken, preview, remove, reorderGroup, setPart, titleFits)

{-| The status page as the editor holds it (screen 25): pure functions over the title, the intro and the
components in their order. A component has a key of the editor's own; the server's id lives in a table beside the
draft (`Ids`), so an undo that goes back past a save still sends the right id, or none.
-}

import Api.Status as Status exposing (Page)
import Dict exposing (Dict)
import Json.Encode as E


type alias Part =
    { key : String, group : String, name : String, description : String, services : List String }


type alias Draft =
    { title : String, intro : String, parts : List Part }


type alias Ids =
    Dict String Int


fromPage : Page -> Draft
fromPage page =
    { title = page.title
    , intro = page.intro
    , parts = List.map (\c -> { key = String.fromInt c.id, group = c.group, name = c.name, description = c.description, services = c.services }) page.components
    }


idsOf : Page -> Ids
idsOf page =
    Dict.fromList (List.map (\c -> ( String.fromInt c.id, c.id )) page.components)


{-| The server answers the components in the order that was sent.
-}
idsAfterSave : Draft -> Page -> Ids
idsAfterSave draft page =
    Dict.fromList (List.map2 (\p c -> ( p.key, c.id )) draft.parts page.components)


{-| The components by group, in the order the public page draws them: a group stands where its first component does.
-}
groups : Draft -> List ( String, List Part )
groups draft =
    let
        names =
            List.foldl
                (\p seen ->
                    if List.member p.group seen then
                        seen

                    else
                        p.group :: seen
                )
                []
                draft.parts
                |> List.reverse
    in
    List.map (\name -> ( name, List.filter (\p -> p.group == name) draft.parts )) names


fromGroups : List ( String, List Part ) -> Draft -> Draft
fromGroups list draft =
    { draft | parts = List.concatMap Tuple.second list }


reorderGroup : String -> (List Part -> List Part) -> Draft -> Draft
reorderGroup name change draft =
    fromGroups
        (List.map
            (\( g, parts ) ->
                if g == name then
                    ( g, change parts )

                else
                    ( g, parts )
            )
            (groups draft)
        )
        draft


{-| Moves a group one place, up (-1) or down (1). At the end of the list nothing moves.
-}
moveGroup : Int -> String -> Draft -> Draft
moveGroup step name draft =
    let
        list =
            groups draft

        from =
            List.indexedMap Tuple.pair list |> List.filter (\( _, ( g, _ ) ) -> g == name) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 0

        to =
            from + step
    in
    if to < 0 || to >= List.length list then
        draft

    else
        List.indexedMap
            (\i entry ->
                ( if i == from then
                    toFloat to + (toFloat step / 2)

                  else
                    toFloat i
                , entry
                )
            )
            list
            |> List.sortBy Tuple.first
            |> List.map Tuple.second
            |> (\sorted -> fromGroups sorted draft)


{-| Changes the component with the same key, or adds it. One whose group changed goes to the end of the new group.
-}
setPart : Part -> Draft -> Draft
setPart part draft =
    case List.filter (\p -> p.key == part.key) draft.parts of
        old :: _ ->
            if old.group == part.group then
                { draft
                    | parts =
                        List.map
                            (\p ->
                                if p.key == part.key then
                                    part

                                else
                                    p
                            )
                            draft.parts
                }

            else
                add part (remove part.key draft)

        [] ->
            add part draft


add : Part -> Draft -> Draft
add part draft =
    let
        next =
            { draft | parts = draft.parts ++ [ part ] }
    in
    fromGroups (groups next) next


remove : String -> Draft -> Draft
remove key draft =
    { draft | parts = List.filter (\p -> p.key /= key) draft.parts }


nameTaken : String -> String -> Draft -> Bool
nameTaken key name draft =
    let
        plain =
            String.trim >> String.toLower
    in
    List.any (\p -> p.key /= key && plain p.name == plain name) draft.parts


encode : Ids -> Int -> Draft -> E.Value
encode ids version draft =
    E.object
        [ ( "version", E.int version )
        , ( "title", E.string draft.title )
        , ( "intro", E.string draft.intro )
        , ( "components"
          , E.list
                (\p ->
                    E.object
                        [ ( "id", Dict.get p.key ids |> Maybe.map E.int |> Maybe.withDefault E.null )
                        , ( "group", E.string p.group )
                        , ( "name", E.string p.name )
                        , ( "description", E.string p.description )
                        , ( "services", E.list E.string p.services )
                        ]
                )
                draft.parts
          )
        ]


{-| The public page as it will look after a save: the draft's words and order with the live states of the page.
-}
preview : Ids -> Page -> Draft -> Page
preview ids page draft =
    let
        live =
            Dict.fromList (List.map (\c -> ( c.id, c )) page.components)

        blankDays =
            List.head page.components |> Maybe.map (.days >> List.map (always 0)) |> Maybe.withDefault []

        component p =
            case Dict.get p.key ids |> Maybe.andThen (\id -> Dict.get id live) of
                Just c ->
                    { c | group = p.group, name = p.name, description = p.description }

                Nothing ->
                    Status.Component 0 p.group p.name p.description "operational" 100 blankDays p.services
    in
    { page | title = draft.title, intro = draft.intro, components = List.map component draft.parts }


{-| The server takes a title of 3 to 80 characters.
-}
titleFits : Draft -> Bool
titleFits draft =
    let
        size =
            String.length (String.trim draft.title)
    in
    size >= 3 && size <= 80
