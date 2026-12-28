module Klar.TreeSelect.ViewPopup exposing (viewPopup)

{-| The open popup: the search box, the tree, the states and the footer.
-}

import Array
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Field.Config as FieldConfig
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.ChoicePopup as ChoicePopup
import Klar.Internal.Freshness as Freshness
import Klar.Picking.Index as Index exposing (Row(..))
import Klar.Picking.Texts exposing (Texts)
import Klar.Picking.View as View
import Klar.Remote as Remote exposing (Remote(..))
import Klar.TreeSelect.Config exposing (Config)
import Klar.TreeSelect.Highlight as Highlight
import Klar.TreeSelect.Types exposing (Action(..), Cache, Data, Env, Move(..), popupId, rowDomId, searchId, treeId)
import Klar.TreeSelect.ViewRows as ViewRows
import Klar.VirtualList as VirtualList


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

        -- old data at the top level: its Try again is the next stop after the
        -- search box, so Tab goes there instead of closing the popup
        staleRetry =
            if loaded then
                View.staleRetry config.freshness config.onRetry

            else
                Nothing

        content =
            case ( data.cache, loaded ) of
                ( Just cache, True ) ->
                    Just cache

                _ ->
                    Nothing

        rowCount =
            content |> Maybe.map (.rows >> .rows >> Array.length) |> Maybe.withDefault 0

        highlighted =
            if loaded then
                Highlight.highlightIndex env.canRetry data

            else
                Nothing

        inRange i =
            let
                ( from, to ) =
                    View.renderedRange { visibleRows = config.visibleRows, count = rowCount } data.list
            in
            i >= from && i < to

        highlightedRow =
            case ( content, highlighted ) of
                ( Just cache, Just i ) ->
                    Index.rowAt i cache.rows |> Maybe.map (Tuple.pair i)

                _ ->
                    Nothing

        retryRowMsg =
            case ( highlightedRow, content ) of
                ( Just ( _, FailedRow r ), Just cache ) ->
                    ViewRows.retryChildren config cache r.parent r.problem

                ( Just ( _, StaleRow r ), Just cache ) ->
                    ViewRows.retryChildren config cache r.parent r.stale.problem

                _ ->
                    Nothing

        emptyQuery =
            data.query == ""

        keys =
            View.onSearchKeys
                { handled =
                    (if loaded && highlighted /= Nothing then
                        [ View.plain "ArrowDown" (toMsg (Key env Down))
                        , View.plain "ArrowUp" (toMsg (Key env Up))
                        , View.plain "PageDown" (toMsg (Key env PageDown))
                        , View.plain "PageUp" (toMsg (Key env PageUp))
                        , View.whenEmpty "Home" (toMsg (Key env First))
                        , View.plain "Mod+Home" (toMsg (Key env First))
                        , View.whenEmpty "End" (toMsg (Key env Last))
                        , View.plain "Mod+End" (toMsg (Key env Last))
                        , View.atEnd "ArrowRight" (toMsg (Key env Right))
                        , View.atStart "ArrowLeft" (toMsg (Key env Left))
                        , View.whenEmpty " " (toMsg (Key env Space))
                        , View.whenEmpty "*" (toMsg (Key env Star))
                        , View.plain "Enter"
                            (case retryRowMsg of
                                Just retryMsg ->
                                    retryMsg

                                Nothing ->
                                    toMsg (Key env Enter)
                            )
                        ]

                     else
                        [ View.plain "Enter" (Maybe.withDefault (toMsg NoOp) retry) ]
                    )
                        ++ [ View.plain "Escape" (toMsg Close) ]
                        ++ (if data.multiple && emptyQuery && not (Dict.isEmpty data.chosen) then
                                [ View.whenEmptyFresh "Backspace" (toMsg RemoveLast) ]

                            else
                                []
                           )
                , passive =
                    if View.isJust retry || View.isJust staleRetry then
                        [ View.plain "Shift+Tab" (toMsg Dismiss) ]

                    else if data.multiple && not (Dict.isEmpty data.chosen) && loaded then
                        [ View.plain "Shift+Tab" (toMsg Dismiss) ]

                    else
                        [ View.plain "Tab" (toMsg Dismiss), View.plain "Shift+Tab" (toMsg Dismiss) ]
                }

        body =
            case topLevel of
                Loaded _ ->
                    case content of
                        Just cache ->
                            -- the same elements while the tree is fresh, refreshed
                            -- or old, around the rows and the empty states alike,
                            -- so that nothing moves under the user and the marker
                            -- for old data stays when nothing matches
                            Html.div
                                [ Internal.cls [ Freshness.className config.freshness ]
                                , Freshness.busyAttr config.freshness
                                ]
                                [ View.viewNotice
                                    { locale = config.locale
                                    , settings = config.settings
                                    , onRetry = config.onRetry
                                    , refocus = toMsg FocusSearch
                                    , leave =
                                        if data.multiple && not (Dict.isEmpty data.chosen) && cache.rows.shown > 0 then
                                            -- Clear all in the footer is the next stop
                                            Nothing

                                        else
                                            Just (toMsg Dismiss)
                                    , noop = toMsg NoOp
                                    }
                                    config.freshness
                                , if cache.rows.shown == 0 then
                                    if Index.size cache.index == 0 then
                                        View.viewEmpty Icon.inbox t.noOptions Nothing

                                    else
                                        View.viewEmpty Icon.search t.noMatches (Just (t.noMatchesFor (String.trim data.query)))

                                  else
                                    viewTree toMsg config t env data cache highlighted
                                , if cache.rows.shown == 0 then
                                    Html.text ""

                                  else
                                    viewFooter toMsg t data cache
                                ]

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

        hasRows =
            loaded && rowCount > 0

        statusText =
            case topLevel of
                Loaded _ ->
                    case content of
                        Just cache ->
                            if cache.rows.shown > 0 then
                                footerStatus t data cache

                            else if Index.size cache.index == 0 then
                                t.noOptions

                            else
                                t.noMatches

                        Nothing ->
                            t.loading

                Failed _ ->
                    ""

                _ ->
                    t.loading
    in
    View.viewLayer { id = data.id, close = toMsg Close, dismiss = toMsg Dismiss, lost = toMsg FocusSearch }
        (Html.div
            [ Internal.cls [ "klar-popup", "klar-select__popup", "klar-tree-select__popup" ]
            , Attr.id (popupId data.id)
            , Internal.onClickStop (toMsg NoOp)
            , View.holdSearchFocus (toMsg NoOp)
            ]
            [ View.viewSearch
                { id = searchId data.id
                , controls =
                    if hasRows then
                        Just (treeId data.id)

                    else
                        Nothing
                , popup = "tree"
                , query = data.query
                , placeholder = Maybe.withDefault t.searchPlaceholder config.searchPlaceholder
                , label = t.searchLabel
                , activeDescendant =
                    case highlighted of
                        Just i ->
                            if hasRows && inRange i then
                                Just (rowDomId data.id i)

                            else
                                Nothing

                        Nothing ->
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


footerStatus : Texts -> Data id -> Cache id -> String
footerStatus t data cache =
    let
        rows =
            cache.rows

        base =
            if rows.filtering then
                t.matches rows.matchCount rows.total

            else
                t.options rows.total
    in
    if data.multiple then
        base ++ " · " ++ t.selected (Dict.size data.chosen)

    else
        base


viewFooter : (Action id -> msg) -> Texts -> Data id -> Cache id -> Html msg
viewFooter toMsg t data cache =
    let
        count =
            Dict.size data.chosen

        actions =
            if data.multiple then
                [ Button.view
                    [ Button.small
                    , Button.ghost
                    , Button.disabled (count == 0)
                    , Button.onClick (toMsg Clear)
                    , Button.htmlAttrs
                        (Internal.onMouseDownPrevent (toMsg NoOp)
                            :: (if count > 0 then
                                    [ View.onKeydown { handled = [], passive = [ ( "Tab", toMsg Dismiss ) ] } ]

                                else
                                    []
                               )
                        )
                    ]
                    t.clearAll
                ]

            else
                []
    in
    ChoicePopup.viewFooterQuiet (footerStatus t data cache) actions


viewTree : (Action id -> msg) -> Config id msg -> Texts -> Env id -> Data id -> Cache id -> Maybe Int -> Html msg
viewTree toMsg config t env data cache highlighted =
    let
        rowConfig =
            { toMsg = toMsg
            , config = config
            , t = t
            , env = env
            , data = data
            , cache = cache
            , highlighted = highlighted
            }

        listAttributes =
            [ VirtualList.rowHeight View.rowHeight
            , VirtualList.overscan View.overscan
            , VirtualList.height (config.visibleRows * View.rowHeight)
            , VirtualList.htmlAttrs
                [ Internal.cls [ "klar-select__list", "klar-tree-select__tree" ]
                , Attr.attribute "role" "tree"
                , Internal.attrIf data.multiple (Attr.attribute "aria-multiselectable" "true")
                , Internal.attrMaybe (Attr.attribute "aria-label") (FieldConfig.label config.field)

                -- dragging the scrollbar must not take focus from the search box
                , Internal.onMouseDownPrevent (toMsg NoOp)
                ]
            ]
    in
    VirtualList.view (ListMsg >> toMsg)
        listAttributes
        { items = cache.rows.rows, viewRow = ViewRows.viewRow rowConfig }
        data.list
