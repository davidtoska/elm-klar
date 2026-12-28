module Klar.Cascader.ViewPopup exposing (viewLoading, viewPopup)

{-| The open popup: the search box, the columns or the results, and the states.
-}

import Array exposing (Array)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Cascader.Columns as Columns exposing (Cell(..))
import Klar.Cascader.Cursor exposing (cursorAt, listAt)
import Klar.Cascader.Ids exposing (itemDomId, popupId, resultDomId, resultsId, searchId, treeId)
import Klar.Cascader.Types exposing (Action(..), Config, Data, Env, Move(..))
import Klar.Cascader.ViewColumns exposing (actionKey, retryChildren, viewColumns, viewColumnsFooter, viewResults)
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.ChoicePopup as ChoicePopup
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Picking.Index as Index exposing (Index)
import Klar.Picking.Texts as Texts exposing (Texts)
import Klar.Picking.View as View
import Klar.Remote as Remote exposing (Remote(..))


viewPopup : (Action id -> msg) -> Config id msg -> Texts -> Env id -> Data id -> Html msg
viewPopup toMsg config t env data =
    let
        topLevel =
            config.nodes

        loaded =
            case topLevel of
                Loaded _ ->
                    True

                _ ->
                    False

        retry =
            case topLevel of
                Failed problem ->
                    View.retryFor problem config.onRetry

                _ ->
                    Nothing

        searching =
            not (String.isEmpty (String.trim data.query))

        -- old data at the top level: its Try again is the next stop after the
        -- search box, so Tab goes there instead of closing the popup
        staleRetry =
            if loaded then
                View.staleRetry config.freshness config.onRetry

            else
                Nothing

        cache =
            if loaded then
                data.cache

            else
                Nothing

        resultCount =
            cache |> Maybe.map (.results >> Array.length) |> Maybe.withDefault 0

        cursor =
            if searching then
                Nothing

            else
                cursorAt env.canRetry data

        retryRowMsg =
            case ( cursor, cache ) of
                ( Just ( col, i ), Just c ) ->
                    case Array.get i col.cells of
                        Just (FailedCell parent problem) ->
                            retryChildren config c parent problem

                        Just (StaleCell parent stale) ->
                            retryChildren config c parent stale.problem

                        _ ->
                            Nothing

                _ ->
                    Nothing

        cursorId =
            case cursor of
                Just ( col, i ) ->
                    let
                        ( from, to ) =
                            View.renderedRange { visibleRows = config.visibleRows, count = Array.length col.cells } (listAt data col.depth)
                    in
                    if i >= from && i < to then
                        Just (itemDomId data.id col.depth i)

                    else
                        Nothing

                Nothing ->
                    Nothing

        foundId =
            case data.found of
                Just i ->
                    let
                        ( from, to ) =
                            View.renderedRange { visibleRows = config.visibleRows, count = resultCount } data.results
                    in
                    if i >= from && i < to && i < resultCount then
                        Just (resultDomId data.id i)

                    else
                        Nothing

                Nothing ->
                    Nothing

        -- the one live region of the popup: it stays while the body is swapped
        statusText =
            case topLevel of
                Loaded _ ->
                    case cache of
                        Just c ->
                            if Index.size c.index == 0 then
                                t.noOptions

                            else if searching then
                                if resultCount == 0 then
                                    t.noMatches

                                else
                                    t.results resultCount

                            else
                                ""

                        Nothing ->
                            t.loading

                Failed _ ->
                    ""

                _ ->
                    t.loading

        hasRows =
            loaded
                && (if searching then
                        resultCount > 0

                    else
                        cursor /= Nothing
                   )

        keys =
            View.onSearchKeys
                { handled =
                    (if loaded && hasRows then
                        [ View.plain "ArrowDown" (toMsg (Key env Down))
                        , View.plain "ArrowUp" (toMsg (Key env Up))
                        , View.plain "PageDown" (toMsg (Key env PageDown))
                        , View.plain "PageUp" (toMsg (Key env PageUp))
                        , View.whenEmpty "Home" (toMsg (Key env First))
                        , View.plain "Mod+Home" (toMsg (Key env First))
                        , View.whenEmpty "End" (toMsg (Key env Last))
                        , View.plain "Mod+End" (toMsg (Key env Last))
                        , View.plain "Enter"
                            (case retryRowMsg of
                                Just retryMsg ->
                                    retryMsg

                                Nothing ->
                                    toMsg (Key env Enter)
                            )
                        ]
                            ++ (if searching then
                                    []

                                else
                                    [ View.atEnd "ArrowRight" (toMsg (Key env Right))
                                    , View.atStart "ArrowLeft" (toMsg (Key env Left))
                                    ]
                               )

                     else
                        [ View.plain "Enter" (Maybe.withDefault (toMsg NoOp) retry) ]
                    )
                        ++ [ View.plain "Escape" (toMsg Close) ]
                , passive =
                    if View.isJust retry || View.isJust staleRetry || actionKey data config env /= Nothing then
                        [ View.plain "Shift+Tab" (toMsg Dismiss) ]

                    else
                        [ View.plain "Tab" (toMsg Dismiss), View.plain "Shift+Tab" (toMsg Dismiss) ]
                }

        staleNotice =
            View.viewNotice
                { locale = config.locale
                , settings = config.settings
                , onRetry = config.onRetry
                , refocus = toMsg FocusSearch
                , leave =
                    if not searching && actionKey data config env /= Nothing then
                        -- the action in the footer is the next stop
                        Nothing

                    else
                        Just (toMsg Dismiss)
                , noop = toMsg NoOp
                }
                config.freshness

        body =
            case topLevel of
                Loaded _ ->
                    case cache of
                        Just c ->
                            -- the same elements while the data is fresh, refreshed
                            -- or old, around the columns, the results and the empty
                            -- states alike, so that the marker for old data stays
                            -- when nothing matches
                            Html.div
                                [ Internal.cls [ Freshness.className config.freshness ]
                                , Freshness.busyAttr config.freshness
                                ]
                                (staleNotice
                                    :: (if Index.size c.index == 0 then
                                            [ View.viewEmpty Icon.inbox t.noOptions Nothing ]

                                        else if searching then
                                            if resultCount == 0 then
                                                [ View.viewEmpty Icon.search t.noMatches (Just (t.noMatchesFor (String.trim data.query))) ]

                                            else
                                                [ viewResults toMsg config t env data c foundId
                                                , ChoicePopup.viewFooterQuiet (t.results resultCount) []
                                                ]

                                        else
                                            [ viewColumns toMsg config t env data c cursor cursorId
                                            , viewColumnsFooter toMsg config t env data c
                                            ]
                                       )
                                )

                        Nothing ->
                            viewLoading t

                Failed problem ->
                    View.viewFailure
                        { locale = config.locale
                        , onRetry = retry
                        , refocus = toMsg FocusSearch
                        , leave = toMsg Dismiss
                        , noop = toMsg NoOp
                        }
                        problem

                _ ->
                    viewLoading t
    in
    View.viewLayer { id = data.id, close = toMsg Close, dismiss = toMsg Dismiss, lost = toMsg FocusSearch }
        (Html.div
            [ Internal.cls [ "klar-popup", "klar-cascader__popup" ]
            , Attr.id (popupId data.id)
            , Internal.onClickStop (toMsg NoOp)
            , View.holdSearchFocus (toMsg NoOp)
            ]
            [ View.viewSearch
                { id = searchId data.id
                , controls =
                    if hasRows then
                        Just
                            (if searching then
                                resultsId data.id

                             else
                                treeId data.id
                            )

                    else
                        Nothing
                , popup =
                    if searching then
                        "listbox"

                    else
                        "tree"
                , query = data.query
                , placeholder = Maybe.withDefault t.searchPlaceholder config.searchPlaceholder
                , label = t.searchLabel
                , activeDescendant =
                    if hasRows then
                        if searching then
                            foundId

                        else
                            cursorId

                    else
                        Nothing
                , onInput = QueryChanged env >> toMsg
                , onFocus = toMsg (SearchFocused env)
                , keys = keys
                , loading = Remote.isLoading topLevel
                , loadingLabel = t.loading
                , clearLabel = t.clearQuery
                , noop = toMsg NoOp
                }
            , body
            , ChoicePopup.viewStatus statusText
            ]
        )


viewLoading : Texts -> Html msg
viewLoading t =
    Html.div [ Attr.attribute "aria-busy" "true" ]
        [ View.viewSkeleton 5
        , ChoicePopup.viewFooterQuiet t.loading []
        ]
