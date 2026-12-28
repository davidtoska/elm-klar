module Klar.TreeSelect.ViewRows exposing (RowConfig, retryChildren, viewRow)

{-| The rows of the open tree: the nodes, and the loading, failed and old rows
under a lazy node.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness
import Klar.Picking as Picking
import Klar.Picking.Cover as Cover exposing (Check(..))
import Klar.Picking.Index as Index exposing (Row(..))
import Klar.Picking.Texts exposing (Texts)
import Klar.Remote as Remote
import Klar.Search as Search
import Klar.Spinner as Spinner
import Klar.TreeSelect.Config exposing (Config)
import Klar.TreeSelect.Data as Data
import Klar.TreeSelect.Types exposing (Action(..), Cache, Data, Env, Pos(..), rowDomId)
import Set


type alias RowConfig id msg =
    { toMsg : Action id -> msg
    , config : Config id msg
    , t : Texts
    , env : Env id
    , data : Data id
    , cache : Cache id
    , highlighted : Maybe Int
    }


viewRow : RowConfig id msg -> Int -> Row id -> Html msg
viewRow rc index row =
    case row of
        NodeRow item ->
            viewNodeRow rc index item

        LoadingRow r ->
            Html.div
                [ Internal.cls [ "klar-select__option", "klar-tree-select__row", "klar-tree-select__row--status" ]
                , Attr.id (rowDomId rc.data.id index)
                , Attr.attribute "role" "treeitem"
                , Attr.attribute "aria-level" (String.fromInt (r.depth + 1))
                , Attr.attribute "aria-disabled" "true"
                , Attr.attribute "aria-busy" "true"
                , Internal.styleVars [ ( "--klar-depth", String.fromInt r.depth ) ]
                ]
                [ Html.span [ Internal.cls [ "klar-tree-select__spacer" ] ] []
                , Spinner.view []
                , Html.span [ Internal.cls [ "klar-tree-select__status-text" ] ] [ Html.text rc.t.loadingChildren ]
                ]

        FailedRow r ->
            viewFailedRow rc index r

        StaleRow r ->
            viewStaleRow rc index r


{-| The message that loads the children of a node again, when the application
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


{-| "Old data from 14:05" under a node whose children stay on screen after a
refresh of them failed, with "Try again" (Enter while it is highlighted).
-}
viewStaleRow : RowConfig id msg -> Int -> { parent : String, depth : Int, stale : Index.Stale } -> Html msg
viewStaleRow rc index r =
    let
        retryMsg =
            retryChildren rc.config rc.cache r.parent r.stale.problem

        isHighlighted =
            rc.highlighted == Just index

        why =
            String.trim (Remote.title rc.config.locale r.stale.problem)
    in
    Html.div
        ([ Internal.cls
            [ "klar-select__option"
            , "klar-tree-select__row"
            , "klar-tree-select__row--status"
            , "klar-tree-select__row--stale"
            , if isHighlighted then
                "klar-select__option--highlighted"

              else
                ""
            ]
         , Attr.id (rowDomId rc.data.id index)
         , Attr.attribute "role" "treeitem"
         , Attr.attribute "aria-level" (String.fromInt (r.depth + 1))
         , Attr.title why
         , Internal.styleVars [ ( "--klar-depth", String.fromInt r.depth ) ]
         , Internal.onMouseDownPrevent (rc.toMsg NoOp)
         , Internal.attrIf r.stale.refreshing (Attr.attribute "aria-busy" "true")
         ]
            ++ (case retryMsg of
                    Just _ ->
                        [ Event.on "mousemove"
                            (if isHighlighted then
                                Decode.fail "already highlighted"

                             else
                                Decode.succeed (rc.toMsg (Hover rc.env (AtRetry r.parent)))
                            )
                        ]

                    Nothing ->
                        [ Attr.attribute "aria-disabled" "true" ]
               )
        )
        [ Html.span [ Internal.cls [ "klar-tree-select__spacer" ] ] []
        , Html.span [ Internal.cls [ "klar-tree-select__stale-icon" ], Attr.attribute "aria-hidden" "true" ] [ Icon.view Icon.clock ]
        , Html.span [ Internal.cls [ "klar-tree-select__status-text" ] ]
            [ Html.text (Freshness.text rc.config.locale rc.config.settings r.stale.at) ]
        , case retryMsg of
            Just msg ->
                Button.view
                    [ Button.small
                    , Button.ghost
                    , Button.loading r.stale.refreshing
                    , Button.onClick msg
                    , Button.htmlAttrs [ Attr.tabindex -1, Internal.onMouseDownPrevent (rc.toMsg NoOp) ]
                    ]
                    rc.t.tryAgain

            Nothing ->
                Html.text ""
        ]


viewFailedRow : RowConfig id msg -> Int -> { parent : String, depth : Int, problem : Remote.Problem } -> Html msg
viewFailedRow rc index r =
    let
        retryMsg =
            retryChildren rc.config rc.cache r.parent r.problem

        isHighlighted =
            rc.highlighted == Just index
    in
    Html.div
        ([ Internal.cls
            [ "klar-select__option"
            , "klar-tree-select__row"
            , "klar-tree-select__row--status"
            , "klar-tree-select__row--failed"
            , if isHighlighted then
                "klar-select__option--highlighted"

              else
                ""
            ]
         , Attr.id (rowDomId rc.data.id index)
         , Attr.attribute "role" "treeitem"
         , Attr.attribute "aria-level" (String.fromInt (r.depth + 1))
         , Internal.styleVars [ ( "--klar-depth", String.fromInt r.depth ) ]
         , Internal.onMouseDownPrevent (rc.toMsg NoOp)
         ]
            ++ (case retryMsg of
                    Just _ ->
                        [ Event.on "mousemove"
                            (if isHighlighted then
                                Decode.fail "already highlighted"

                             else
                                Decode.succeed (rc.toMsg (Hover rc.env (AtRetry r.parent)))
                            )
                        ]

                    Nothing ->
                        [ Attr.attribute "aria-disabled" "true" ]
               )
        )
        [ Html.span [ Internal.cls [ "klar-tree-select__spacer" ] ] []
        , Html.span [ Internal.cls [ "klar-tree-select__status-text", "klar-tree-select__status-text--error" ] ] [ Html.text rc.t.couldNotLoadChildren ]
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


viewNodeRow : RowConfig id msg -> Int -> Index.Item id -> Html msg
viewNodeRow rc index item =
    let
        entry =
            item.entry

        data =
            rc.data

        isHighlighted =
            rc.highlighted == Just index

        node =
            entry.node

        state =
            if data.multiple then
                Cover.stateOf rc.cache.index data.cover rc.cache.derived entry.key

            else
                Unchecked

        -- a branch of a `leavesOnly` field: no check box, no aria-selected or
        -- aria-checked (it is not a choice); a click or Enter opens or closes it
        choice =
            not (Data.notAChoice rc.env.leavesOnly entry)

        isChosen =
            if not choice then
                False

            else if data.multiple then
                state == Checked

            else
                Set.member entry.key data.cover

        searchText =
            data.query

        descriptionQuery =
            case Picking.description node of
                Just _ ->
                    if Index.matches (rc.cache.filter |> Maybe.map .words |> Maybe.withDefault []) (Search.normalize entry.label) then
                        ""

                    else
                        searchText

                Nothing ->
                    ""

        tooltip =
            case Picking.description node of
                Just description ->
                    entry.label ++ " – " ++ description

                Nothing ->
                    entry.label
    in
    Html.div
        [ Internal.cls
            [ "klar-select__option"
            , "klar-tree-select__row"
            , if isHighlighted then
                "klar-select__option--highlighted"

              else
                ""
            , if isChosen && not data.multiple then
                "klar-tree-select__row--chosen"

              else
                ""
            , if entry.disabled then
                "klar-select__option--disabled"

              else
                ""
            ]
        , Attr.id (rowDomId data.id index)
        , Attr.attribute "role" "treeitem"
        , Attr.attribute "aria-level" (String.fromInt (entry.depth + 1))
        , Attr.attribute "aria-setsize" (String.fromInt item.setSize)
        , Attr.attribute "aria-posinset" (String.fromInt item.posInSet)
        , Internal.attrIf item.expandable
            (Attr.attribute "aria-expanded"
                (if item.open then
                    "true"

                 else
                    "false"
                )
            )
        , if not choice then
            Internal.noAttr

          else if data.multiple then
            Attr.attribute "aria-checked"
                (case state of
                    Checked ->
                        "true"

                    Partial ->
                        "mixed"

                    Unchecked ->
                        "false"
                )

          else
            Attr.attribute "aria-selected"
                (if isChosen then
                    "true"

                 else
                    "false"
                )
        , Internal.attrIf entry.disabled (Attr.attribute "aria-disabled" "true")

        -- children on screen that are being refreshed
        , Freshness.busyAttr entry.freshness
        , Attr.title tooltip
        , Internal.styleVars [ ( "--klar-depth", String.fromInt entry.depth ) ]
        , Internal.onMouseDownPrevent (rc.toMsg NoOp)
        , Event.on "mousemove"
            (if isHighlighted then
                Decode.fail "already highlighted"

             else
                Decode.succeed (rc.toMsg (Hover rc.env (AtNode entry.key)))
            )
        , Internal.onClickPrevent (rc.toMsg (Choose rc.env entry.key))
        ]
        [ if item.expandable then
            Html.span
                [ Internal.cls
                    [ "klar-tree-select__toggle"
                    , if item.open then
                        "klar-tree-select__toggle--open"

                      else
                        ""
                    ]
                , Attr.attribute "aria-hidden" "true"
                , Internal.onClickStop (rc.toMsg (ToggleOpen rc.env entry.key))
                ]
                [ Icon.view Icon.chevronRight ]

          else
            Html.span [ Internal.cls [ "klar-tree-select__spacer" ] ] []
        , if data.multiple && choice then
            Html.span [ Internal.cls [ "klar-select__checkbox" ], Attr.attribute "aria-hidden" "true" ]
                [ Checkbox.view
                    [ Checkbox.checked (state == Checked)
                    , Checkbox.indeterminate (state == Partial)
                    , Checkbox.disabled entry.disabled
                    ]
                ]

          else
            Html.text ""
        , Internal.viewMaybe (\icon -> Html.span [ Internal.cls [ "klar-select__option-icon" ] ] [ Icon.view icon ]) (Picking.icon node)
        , Html.span [ Internal.cls [ "klar-select__option-label" ] ] (Search.highlight searchText entry.label)
        , Internal.viewMaybe
            (\description ->
                Html.span [ Internal.cls [ "klar-select__option-description" ] ] (Search.highlight descriptionQuery description)
            )
            (Picking.description node)
        , Internal.viewIf (Freshness.busy entry.freshness)
            -- decoration: aria-busy on the row says it, and a live region in
            -- every busy row of a virtual list would come and go with the scroll
            (Html.span [ Internal.cls [ "klar-tree-select__busy" ] ] [ Spinner.view [] ])
        ]
