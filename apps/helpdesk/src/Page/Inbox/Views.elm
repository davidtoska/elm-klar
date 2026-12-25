module Page.Inbox.Views exposing (countOf, keys, pins)

{-| The views of the inbox as tabs: the built-in ones, the saved views the reader pinned, and
how many tickets each has.
-}

import Api.Inbox as Inbox
import Dict exposing (Dict)
import Route.Inbox


type alias Views a =
    { a | view : String, counts : Dict String Int, saved : List Inbox.Saved }


{-| The saved views I pinned, with their counts, for the tabs and the navigation.
-}
pins : Views a -> List { key : String, name : String, count : Int }
pins state =
    state.saved
        |> List.filter .pinned
        |> List.map (\v -> { key = v.key, name = v.name, count = countOf v.key state })


countOf : String -> Views a -> Int
countOf key state =
    Dict.get ("inbox." ++ key) state.counts |> Maybe.withDefault 0


{-| The keys of the tabs: the built-in views, the pinned ones, and an open view that is
neither (a link to a view that is not pinned).
-}
keys : Views a -> List String
keys state =
    let
        fixed =
            Route.Inbox.views ++ List.map .key (pins state)
    in
    if List.member state.view fixed then
        fixed

    else
        fixed ++ [ state.view ]
