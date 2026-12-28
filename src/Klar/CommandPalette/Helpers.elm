module Klar.CommandPalette.Helpers exposing (..)

{-| The pure helpers of a `Klar.CommandPalette`: matching, ranking, grouping and
the placement of the rows. Not exposed.
-}

import Dict
import Klar.CommandPalette.Text as Text
import Klar.CommandPalette.Types exposing (..)
import Klar.Internal.Freshness as Freshness
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Search as Search



-- LAYOUT (heights in px; they must match overlay.css)


resultsPadding : Int
resultsPadding =
    4


headingHeight : Int
headingHeight =
    28


itemHeight : Int
itemHeight =
    36


noticeHeight : Int
noticeHeight =
    40


{-| What is left of the normalized query after the command, when the query starts
with the command followed by a space or nothing.
-}
commandRest : String -> String -> Maybe String
commandRest normalizedQuery command =
    let
        start =
            String.trim (Search.normalize command)
    in
    if start == "" then
        Nothing

    else if normalizedQuery == start then
        Just ""

    else if String.startsWith (start ++ " ") normalizedQuery then
        Just (String.dropLeft (String.length start) normalizedQuery)

    else
        Nothing


isEnabled : ItemData msg -> Bool
isEnabled data =
    data.disabled == Nothing


{-| The groups to show for this query: static sections filtered and ranked,
remote sections as the application gave them. `settled` is false while the
typing has not paused yet: the remote sections still show the answer to the
last query, so they are drawn busy.
-}
buildBlocks : Config msg -> String -> Bool -> List (Block msg)
buildBlocks config text settled =
    let
        words =
            String.trim text

        language =
            Text.texts config.locale

        recentBlock =
            if words == "" && not (List.isEmpty config.recent) then
                [ { key = "recent", title = language.recent, busy = False, old = Nothing, body = keyedBody "recent" config.recent } ]

            else
                []

        blockFor index found =
            let
                key =
                    "s" ++ String.fromInt index

                block title body =
                    { key = key, title = title, busy = False, old = Nothing, body = body }
            in
            case found of
                StaticSection title items ->
                    let
                        matching =
                            rankItems words items
                    in
                    if List.isEmpty matching then
                        []

                    else
                        [ block title (keyedBody key matching) ]

                RemoteSection data ->
                    let
                        ( current, freshness ) =
                            Freshness.settle data.remote

                        loadingRows =
                            [ LoadingBody, LoadingBody, LoadingBody ]

                        -- refreshed, or with "Old data" after a failed refresh
                        withFreshness body =
                            { key = key
                            , title = data.title
                            , busy = Freshness.busy freshness || not settled
                            , old =
                                case freshness of
                                    Freshness.Stale old ->
                                        Just (Freshness.text config.locale config.settings old.at)

                                    _ ->
                                        Nothing
                            , body = body
                            }
                    in
                    case current of
                        NotAsked ->
                            if words == "" || settled then
                                -- Nothing was asked for this query: the
                                -- application found it too short, or it is a
                                -- command still waiting for its argument.
                                []

                            else
                                -- the typing has not paused yet: the request is
                                -- about to start
                                [ block data.title loadingRows ]

                        Loading ->
                            [ block data.title loadingRows ]

                        Failed problem ->
                            [ block data.title [ FailureBody problem (Remote.title config.locale problem) data.onRetry ] ]

                        Loaded [] ->
                            [ withFreshness [ EmptyBody (Maybe.withDefault (Maybe.withDefault language.noResults config.emptyText) data.emptyText) ] ]

                        Loaded items ->
                            [ withFreshness (keyedBody key items) ]

                        -- `settle` has turned a `Kept` into `Loaded`
                        Kept _ ->
                            []
    in
    recentBlock ++ List.concat (List.indexedMap blockFor config.sections)


{-| Give every item a key that is unique within the palette, also when labels
repeat.
-}
keyedBody : String -> List (ItemData msg) -> List (Body msg)
keyedBody sectionKey items =
    items
        |> List.foldl
            (\data ( seen, collected ) ->
                let
                    base =
                        Maybe.withDefault data.label data.id

                    times =
                        Dict.get base seen |> Maybe.withDefault 0
                in
                ( Dict.insert base (times + 1) seen
                , EntryBody data (sectionKey ++ "|" ++ base ++ "|" ++ String.fromInt times) :: collected
                )
            )
            ( Dict.empty, [] )
        |> Tuple.second
        |> List.reverse


rankItems : String -> List (ItemData msg) -> List (ItemData msg)
rankItems words items =
    if words == "" then
        items

    else
        items
            |> List.filterMap (\entry -> Maybe.map (\points -> ( points, entry )) (scoreItem words entry))
            |> List.sortBy Tuple.first
            |> List.map Tuple.second


scoreItem : String -> ItemData msg -> Maybe Int
scoreItem words data =
    let
        calledBy =
            List.any (\command -> commandRest (Search.normalize words) command /= Nothing) data.commands

        byLabel =
            Search.score words data.label

        everything =
            String.join " " (data.label :: Maybe.withDefault "" data.description :: data.keywords)

        byAll =
            Search.score words everything |> Maybe.map (\points -> points + 4)
    in
    if calledBy then
        Just 0

    else
        case ( byLabel, byAll ) of
            ( Just a, Just b ) ->
                Just (min a b)

            ( Just a, Nothing ) ->
                Just a

            ( Nothing, other ) ->
                other


{-| Number the entries and compute where each row sits in the scrolling
list, so the keyboard can keep the highlighted entry in view.
-}
place : String -> List (Block msg) -> ( List (PlacedBlock msg), List (Placed msg) )
place paletteId blocks =
    let
        placeBlock block done =
            let
                revealHeading =
                    if done.y <= resultsPadding then
                        0

                    else
                        done.y

                placeRow body cursor =
                    case body of
                        EntryBody entry key ->
                            let
                                placed =
                                    { key = key
                                    , index = cursor.index
                                    , item = entry
                                    , top = cursor.y
                                    , revealTop =
                                        if List.isEmpty cursor.rows then
                                            revealHeading

                                        else
                                            cursor.y
                                    }
                            in
                            { y = cursor.y + itemHeight
                            , index = cursor.index + 1
                            , rows = EntryRow placed :: cursor.rows
                            , entries = placed :: cursor.entries
                            }

                        LoadingBody ->
                            { cursor | y = cursor.y + itemHeight, rows = LoadingRow :: cursor.rows }

                        FailureBody problem title retry ->
                            { cursor | y = cursor.y + noticeHeight, rows = FailureRow problem title retry :: cursor.rows }

                        EmptyBody text ->
                            { cursor | y = cursor.y + noticeHeight, rows = EmptyRow text :: cursor.rows }

                finished =
                    List.foldl placeRow
                        { y = done.y + headingHeight, index = done.index, rows = [], entries = [] }
                        block.body
            in
            { y = finished.y
            , index = finished.index
            , blocks =
                { id = paletteId ++ "-group-" ++ block.key
                , title = block.title
                , busy = block.busy
                , old = block.old
                , rows = List.reverse finished.rows
                }
                    :: done.blocks
            , entries = finished.entries ++ done.entries
            }

        result =
            List.foldl placeBlock { y = resultsPadding, index = 0, blocks = [], entries = [] } blocks
    in
    ( List.reverse result.blocks, List.reverse result.entries )


{-| The highlighted entry, worked out in every view from the entries on the screen
(as cmdk, Linear and VS Code do), so it is right whenever the results change,
also when a remote answer arrives after the palette opened:

  - the entry the user moved to (arrow keys, pointer), while it is still in the
    list and can run, wherever the results around it went;
  - otherwise the first entry that can run: with nothing chosen yet, and when the
    chosen entry is gone from new results.

`Enter` runs it and the search box names it as `aria-activedescendant`. A disabled
entry is never the highlighted one. `Nothing` only while no entry can run.

-}
activeEntry : Maybe String -> List (Placed msg) -> Maybe (Placed msg)
activeEntry chosen entries =
    let
        usable =
            List.filter (\entry -> isEnabled entry.item) entries

        stillThere key =
            List.head (List.filter (\entry -> entry.key == key) usable)
    in
    case Maybe.andThen stillThere chosen of
        Just found ->
            Just found

        Nothing ->
            List.head usable


isEntryRow : PlacedRow msg -> Bool
isEntryRow row =
    case row of
        EntryRow _ ->
            True

        _ ->
            False


{-| Sections with items first, then the ones that only have a notice, so the
list of options is one piece and the placement (the scrolling of the highlight)
follows the order on the page.
-}
entriesFirst : List (Block msg) -> List (Block msg)
entriesFirst blocks =
    let
        hasEntry block =
            List.any
                (\body ->
                    case body of
                        EntryBody _ _ ->
                            True

                        _ ->
                            False
                )
                block.body
    in
    List.filter hasEntry blocks ++ List.filter (not << hasEntry) blocks


isLoadingRow : PlacedRow msg -> Bool
isLoadingRow row =
    case row of
        LoadingRow ->
            True

        _ ->
            False


{-| A failure with a "Try again" button.
-}
isRetryRow : PlacedRow msg -> Bool
isRetryRow row =
    case row of
        FailureRow problem _ (Just _) ->
            Remote.isRetryable problem

        _ ->
            False
