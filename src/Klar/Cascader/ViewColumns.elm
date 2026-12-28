module Klar.Cascader.ViewColumns exposing (RowConfig, actionKey, retryChildren, viewCell, viewColumns, viewColumnsFooter, viewItem, viewResults, viewStaleCell)

{-| The columns of the popup, their rows and the results of a search.
-}

import Array exposing (Array)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Json.Decode as Decode
import Klar.Button as Button
import Klar.Cascader.Columns as Columns exposing (Cell(..), Column)
import Klar.Cascader.Cursor exposing (listAt)
import Klar.Cascader.Ids exposing (groupId, itemDomId, resultDomId, treeId)
import Klar.Cascader.Layout exposing (columnKey)
import Klar.Cascader.Types exposing (Action(..), Cache, Config, Data, Env, Move(..))
import Klar.Field.Config as FieldConfig
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Picking as Picking
import Klar.Picking.Index as Index exposing (Index, Kids(..))
import Klar.Picking.Texts as Texts exposing (Texts)
import Klar.Picking.View as View
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Search as Search
import Klar.Spinner as Spinner
import Klar.VirtualList as VirtualList
import Set exposing (Set)


{-| The node under the columns that a button can choose, when any node may be
chosen: the last open branch.
-}
actionKey : Data id -> Config id msg -> Env id -> Maybe String
actionKey data _ env =
    if env.anyNode then
        case ( List.reverse data.trail |> List.head, data.cache ) of
            ( Just key, Just cache ) ->
                case Index.get key cache.index of
                    Just entry ->
                        if Columns.choosable True entry then
                            Just key

                        else
                            Nothing

                    Nothing ->
                        Nothing

            _ ->
                Nothing

    else
        Nothing


viewColumnsFooter : (Action id -> msg) -> Config id msg -> Texts -> Env id -> Data id -> Cache id -> Html msg
viewColumnsFooter toMsg config t env data cache =
    let
        pathText =
            case List.reverse data.trail |> List.head of
                Just key ->
                    String.join config.separator (Index.labelPath key cache.index)

                Nothing ->
                    ""
    in
    Html.div [ Internal.cls [ "klar-select__footer" ] ]
        [ Html.span [ Internal.cls [ "klar-select__status", "klar-tabular", "klar-truncate" ] ] [ Html.text pathText ]
        , case actionKey data config env of
            Just key ->
                Html.div [ Internal.cls [ "klar-select__actions" ] ]
                    [ Button.view
                        [ Button.small
                        , Button.ghost
                        , Button.onClick (toMsg (Choose env key))
                        , Button.htmlAttrs
                            [ Internal.onMouseDownPrevent (toMsg NoOp)
                            , View.onKeydown { handled = [], passive = [ ( "Tab", toMsg Dismiss ) ] }
                            ]
                        ]
                        (t.choose (Index.get key cache.index |> Maybe.map .label |> Maybe.withDefault ""))
                    ]

            Nothing ->
                Html.text ""
        ]


viewColumns : (Action id -> msg) -> Config id msg -> Texts -> Env id -> Data id -> Cache id -> Maybe ( Column, Int ) -> Maybe String -> Html msg
viewColumns toMsg config t env data cache cursor _ =
    let
        cursorHere =
            Maybe.map (\( col, i ) -> ( col.depth, i )) cursor

        valueKeys =
            Set.fromList (List.map .key data.path)

        chosenKey =
            List.reverse data.path |> List.head |> Maybe.map .key

        rc =
            { toMsg = toMsg
            , config = config
            , t = t
            , env = env
            , data = data
            , cache = cache
            , cursor = cursorHere
            , valueKeys = valueKeys
            , chosenKey = chosenKey
            }

        columnView col =
            ( columnKey col
            , Html.div
                [ Internal.cls [ "klar-cascader__column" ]
                , Attr.attribute "role" "presentation"
                ]
                [ VirtualList.view (ColumnList col.depth >> toMsg)
                    [ VirtualList.rowHeight View.rowHeight
                    , VirtualList.overscan View.overscan
                    , VirtualList.height (config.visibleRows * View.rowHeight)
                    , VirtualList.htmlAttrs
                        [ Internal.cls [ "klar-select__list" ]

                        -- the nodes of a column after the first are the group of
                        -- the open branch before it, which owns them (aria-owns), so
                        -- that a screen reader hears the hierarchy and not the columns
                        , if col.depth == 0 then
                            Attr.attribute "role" "presentation"

                          else
                            Attr.attribute "role" "group"
                        , Internal.attrIf (col.depth > 0) (Internal.idAttr (groupId data.id col.depth))
                        , Internal.onMouseDownPrevent (toMsg NoOp)
                        ]
                    ]
                    { items = col.cells, viewRow = viewCell rc col }
                    (listAt data col.depth)
                ]
            )
    in
    Keyed.node "div"
        [ Internal.cls [ "klar-cascader__columns" ]
        , Attr.id (treeId data.id)
        , Attr.attribute "role" "tree"
        , Internal.attrMaybe (Attr.attribute "aria-label") (FieldConfig.label config.field)
        ]
        (List.map columnView cache.columns)


type alias RowConfig id msg =
    { toMsg : Action id -> msg
    , config : Config id msg
    , t : Texts
    , env : Env id
    , data : Data id
    , cache : Cache id
    , cursor : Maybe ( Int, Int )
    , valueKeys : Set String
    , chosenKey : Maybe String
    }


viewCell : RowConfig id msg -> Column -> Int -> Cell -> Html msg
viewCell rc col index cell =
    case cell of
        ItemCell key posInSet setSize ->
            case Index.get key rc.cache.index of
                Just entry ->
                    viewItem rc col index entry posInSet setSize

                Nothing ->
                    Html.text ""

        PendingCell _ ->
            Html.div
                [ Internal.cls [ "klar-select__option", "klar-cascader__item", "klar-cascader__item--status" ]
                , Attr.id (itemDomId rc.data.id col.depth index)
                , Attr.attribute "role" "treeitem"
                , Attr.attribute "aria-level" (String.fromInt (col.depth + 1))
                , Attr.attribute "aria-disabled" "true"
                , Attr.attribute "aria-busy" "true"
                ]
                [ Spinner.view []
                , Html.span [ Internal.cls [ "klar-tree-select__status-text" ] ] [ Html.text rc.t.loadingChildren ]
                ]

        StaleCell parent stale ->
            viewStaleCell rc col index parent stale

        FailedCell parent problem ->
            let
                retryMsg =
                    retryChildren rc.config rc.cache parent problem

                isCursor =
                    rc.cursor == Just ( col.depth, index )
            in
            Html.div
                [ Internal.cls
                    [ "klar-select__option"
                    , "klar-cascader__item"
                    , "klar-cascader__item--status"
                    , if isCursor then
                        "klar-select__option--highlighted"

                      else
                        ""
                    ]
                , Attr.id (itemDomId rc.data.id col.depth index)
                , Attr.attribute "role" "treeitem"
                , Attr.attribute "aria-level" (String.fromInt (col.depth + 1))
                , Internal.attrIf (retryMsg == Nothing) (Attr.attribute "aria-disabled" "true")
                , Internal.onMouseDownPrevent (rc.toMsg NoOp)
                ]
                [ Html.span [ Internal.cls [ "klar-tree-select__status-text", "klar-tree-select__status-text--error" ] ] [ Html.text rc.t.couldNotLoadChildren ]
                , case retryMsg of
                    Just msg ->
                        Button.view
                            [ Button.small
                            , Button.ghost
                            , Button.onClick msg
                            , Button.htmlAttrs [ Attr.tabindex -1, Internal.onMouseDownPrevent (rc.toMsg NoOp) ]
                            ]
                            rc.t.tryAgain

                    Nothing ->
                        Html.text ""
                ]


{-| The message that loads the children of a branch again, when the application
gave `onRetryChildren` and the problem is worth retrying.
-}
retryChildren : Config id msg -> Cache id -> String -> Remote.Problem -> Maybe msg
retryChildren config cache parent problem =
    case ( config.onRetryChildren, Index.get parent cache.index ) of
        ( Just toRetry, Just entry ) ->
            if Remote.isRetryable problem then
                Just (toRetry (Picking.id entry.node))

            else
                Nothing

        _ ->
            Nothing


{-| "Old data from 14:05" at the top of a column whose nodes stay on screen after
a refresh of them failed, with "Try again" (Enter while the cursor is on it).
-}
viewStaleCell : RowConfig id msg -> Column -> Int -> String -> Index.Stale -> Html msg
viewStaleCell rc col index parent stale =
    let
        retryMsg =
            retryChildren rc.config rc.cache parent stale.problem

        isCursor =
            rc.cursor == Just ( col.depth, index )
    in
    Html.div
        [ Internal.cls
            [ "klar-select__option"
            , "klar-cascader__item"
            , "klar-cascader__item--status"
            , "klar-cascader__item--stale"
            , if isCursor then
                "klar-select__option--highlighted"

              else
                ""
            ]
        , Attr.id (itemDomId rc.data.id col.depth index)
        , Attr.attribute "role" "treeitem"
        , Attr.attribute "aria-level" (String.fromInt (col.depth + 1))
        , Attr.title (String.trim (Remote.title rc.config.locale stale.problem))
        , Internal.attrIf (not (View.isJust retryMsg)) (Attr.attribute "aria-disabled" "true")
        , Internal.attrIf stale.refreshing (Attr.attribute "aria-busy" "true")
        , Internal.onMouseDownPrevent (rc.toMsg NoOp)
        ]
        [ Html.span [ Internal.cls [ "klar-tree-select__stale-icon" ], Attr.attribute "aria-hidden" "true" ] [ Icon.view Icon.clock ]
        , Html.span [ Internal.cls [ "klar-tree-select__status-text" ] ]
            [ Html.text (Freshness.text rc.config.locale rc.config.settings stale.at) ]
        , case retryMsg of
            Just msg ->
                Button.view
                    [ Button.small
                    , Button.ghost
                    , Button.loading stale.refreshing
                    , Button.onClick msg
                    , Button.htmlAttrs [ Attr.tabindex -1, Internal.onMouseDownPrevent (rc.toMsg NoOp) ]
                    ]
                    rc.t.tryAgain

            Nothing ->
                Html.text ""
        ]


viewItem : RowConfig id msg -> Column -> Int -> Index.Entry id -> Int -> Int -> Html msg
viewItem rc col index entry posInSet setSize =
    let
        node =
            entry.node

        isCursor =
            rc.cursor == Just ( col.depth, index )

        hasKids =
            entry.kids /= NoKids

        isOpened =
            List.drop col.depth rc.data.trail |> List.head |> (==) (Just entry.key)

        onValue =
            Set.member entry.key rc.valueKeys

        tooltip =
            case Picking.description node of
                Just description ->
                    entry.label ++ " – " ++ description

                Nothing ->
                    entry.label
    in
    Html.div
        ([ Internal.cls
            [ "klar-select__option"
            , "klar-cascader__item"
            , if isCursor then
                "klar-select__option--highlighted"

              else
                ""
            , if isOpened then
                "klar-cascader__item--opened"

              else
                ""
            , if onValue then
                "klar-cascader__item--chosen"

              else
                ""
            , if entry.disabled then
                "klar-select__option--disabled"

              else
                ""
            ]
         , Attr.id (itemDomId rc.data.id col.depth index)
         , Attr.attribute "role" "treeitem"
         , Attr.attribute "aria-level" (String.fromInt (col.depth + 1))
         , Attr.attribute "aria-setsize" (String.fromInt setSize)
         , Attr.attribute "aria-posinset" (String.fromInt posInSet)
         , Internal.attrIf hasKids
            (Attr.attribute "aria-expanded"
                (if isOpened then
                    "true"

                 else
                    "false"
                )
            )
         , Attr.attribute "aria-selected"
            (if rc.chosenKey == Just entry.key then
                "true"

             else
                "false"
            )
         , Internal.attrIf (isOpened && List.length rc.cache.columns > col.depth + 1)
            (Attr.attribute "aria-owns" (groupId rc.data.id (col.depth + 1)))
         , Internal.attrIf entry.disabled (Attr.attribute "aria-disabled" "true")

         -- children on screen that are being refreshed
         , Freshness.busyAttr entry.freshness
         , Attr.title tooltip
         , Internal.onMouseDownPrevent (rc.toMsg NoOp)
         , Internal.onClickPrevent (rc.toMsg (Pick rc.env entry.key))
         ]
            ++ (if hasKids && rc.env.anyNode && not entry.disabled then
                    [ Event.on "dblclick" (Decode.succeed (rc.toMsg (Choose rc.env entry.key))) ]

                else
                    []
               )
        )
        [ Internal.viewMaybe (\icon -> Html.span [ Internal.cls [ "klar-select__option-icon" ] ] [ Icon.view icon ]) (Picking.icon node)
        , Html.span [ Internal.cls [ "klar-select__option-label" ] ] [ Html.text entry.label ]
        , Internal.viewMaybe
            (\description -> Html.span [ Internal.cls [ "klar-select__option-description" ] ] [ Html.text description ])
            (Picking.description node)
        , if Freshness.busy entry.freshness then
            -- decoration: aria-busy on the item says it, and a live region in
            -- every busy item of a virtual list would come and go with the scroll
            Html.span [ Internal.cls [ "klar-cascader__next" ] ] [ Spinner.view [] ]

          else if hasKids then
            Html.span [ Internal.cls [ "klar-cascader__next" ], Attr.attribute "aria-hidden" "true" ] [ Icon.view Icon.chevronRight ]

          else
            Html.text ""
        ]


viewResults : (Action id -> msg) -> Config id msg -> Texts -> Env id -> Data id -> Cache id -> Maybe String -> Html msg
viewResults toMsg config t _ data cache _ =
    let
        count =
            Array.length cache.results

        viewResult index result =
            let
                isFound =
                    data.found == Just index
            in
            Html.div
                [ Internal.cls
                    [ "klar-select__option"
                    , "klar-cascader__result"
                    , if isFound then
                        "klar-select__option--highlighted"

                      else
                        ""
                    ]
                , Attr.id (resultDomId data.id index)
                , Attr.attribute "role" "option"
                , Attr.attribute "aria-selected"
                    (if List.map .key data.path |> List.reverse |> List.head |> (==) (Just result.key) then
                        "true"

                     else
                        "false"
                    )
                , Attr.attribute "aria-posinset" (String.fromInt (index + 1))
                , Attr.attribute "aria-setsize" (String.fromInt count)
                , Attr.title result.text
                , Internal.onMouseDownPrevent (toMsg NoOp)
                , Internal.onClickPrevent (toMsg (Choose { nodes = cache.nodes, anyNode = cache.anyNode, separator = cache.separator, visibleRows = config.visibleRows, canRetry = False } result.key))
                ]
                [ Html.span [ Internal.cls [ "klar-select__option-label" ] ] (Search.highlight data.query result.text) ]
    in
    VirtualList.view (ResultsList >> toMsg)
        [ VirtualList.rowHeight View.rowHeight
        , VirtualList.overscan View.overscan
        , VirtualList.height (config.visibleRows * View.rowHeight)
        , VirtualList.htmlAttrs
            [ Internal.cls [ "klar-select__list" ]
            , Attr.attribute "role" "listbox"
            , Attr.attribute "aria-label" t.path
            , Internal.onMouseDownPrevent (toMsg NoOp)
            ]
        ]
        { items = cache.results, viewRow = viewResult }
        data.results
