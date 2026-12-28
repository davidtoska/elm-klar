module Klar.Tree.Keys exposing (..)

{-| The keyboard of `Klar.Tree`. Not exposed.
-}

import Html exposing (Html)
import Json.Decode as Decode
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Tree.Core exposing (..)
import Klar.Tree.DomIds exposing (..)
import Klar.Tree.Ops exposing (..)
import Klar.Tree.Rows exposing (..)
import Klar.Tree.Types exposing (..)


{-| The keys of the tree. One handler on the tree itself, made for the row that
is the tab stop (the row the model says has the focus). It sits on the tree, not
on that row: when the focus has just moved, the browser needs a moment to follow,
and a key pressed in between would otherwise land on a row without a handler and
be lost. It ignores keys that come from controls inside a row (buttons, the
checkbox).
-}
keyHandler : Env id msg -> String -> Html.Attribute msg
keyHandler env nodeId =
    Event.preventDefaultOn "keydown"
        (Decode.at [ "target", "id" ] Decode.string
            |> Decode.andThen
                (\targetId ->
                    if not (isRowId env.state.id targetId) then
                        Decode.fail "from inside the row"

                    else
                        Internal.keyEvent
                            |> Decode.andThen
                                (\event ->
                                    let
                                        name =
                                            keyName event

                                        bound =
                                            List.any (\( key, _ ) -> key == name) (keyBindings env nodeId)

                                        typeAhead =
                                            String.length event.key == 1 && event.key /= " " && not event.ctrl && not event.meta && not event.alt
                                    in
                                    if not bound && not typeAhead then
                                        Decode.fail "unhandled key"

                                    else
                                        -- Only the message of the key pressed is made,
                                        -- and it walks only what it needs (a view
                                        -- makes none of it): with 100 000 open rows
                                        -- each walk is a pass over them.
                                        case
                                            List.filter (\( key, _ ) -> key == name) (keyBindings env nodeId)
                                                |> List.head
                                                |> Maybe.andThen (\( _, toMsg ) -> toMsg env.rows)
                                        of
                                            Just msg ->
                                                Decode.succeed ( msg, True )

                                            Nothing ->
                                                if typeAhead then
                                                    Decode.succeed ( env.toMsg (followMsg env (TypeAhead event.key (env.pairs ()))), True )

                                                else
                                                    Decode.fail "unhandled key"
                                )
                )
        )


{-| Is this DOM id the id of a node (and not of something inside it)? Only the
element of a node has an id that starts with the id of the tree and `-n-` (see
`rowDomId`); the row inside it starts with `-l-` (see `nameDomId`), and the
controls inside a row have no id of this kind at all.
-}
isRowId : String -> String -> Bool
isRowId treeId domId =
    String.startsWith (treeId ++ "-n-") domId


keyName : Internal.KeyEvent -> String
keyName event =
    (if event.ctrl then
        "Ctrl+"

     else
        ""
    )
        ++ (if event.meta then
                "Meta+"

            else
                ""
           )
        ++ (if event.alt then
                "Alt+"

            else
                ""
           )
        -- Shift is part of the name of a named key and of Space (`Shift+ `), not
        -- of a character, where it is already in the key (`*`, `A`).
        ++ (if event.shift && (String.length event.key > 1 || event.key == " ") then
                "Shift+"

            else
                ""
           )
        ++ event.key


{-| The keys of the row `nodeId`, each with the message it sends. A message is
made only for the key that was pressed (`Nothing`: the key does nothing here),
since most of them walk the rows, and a large tree has 100 000 of them.
-}
keyBindings : Env id msg -> String -> List ( String, (() -> List (Row id)) -> Maybe msg )
keyBindings env nodeId =
    let
        position rows =
            rowIndex nodeId rows |> Maybe.withDefault 0

        at rows index =
            rows |> List.drop index |> List.head

        current rows =
            at rows (position rows)

        -- The row of this node, from a walk that stops at it; the first row
        -- when it is not on screen (as `position` falls back to 0).
        here () =
            case env.findRow nodeId of
                Just row ->
                    Just row

                Nothing ->
                    (env.places ()).ids |> List.head |> Maybe.andThen env.findRow

        moveIn places id =
            env.toMsg (followWith env places (MoveFocus id))

        -- Only the ids: the rows themselves are not made for a step.
        step delta _ =
            let
                places =
                    env.places ()
            in
            Just (env.toMsg (followWith env places (Step delta places.ids)))

        -- The first child of an open node, when it has a row on screen right
        -- below it (a lazy node can show a status row instead, which is not a
        -- node).
        firstChild row =
            if row.open then
                case childNodes (rowNode row).children of
                    (Node child) :: _ ->
                        env.findRow child.id
                            |> Maybe.andThen
                                (\next ->
                                    if next.parent == Just row.id then
                                        Just next

                                    else
                                        Nothing
                                )

                    [] ->
                        Nothing

            else
                Nothing

        -- For the keys that act on this very row.
        held msg =
            env.toMsg (Guard nodeId msg)

        request row wantOpen =
            { id = row.id
            , open = wantOpen
            , forced = row.forced
            , load = isUnloaded (rowNode row).children
            , focus = False
            }

        siblings rows row =
            rows |> List.filter (\r -> r.parent == row.parent && r.expandable && not r.open)

        isDisabled row =
            row |> Maybe.map .disabled |> Maybe.withDefault False

        activate row =
            case ( env.config.onOpen, isDisabled row ) of
                ( Just toApp, False ) ->
                    row |> Maybe.map (\r -> toApp (rowNode r).value)

                _ ->
                    Nothing

        plainSelect =
            if env.config.allowEmptySelection then
                ReplaceOrClear

            else
                Replace

        -- Worked out for `Enter` and `Space` when pressed, and only with
        -- checkboxes, from what the checkbox of this row stands for.
        toggleCheck row =
            let
                count =
                    checkOf env nodeId
            in
            if env.config.checkboxes && not (isDisabled row) && count.leaves > 0 then
                held (ToggleCheck (leavesUnder env nodeId) (count.checked /= count.leaves) nodeId)

            else
                env.toMsg Noop

        -- The keys select with `Replace`, `ReplaceOrClear` or `Toggle`, which
        -- need no rows (only a range does).
        selectKey row mode =
            if env.config.checkboxes then
                toggleCheck row

            else if isDisabled row then
                env.toMsg Noop

            else
                held (Click nodeId mode [])

        -- The row right after this one is its first child only when the node
        -- has child rows on the screen (a lazy node can show a status row
        -- instead, which is not a node).
        -- Enter: open the record, or select. A node that cannot be selected
        -- is only opened or closed.
        enterMsg row =
            case ( activate row, row ) of
                ( Just msg, _ ) ->
                    msg

                ( Nothing, Just this ) ->
                    if this.disabled then
                        if this.expandable then
                            held (SetOpen (request this (not this.open)))

                        else
                            env.toMsg Noop

                    else
                        selectKey row plainSelect

                ( Nothing, Nothing ) ->
                    selectKey row plainSelect

        -- Space selects (toggles in a `multiSelect` tree, checks with checkboxes).
        spaceKey _ =
            Just
                (selectKey (here ())
                    (if env.config.multiSelect then
                        Toggle

                     else
                        plainSelect
                    )
                )
    in
    [ ( "ArrowDown", step 1 )
    , ( "ArrowUp", step -1 )
    , ( "Home"
      , \_ ->
            let
                places =
                    env.places ()
            in
            List.head places.ids |> Maybe.map (moveIn places)
      )
    , ( "End"
      , \_ ->
            let
                places =
                    env.places ()
            in
            lastOf places.ids |> Maybe.map (moveIn places)
      )
    , ( "ArrowRight"
      , \_ ->
            here ()
                |> Maybe.map
                    (\row ->
                        if row.expandable && not row.open then
                            held (SetOpen (request row True))

                        else
                            case firstChild row of
                                Just child ->
                                    env.toMsg (followMsg env (Guard nodeId (MoveFocus child.id)))

                                Nothing ->
                                    -- An end node, or an open node without child
                                    -- rows: nothing to move to (and no scrolling).
                                    env.toMsg Noop
                    )
      )
    , ( "ArrowLeft"
      , \_ ->
            here ()
                |> Maybe.map
                    (\row ->
                        if row.open then
                            held (SetOpen (request row False))

                        else
                            case row.parent |> Maybe.andThen env.findRow of
                                Just parent ->
                                    env.toMsg (followMsg env (Guard nodeId (MoveFocus parent.id)))

                                Nothing ->
                                    env.toMsg Noop
                    )
      )
    , ( "*"
      , \makeRows ->
            -- The only key that needs every row (the closed siblings).
            let
                rows =
                    makeRows ()
            in
            current rows
                |> Maybe.andThen
                    (\row ->
                        case siblings rows row of
                            [] ->
                                Nothing

                            closed ->
                                Just (held (OpenMany (List.map (\r -> request r True) closed)))
                    )
      )
    , ( "Enter", \_ -> Just (enterMsg (here ())) )
    , ( " ", spaceKey )
    , ( "PageDown", step pageSize )
    , ( "PageUp", step (negate pageSize) )
    ]
        ++ (if env.config.multiSelect && not env.config.checkboxes then
                let
                    range toDelta _ =
                        let
                            places =
                                env.places ()
                        in
                        Just (env.toMsg (followWith env places (StepRange (toDelta (List.length places.ids)) places.ids (env.selectable ()))))

                    selectAll _ =
                        Just (env.toMsg (SelectAll (env.selectable ())))

                    -- Shift+Space: from the start of the range to this node, as
                    -- a Shift+click (WAI-ARIA tree view, multi-select).
                    rangeHere _ =
                        if isDisabled (here ()) then
                            Just (env.toMsg Noop)

                        else
                            Just (held (Click nodeId Range (env.selectable ())))
                in
                [ ( "Shift+ ", rangeHere )

                -- Ctrl+Space toggles the node, as Space and Ctrl+click do.
                , ( "Ctrl+ ", spaceKey )
                , ( "Meta+ ", spaceKey )
                , ( "Ctrl+Shift+End", range identity )
                , ( "Ctrl+Shift+Home", range negate )
                , ( "Shift+ArrowDown", range (\_ -> 1) )
                , ( "Shift+ArrowUp", range (\_ -> -1) )
                , ( "Shift+PageDown", range (\_ -> pageSize) )
                , ( "Shift+PageUp", range (\_ -> negate pageSize) )
                , ( "Shift+End", range identity )
                , ( "Shift+Home", range negate )
                , ( "Ctrl+a", selectAll )
                , ( "Meta+a", selectAll )

                -- With Caps Lock, or with Shift, the key is a capital A.
                , ( "Ctrl+A", selectAll )
                , ( "Meta+A", selectAll )
                ]

            else
                -- Without a range, Shift+Space is Space.
                [ ( "Shift+ ", spaceKey ) ]
           )


{-| How many rows `PageUp` and `PageDown` move.
-}
pageSize : Int
pageSize =
    10
