module Klar.Tree.View exposing (..)

{-| The view of `Klar.Tree`. Not exposed.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Json.Decode as Decode
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.EmptyState as EmptyState
import Klar.ErrorState as ErrorState
import Klar.ErrorState.Setup as ErrorStateSetup
import Klar.Format as Format
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Remote as Remote exposing (Remote)
import Klar.Search as Search
import Klar.Settings as Settings exposing (Settings)
import Klar.Skeleton as Skeleton
import Klar.Spinner as Spinner
import Klar.TextInput as TextInput
import Klar.Theme exposing (Size(..))
import Klar.Tree.Core exposing (..)
import Klar.Tree.DomIds exposing (..)
import Klar.Tree.Keys exposing (..)
import Klar.Tree.Ops exposing (..)
import Klar.Tree.Rows exposing (..)
import Klar.Tree.Text exposing (..)
import Klar.Tree.Types exposing (..)
import Set exposing (Set)


{-| Every state draws the same elements around the content: the element with the
id of the tree, the filter box, a live region, the slot of the "Old data" marker
and the scrolling body. Only what is inside the body changes, so the focus in the
filter box or on a node is never lost to a change of state.
-}
render : (Action -> msg) -> Config id msg -> StateData -> Remote (List (Node id)) -> Html msg
render toMsg config s data =
    let
        ( settled, freshness ) =
            Freshness.settle data

        nodes =
            case settled of
                Remote.Loaded loaded ->
                    loaded

                _ ->
                    []

        t =
            texts config.locale

        filtering =
            String.trim s.query /= ""

        filtered =
            if filtering then
                filterNodes s.query nodes

            else
                { nodes = nodes, forced = Set.empty, matched = 0 }

        walker =
            { state = s, config = config, filtering = filtering, forced = filtered.forced }

        -- One walk over the open rows per view, which only counts them and
        -- notes a few of them (`scanRows`). No record is made for each open
        -- row: a `virtual` tree makes the ones of its window, and a key or a
        -- click walks them when it happens (`env.places`, `env.findRow`). A scroll
        -- event, which runs this view again, so costs a count of the open
        -- rows and the rows drawn.
        scan =
            scanRows walker filtered.nodes

        -- The row with the tab stop and its place in the flat list: the
        -- focused row if it is on screen, or else the first selected row, or
        -- else the first row.
        stopAt =
            case ( s.focused, scan.focused ) of
                ( Just id, Just place ) ->
                    Just ( id, place )

                _ ->
                    case scan.selected of
                        Just found ->
                            Just found

                        Nothing ->
                            Maybe.map (\id -> ( id, 0 )) scan.first

        tabStop =
            Maybe.map Tuple.first stopAt

        flat =
            flatOf walker filtered.nodes scan.count (Maybe.map Tuple.second stopAt)

        -- Whether any row is loading its children or failed to; only then are
        -- the rows made, for the two questions of the live region below.
        lazyNews =
            scan.news

        -- The open nodes that load or failed, in the order of the rows, for
        -- the live region below: a walk that keeps only them.
        news =
            if lazyNews then
                loadNewsOf walker filtered.nodes

            else
                { waiting = [], failures = [] }

        env =
            { toMsg = toMsg
            , flat = flat
            , config = config
            , t = t
            , state = s
            , filtering = filtering
            , forced = filtered.forced
            , words = queryWords s.query
            , tabStop = tabStop
            , rows = \() -> visibleRows walker filtered.nodes
            , places = \() -> placesOf walker filtered.nodes
            , pairs = \() -> List.reverse (foldVisible walker (\n _ acc -> ( n.id, n.haystack ) :: acc) [] filtered.nodes)
            , selectable =
                \() ->
                    List.reverse
                        (foldVisible walker
                            (\n _ acc ->
                                if n.disabled then
                                    acc

                                else
                                    n.id :: acc
                            )
                            []
                            filtered.nodes
                        )
            , findRow = \id -> findRow walker id filtered.nodes
            , allNodes = nodes
            , checks =
                case ( config.checkboxes, flat ) of
                    ( False, _ ) ->
                        Dict.empty

                    ( True, Just window ) ->
                        windowChecks filtering s.checked nodes window.entries

                    ( True, Nothing ) ->
                        checkCounts s.checked nodes
            }

        filterId =
            s.id ++ "-filter"

        -- Where the focus goes when a button that is about to go away is
        -- pressed ("Try again"): an element that is there in every state.
        refocus =
            toMsg
                (Refocus
                    (if config.filterBox then
                        filterId

                     else
                        s.id
                    )
                )

        filterView =
            if config.filterBox then
                Html.div
                    [ Internal.cls [ "klar-tree__filter" ]
                    , Internal.onKeys
                        (List.filterMap identity
                            [ Maybe.map (\id -> ( "ArrowDown", toMsg (MoveFocus id) )) tabStop
                            , if s.query /= "" then
                                Just ( "Escape", toMsg ClearQuery )

                              else
                                Nothing
                            ]
                        )

                    -- A press on the box around the field (the magnifier, the
                    -- padding, the clear button) puts the focus in the field,
                    -- as a click on a label would, instead of on the page.
                    , Event.preventDefaultOn "mousedown"
                        (Decode.at [ "target", "tagName" ] Decode.string
                            |> Decode.andThen
                                (\tag ->
                                    if tag == "INPUT" then
                                        Decode.fail "the field takes the press itself"

                                    else
                                        Decode.succeed ( toMsg (Refocus filterId), True )
                                )
                        )
                    ]
                    [ TextInput.view
                        [ TextInput.id filterId
                        , TextInput.label t.filterLabel
                        , TextInput.labelHidden
                        , TextInput.search
                        , TextInput.clearable
                        , TextInput.size Small
                        , TextInput.placeholder (Maybe.withDefault t.filterPlaceholder config.filterPlaceholder)
                        , TextInput.value s.query
                        , TextInput.onInput (\text -> toMsg (QueryChanged text))
                        , TextInput.settings (Settings.withLocale config.locale Settings.default)
                        ]
                    ]

            else
                Html.text ""

        -- One live region that is always there, so that screen readers hear
        -- what it says: the loading (of the tree, or of an open branch), and
        -- how many nodes the filter finds.
        treeRefreshing =
            case settled of
                Remote.Failed _ ->
                    Remote.isRefreshing settled

                _ ->
                    False

        treeFailure =
            case settled of
                Remote.Failed problem ->
                    Remote.title config.locale problem

                _ ->
                    ""

        live =
            Html.span [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ]
                [ Html.text
                    (if Freshness.waiting settled || treeRefreshing then
                        t.loading

                     else if not (List.isEmpty news.waiting) then
                        -- Named by the node, so that the branch that loads is told.
                        news.waiting |> List.map t.loadingNode |> String.join ". "

                     else if treeFailure /= "" then
                        treeFailure

                     else if not (List.isEmpty news.failures) then
                        String.join ". " news.failures

                     else if not filtering then
                        ""

                     else if filtered.matched == 0 then
                        t.noMatches

                     else
                        t.matches filtered.matched
                    )
                ]

        notice =
            Html.div [ Internal.cls [ "klar-tree__notice" ], Events.onClick refocus ]
                [ -- klar-rules: verified the notice div is there in every state
                  Freshness.notice
                    { locale = config.locale, settings = config.settings, onRetry = config.onRetry, inline = False }
                    freshness
                ]

        content =
            case settled of
                Remote.Loaded _ ->
                    if not (List.isEmpty filtered.nodes) then
                        case flat of
                            Just window ->
                                viewFlat env window

                            Nothing ->
                                viewGroup env { root = True, depth = 0, parent = Nothing, leading = [], busy = False } filtered.nodes

                    else if filtering then
                        EmptyState.view [ EmptyState.compact, EmptyState.icon Icon.search, EmptyState.title t.noMatches ]

                    else
                        EmptyState.view
                            ([ EmptyState.compact, EmptyState.icon Icon.folder, EmptyState.title t.noNodes ]
                                ++ config.emptyState
                            )

                Remote.Failed problem ->
                    Html.div [ Internal.cls [ "klar-tree__state" ], Events.onClick refocus ]
                        [ ErrorState.view
                            (List.filterMap identity
                                [ Just ErrorState.compact
                                , Just ErrorStateSetup.silent
                                , Just (ErrorState.settings (Settings.default |> Settings.withLocale config.locale))
                                , Maybe.map ErrorState.onRetry config.onRetry
                                ]
                            )
                            problem
                        ]

                _ ->
                    viewSkeleton

        scrollAttributes =
            case flat of
                Just window ->
                    [ Attr.id (scrollDomId s.id)
                    , Event.on "scroll" (Decode.map (Scrolled >> toMsg) (Decode.at [ "target", "scrollTop" ] Decode.float))
                    ]
                        ++ (case ( window.stopHidden, tabStop ) of
                                -- The row with the tab stop is not on the page:
                                -- the box takes the tab stop and brings that row
                                -- back when it is focused.
                                ( True, Just stop ) ->
                                    [ Attr.tabindex 0
                                    , Event.on "focus" (Decode.map (\_ -> toMsg (followMsg env (MoveFocus stop))) (Decode.succeed ()))
                                    ]

                                _ ->
                                    []
                           )

                Nothing ->
                    []

        -- The element with the id of the tree: `Klar.focus` with that id and
        -- "Try again" send the focus here, and it hands it on to the node with
        -- the tab stop (or keeps it while there is none). It lies over the
        -- tree and takes no clicks (`pointer-events: none`), so a press on a
        -- part of the tree that is not a control (the magnifier of the filter
        -- box, a gap) does not pull the focus into the tree.
        anchor =
            Html.span
                [ Internal.cls [ "klar-tree__anchor" ]
                , Attr.id s.id
                , Attr.tabindex -1
                , case tabStop of
                    Just stop ->
                        Event.on "focus" (Decode.map (\_ -> toMsg (followMsg env (MoveFocus stop))) (Decode.succeed ()))

                    Nothing ->
                        Internal.noAttr
                ]
                []
    in
    Html.div
        [ Internal.cls
            [ "klar-tree-wrap"
            , if config.compact then
                "klar-tree--compact"

              else
                ""
            ]
        ]
        [ anchor
        , filterView
        , live
        , notice
        , Html.div
            ([ Internal.cls
                [ "klar-tree__scroll"
                , Freshness.className freshness
                , if flat == Nothing then
                    ""

                  else
                    "klar-tree__scroll--virtual"
                ]
             , Freshness.busyAttr freshness
             , case ( flat, config.maxHeight ) of
                ( Just window, _ ) ->
                    Internal.styleVars [ ( "height", Internal.px window.height ) ]

                ( Nothing, Just pixels ) ->
                    Internal.styleVars [ ( "max-height", Internal.px pixels ) ]

                ( Nothing, Nothing ) ->
                    Internal.noAttr
             ]
                ++ scrollAttributes
            )
            [ content ]
        ]


clickRows : Env id msg -> ClickMode -> List String
clickRows env mode =
    case mode of
        Range ->
            env.selectable ()

        _ ->
            -- Only a range needs the rows.
            []


viewSkeleton : Html msg
viewSkeleton =
    Html.div [ Internal.cls [ "klar-tree__skeleton" ], Attr.attribute "aria-busy" "true" ]
        (List.map
            (\( level, width ) ->
                Html.div
                    [ Internal.cls [ "klar-tree__skeleton-row" ]
                    , Internal.styleVars [ ( "--klar-level", String.fromInt level ) ]
                    , Attr.attribute "aria-hidden" "true"
                    ]
                    [ Skeleton.line width ]
            )
            [ ( 0, 55 ), ( 1, 42 ), ( 1, 60 ), ( 2, 38 ), ( 0, 48 ), ( 1, 52 ) ]
        )


{-| Where a group sits and what comes before its nodes.
-}
type alias GroupPlace msg =
    { root : Bool
    , depth : Int
    , parent : Maybe String
    , leading : List ( String, Html msg )
    , busy : Bool
    }


{-| One level of the tree: a keyed `ul` with the nodes, plus the "Show N more"
row. Every state of a lazy node draws this same element (a status row is one of
its items), so the rows of the children are kept when the state changes. The
keys of nodes start with `n:` and those of the other rows with `s:`, so a node
id can never clash with them.
-}
viewGroup : Env id msg -> GroupPlace msg -> List (Node id) -> Html msg
viewGroup env place nodes =
    let
        key =
            Maybe.withDefault "" place.parent

        limit =
            limitFor env.state env.config.maxChildren key

        shown =
            List.take limit nodes

        hidden =
            List.length nodes - List.length shown

        total =
            List.length nodes

        firstRevealed =
            nodes
                |> List.drop (List.length shown)
                |> List.head
                |> Maybe.map (\(Node n) -> n.id)
                |> Maybe.withDefault ""

        items =
            List.indexedMap
                (\index ((Node n) as node) ->
                    ( "n:" ++ n.id, viewNode env place.depth place.parent (placeOf place.depth index total) Nothing node )
                )
                shown

        moreRow =
            if hidden > 0 then
                [ ( "s:more"
                  , Html.li [ Internal.cls [ "klar-tree__status" ], Attr.attribute "role" "none", Internal.styleVars [ ( "--klar-level", String.fromInt place.depth ) ] ]
                        [ Button.view
                            [ Button.link
                            , Button.onClick (env.toMsg (ShowMore key (min hidden env.config.maxChildren) firstRevealed))
                            ]
                            (if hidden <= env.config.maxChildren then
                                env.t.showMore hidden

                             else
                                env.t.showMore env.config.maxChildren ++ " (" ++ Format.int env.config.locale hidden ++ ")"
                            )
                        ]
                  )
                ]

            else
                []
    in
    Keyed.ul
        ([ Internal.cls
            [ if place.root then
                "klar-tree"

              else
                "klar-tree__group"
            , if place.busy then
                "klar-refreshing"

              else
                ""
            ]
         , Attr.attribute "role"
            (if place.root then
                "tree"

             else
                "group"
            )
         ]
            ++ (if place.root then
                    rootAttributes env

                else
                    []
               )
        )
        (place.leading ++ items ++ moreRow)


rootAttributes : Env id msg -> List (Html.Attribute msg)
rootAttributes env =
    [ Internal.attrMaybe (Attr.attribute "aria-label") env.config.label
    , Internal.attrMaybe (\stop -> keyHandler env stop) env.tabStop
    , Internal.attrIf env.config.multiSelect (Attr.attribute "aria-multiselectable" "true")
    ]


{-| The rows of a `virtual` tree that are in the window, between an empty row for
the room of the rows above and one for those below. The list is flat, so every
node says its own level, size of its set and place in it (see `Row`).
-}
viewFlat : Env id msg -> Flat id -> Html msg
viewFlat env flat =
    let
        drawn =
            flat.window

        shown =
            flat.entries

        spacer key height =
            if height > 0 then
                [ ( key
                  , Html.li
                        [ Attr.attribute "role" "presentation"
                        , Attr.attribute "aria-hidden" "true"
                        , Internal.styleVars [ ( "height", Internal.px height ) ]
                        ]
                        []
                  )
                ]

            else
                []

        draw entry =
            case entry.status of
                Nothing ->
                    ( entryKey entry
                    , viewNode env
                        (entry.row.level - 1)
                        entry.row.parent
                        { level = entry.row.level, setsize = entry.row.setsize, posinset = entry.row.posinset }
                        (Just flat.rowHeight)
                        entry.row.node
                    )

                Just number ->
                    let
                        (Node n) =
                            entry.row.node
                    in
                    ( entryKey entry
                    , (childParts env (entry.row.level - 1) entry.row.id n.label n.value n.children).leading
                        |> List.drop number
                        |> List.head
                        |> Maybe.map Tuple.second
                        |> Maybe.withDefault (Html.text "")
                    )
    in
    Keyed.ul
        ([ Internal.cls [ "klar-tree" ]
         , Attr.attribute "role" "tree"
         ]
            ++ rootAttributes env
        )
        (spacer "z:before" drawn.before ++ List.map draw shown ++ spacer "z:after" drawn.after)


viewNode : Env id msg -> Int -> Maybe String -> Place -> Maybe Int -> Node id -> Html msg
viewNode env depth parent place flatHeight ((Node n) as node) =
    let
        s =
            env.state

        -- The node id is written into two DOM ids: encode it once.
        encoded =
            encodeId n.id

        itemDomId =
            s.id ++ "-n-" ++ encoded

        labelDomId =
            s.id ++ "-l-" ++ encoded

        config =
            env.config

        expandable =
            isExpandable n.children

        forced =
            Set.member n.id env.forced

        open =
            expandable && isOpenIn s env.filtering env.forced n.id forced

        isSelected =
            Set.member n.id s.selected

        isTabStop =
            case env.tabStop of
                Just stop ->
                    sameKey stop n.id

                Nothing ->
                    False

        -- What the checkbox of the node stands for: the leaves below it in the
        -- whole tree, also the ones a filter hides.
        count =
            checkOf env n.id

        allChecked =
            if count.leaves == 0 then
                n.disabled && Set.member n.id s.checked

            else
                count.checked == count.leaves

        someChecked =
            count.checked > 0 && not allChecked

        -- A disabled node, a node with nothing below it that can be checked, and
        -- a lazy node that has not loaded cannot be checked as a whole.
        checkDisabled =
            n.disabled || count.leaves == 0

        -- Worked out when the user clicks, from the whole tree.
        toggleCheck =
            Decode.succeed ()
                |> Decode.map (\_ -> env.toMsg (ToggleCheck (leavesUnder env n.id) (not allChecked) n.id))

        openRequest wantOpen focusAfter =
            { id = n.id
            , open = wantOpen
            , forced = forced
            , load = isUnloaded n.children
            , focus = focusAfter
            }

        selectMsg mode =
            if n.disabled then
                Noop

            else
                -- Called in the click decoder, so the list is made per click.
                Click n.id mode (clickRows env mode)

        plainClick =
            if config.allowEmptySelection then
                ReplaceOrClear

            else
                Replace

        -- The second click of a double click (`detail` 2) does not select
        -- again: with `allowEmptySelection` it would clear what the first one
        -- selected, and `Ctrl` would toggle it back.
        clickDecoder =
            Decode.map4
                (\ctrl meta shift detail ->
                    if config.checkboxes then
                        if checkDisabled then
                            Decode.succeed (env.toMsg Noop)

                        else
                            toggleCheck

                    else if detail >= 2 then
                        Decode.succeed (env.toMsg Noop)

                    else if not config.multiSelect then
                        Decode.succeed (env.toMsg (selectMsg plainClick))

                    else if shift then
                        Decode.succeed (env.toMsg (selectMsg Range))

                    else if ctrl || meta then
                        Decode.succeed (env.toMsg (selectMsg Toggle))

                    else
                        Decode.succeed (env.toMsg (selectMsg plainClick))
                )
                (Decode.field "ctrlKey" Decode.bool)
                (Decode.field "metaKey" Decode.bool)
                (Decode.field "shiftKey" Decode.bool)
                (Decode.oneOf [ Decode.field "detail" Decode.int, Decode.succeed 1 ])
                |> Decode.andThen identity

        -- A node that cannot be selected cannot be activated either; it can
        -- still be opened and closed.
        doubleClickMsg =
            case ( config.onOpen, n.disabled ) of
                ( Just toApp, False ) ->
                    Just (toApp n.value)

                _ ->
                    if expandable then
                        Just (env.toMsg (SetOpen (openRequest (not open) False)))

                    else
                        Nothing

        matched =
            env.filtering && matchesWords env.words n

        marked text =
            if matched then
                Search.highlight s.query text

            else
                [ Html.text text ]

        label =
            Html.span [ Internal.cls [ "klar-tree__label" ], Attr.title n.label ] (marked n.label)

        arrow =
            if expandable then
                Html.button
                    [ Internal.cls [ "klar-tree__toggle" ]
                    , Attr.type_ "button"
                    , Attr.tabindex -1
                    , Attr.attribute "aria-hidden" "true"
                    , Internal.onMouseDownPrevent (env.toMsg Noop)
                    , Internal.onClickStop (env.toMsg (SetOpen (openRequest (not open) True)))
                    ]
                    [ Icon.sized Icon.Small Icon.chevronRight ]

            else
                Html.span [ Internal.cls [ "klar-tree__spacer" ] ] []

        checkbox =
            if config.checkboxes then
                Html.span
                    [ Internal.cls [ "klar-tree__check" ]
                    , Internal.onMouseDownPrevent (env.toMsg Noop)
                    , if checkDisabled then
                        Internal.onClickStop (env.toMsg Noop)

                      else
                        Event.stopPropagationOn "click" (Decode.map (\msg -> ( msg, True )) toggleCheck)
                    ]
                    [ Html.span [ Attr.attribute "inert" "" ]
                        [ Checkbox.view
                            [ Checkbox.ariaLabel n.label
                            , Checkbox.checked allChecked
                            , Checkbox.indeterminate someChecked
                            , Checkbox.disabled checkDisabled
                            ]
                        ]
                    ]

            else
                Html.text ""

        trailing =
            [ Internal.viewMaybe (\text -> Html.span [ Internal.cls [ "klar-tree__description" ], Attr.title text ] (marked text)) n.description
            , Internal.viewMaybe
                (\value -> Html.span [ Internal.cls [ "klar-tree__count", "klar-tabular" ] ] [ Html.text (Format.int config.locale value) ])
                n.count
            , Internal.viewMaybe
                (\( tone, text ) -> Html.span [ Internal.cls [ "klar-tree__badge" ] ] [ Badge.view [ Badge.tone tone, Badge.size Small ] text ])
                n.badge
            ]
                ++ (case n.amount of
                        Just text ->
                            -- A hidden ", " keeps the label and the amount apart in the name.
                            [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text ", " ]
                            , Html.span [ Internal.cls [ "klar-tree__amount", "klar-tabular" ] ] [ Html.text text ]
                            ]

                        Nothing ->
                            []
                   )

        rowEl =
            Html.div
                ([ Internal.cls
                    [ "klar-tree__row"
                    , if isSelected && not config.checkboxes then
                        "klar-tree__row--selected"

                      else
                        ""
                    , if n.disabled then
                        "klar-tree__row--disabled"

                      else
                        ""
                    ]
                 , Attr.id labelDomId
                 , Internal.styleVars [ ( "--klar-level", String.fromInt depth ) ]
                 , Event.on "click" clickDecoder
                 ]
                    ++ (case doubleClickMsg of
                            Just msg ->
                                [ Event.on "dblclick" (Decode.succeed msg) ]

                            Nothing ->
                                []
                       )
                )
                ([ arrow
                 , checkbox
                 , case n.icon of
                    Just glyph ->
                        Html.span [ Internal.cls [ "klar-tree__icon" ] ] [ Icon.view glyph ]

                    Nothing ->
                        Html.text ""
                 , label
                 ]
                    ++ trailing
                )

        childGroup =
            if open && flatHeight == Nothing then
                [ viewChildren env depth n.id n.label n.value n.children ]

            else
                []
    in
    Html.li
        ([ Internal.cls [ "klar-tree__item" ]
         , Attr.id itemDomId
         , Attr.attribute "role" "treeitem"

         -- The name of a node is its own row (label, count, badge, amount), not the
         -- text of everything below it.
         , Attr.attribute "aria-labelledby" labelDomId
         , Attr.tabindex
            (if isTabStop then
                0

             else
                -1
            )
         , Attr.attribute "aria-level" (String.fromInt place.level)
         , Attr.attribute "aria-setsize" (String.fromInt place.setsize)
         , Attr.attribute "aria-posinset" (String.fromInt place.posinset)
         , Event.on "focus" (Decode.succeed (env.toMsg (Focused n.id)))
         ]
            ++ (case flatHeight of
                    Just height ->
                        [ Internal.styleVars [ ( "height", Internal.px height ) ] ]

                    Nothing ->
                        []
               )
            ++ (if expandable then
                    [ Attr.attribute "aria-expanded"
                        (if open then
                            "true"

                         else
                            "false"
                        )
                    ]

                else
                    []
               )
            ++ (if config.checkboxes then
                    [ Attr.attribute "aria-checked"
                        (if allChecked then
                            "true"

                         else if someChecked then
                            "mixed"

                         else
                            "false"
                        )
                    ]

                else
                    [ Attr.attribute "aria-selected"
                        (if isSelected then
                            "true"

                         else
                            "false"
                        )
                    ]
               )
            ++ (if n.disabled then
                    [ Attr.attribute "aria-disabled" "true" ]

                else
                    []
               )
            ++ (if open && (lazyLoading n.children || lazyBusy n.children) then
                    [ Attr.attribute "aria-busy" "true" ]

                else
                    []
               )
        )
        (rowEl :: childGroup)


{-| The children of an open node. Every state is the same keyed group: the
children, and for a lazy node a status row in front of them (loading, failed,
empty, old data).
-}
viewChildren : Env id msg -> Int -> String -> String -> id -> Children id -> Html msg
viewChildren env depth parentId parentLabel parentValue children =
    let
        parts =
            childParts env depth parentId parentLabel parentValue children
    in
    viewGroup env
        { root = False, depth = depth + 1, parent = Just parentId, leading = parts.leading, busy = parts.busy }
        parts.nodes


{-| What an open node shows below it: the status rows (keyed), whether the group is
busy, and the child nodes.
-}
childParts : Env id msg -> Int -> String -> String -> id -> Children id -> { leading : List ( String, Html msg ), busy : Bool, nodes : List (Node id) }
childParts env depth parentId parentLabel parentValue children =
    let
        group leading busy nodes =
            { leading = leading, busy = busy, nodes = nodes }

        -- A click in a status row (on its "Try again", which is about to go
        -- away) puts the focus back on the node.
        status key content =
            ( key
            , Html.li
                [ Internal.cls [ "klar-tree__status" ]
                , Attr.attribute "role" "none"
                , Internal.styleVars
                    (( "--klar-level", String.fromInt (depth + 1) )
                        :: (case env.flat of
                                Just flat ->
                                    [ ( "height", Internal.px flat.rowHeight ) ]

                                Nothing ->
                                    []
                           )
                    )
                , Events.onClick (env.toMsg (MoveFocus parentId))
                ]
                content
            )

        -- The live region of the tree says that a branch loads; this text is
        -- for the eyes.
        loadingText =
            Html.span [ Internal.cls [ "klar-tree__status-text" ] ]
                [ Spinner.view [ Spinner.size Small ], Html.text env.t.loading ]

        -- If the automatic request never comes (a stylesheet that switches all
        -- animations off) the user can still ask. The stylesheet keeps the
        -- button hidden for its first second, the time the request normally
        -- takes to turn the row into a loading one.
        loadButton =
            Html.span [ Internal.cls [ "klar-tree__load" ] ]
                [ Button.view [ Button.link, Button.onClick (env.toMsg (RequestChildren parentId)) ] env.t.load ]

        emptyRow =
            status "s:status" [ Html.span [ Internal.cls [ "klar-tree__status-text" ] ] [ Html.text env.t.emptyBranch ] ]

        retryChildren =
            Maybe.map (\toApp -> toApp parentValue) env.config.onRetryChildren
    in
    case children of
        Lazy Remote.Loading ->
            group [ status "s:status" [ loadingText ] ] False []

        Lazy Remote.NotAsked ->
            -- Open, and nobody has asked for the children yet (the node was
            -- opened by the program): the row asks as soon as it is drawn.
            group [ status "s:status" [ loadingText, loadButton, autoRequest env parentId ] ] False []

        Lazy (Remote.Failed problem) ->
            group
                [ status "s:status"
                    [ Html.span [ Internal.cls [ "klar-tree__status-text", "klar-tree__status-text--error" ] ]
                        [ Icon.view Icon.errorCircle
                        , Html.span [ Attr.title (Maybe.withDefault (Remote.title env.config.locale problem) (Remote.detail env.config.locale problem)) ] [ Html.text (Remote.title env.config.locale problem) ]
                        , case ( retryChildren, Remote.isRetryable problem ) of
                            ( Just msg, True ) ->
                                Button.view [ Button.link, Button.icon Icon.refresh, Button.loading (Remote.isRefreshing (Remote.Failed problem)), Button.onClick msg, Button.ariaLabel (env.t.retryNode parentLabel) ] env.t.retry

                            _ ->
                                Html.text ""
                        ]
                    ]
                ]
                False
                []

        Lazy (Remote.Loaded []) ->
            group [ emptyRow ] False []

        LazyKept freshness nodes ->
            let
                marker =
                    case freshness of
                        Freshness.Stale _ ->
                            [ status "s:stale"
                                [ -- klar-rules: verified an inline marker (no live region) in a keyed status row; the data rows keep their elements
                                  Freshness.notice
                                    { locale = env.config.locale
                                    , settings = env.config.settings
                                    , onRetry = retryChildren
                                    , inline = True
                                    }
                                    freshness
                                ]
                            ]

                        _ ->
                            []
            in
            group
                (marker
                    ++ (if List.isEmpty nodes then
                            [ emptyRow ]

                        else
                            []
                       )
                )
                (Freshness.busy freshness)
                nodes

        _ ->
            group [] False (childNodes children)


{-| An invisible element that asks for the children of an open lazy node whose
children are `NotAsked`. The stylesheet runs the animation `klar-tree-autoload`
on it once, when it is put on the page: that start is the only signal pure Elm
gets that something was drawn. Closing and opening the node draws it again.
-}
autoRequest : Env id msg -> String -> Html msg
autoRequest env id =
    Html.span
        [ Internal.cls [ "klar-tree__autoload" ]
        , Attr.attribute "aria-hidden" "true"
        , Event.on "animationstart"
            (Decode.field "animationName" Decode.string
                |> Decode.andThen
                    (\name ->
                        if name == "klar-tree-autoload" then
                            Decode.succeed (env.toMsg (RequestChildren id))

                        else
                            Decode.fail "another animation"
                    )
            )
        ]
        []
