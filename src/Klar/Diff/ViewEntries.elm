module Klar.Diff.ViewEntries exposing (viewEntries)

{-| The list of changes of a JSON or a fields diff.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Klar.Diff.Chrome exposing (scrollArea)
import Klar.Diff.Env as Env exposing (Ctx, ariaHidden, changeDomId, visibleChanges)
import Klar.Diff.Rows exposing (RowKind(..), viewPartsWith)
import Klar.Diff.Types exposing (Entry, Kind(..), Shown(..))
import Klar.Internal as Internal


viewEntries : Ctx msg -> String -> Env.Source -> List Entry -> Html msg
viewEntries ctx label source entries =
    let
        limit =
            visibleChanges ctx

        numbered =
            numberChanges entries

        shown =
            List.filter
                (\( index, entry ) ->
                    case index of
                        Just i ->
                            i < limit

                        Nothing ->
                            ctx.config.unchangedFields && entry.kind == Unchanged
                )
                numbered

        scrolls =
            ctx.interactive && ctx.config.maxHeight /= Nothing
    in
    scrollArea ctx
        label
        scrolls
        [ Keyed.ul
            [ Internal.cls
                [ "klar-diff__entries"
                , case source of
                    Env.FromJson ->
                        "klar-diff__entries--json"

                    Env.FromFields ->
                        "klar-diff__entries--fields"
                ]
            ]
            (List.map (\( index, entry ) -> ( entry.key, viewEntry ctx source index entry )) shown)
        ]


{-| The changed entries get their number among the changes, from 0; an entry that
did not change has none.
-}
numberChanges : List Entry -> List ( Maybe Int, Entry )
numberChanges entries =
    List.foldl
        (\entry ( next, built ) ->
            case entry.kind of
                Unchanged ->
                    ( next, ( Nothing, entry ) :: built )

                _ ->
                    ( next + 1, ( Just next, entry ) :: built )
        )
        ( 0, [] )
        entries
        |> Tuple.second
        |> List.reverse


viewEntry : Ctx msg -> Env.Source -> Maybe Int -> Entry -> Html msg
viewEntry ctx source index entry =
    let
        t =
            ctx.t

        state =
            ctx.state

        srOnly text =
            Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text text ]

        value side shown =
            case shown of
                Just found ->
                    viewShown ctx side found

                Nothing ->
                    Html.text ""

        ( sign, kindName, body ) =
            case entry.kind of
                Added ->
                    ( "+", "added", [ srOnly (t.addedWord ++ ": "), value (Just AddedRow) entry.after ] )

                Removed ->
                    ( "−", "removed", [ srOnly (t.removedWord ++ ": "), value (Just RemovedRow) entry.before ] )

                Changed ->
                    ( "~"
                    , "changed"
                    , [ srOnly (t.changedFrom ++ " ")
                      , value (Just RemovedRow) entry.before
                      , Html.span [ Internal.cls [ "klar-diff__arrow" ], ariaHidden ] [ Html.text "→" ]
                      , srOnly (" " ++ t.changedTo ++ " ")
                      , value (Just AddedRow) entry.after
                      ]
                    )

                Unchanged ->
                    ( "", "unchanged", [ srOnly (t.unchangedWord ++ ": "), value Nothing entry.after ] )

        current =
            index /= Nothing && index == ctx.current

        focusAttributes =
            case ( index, ctx.interactive ) of
                ( Just i, True ) ->
                    [ Internal.idAttr (changeDomId state.id i), Attr.tabindex -1 ]

                _ ->
                    []
    in
    Html.li
        (Internal.cls
            [ "klar-diff__entry"
            , "klar-diff__entry--" ++ kindName
            , if current then
                "klar-diff__entry--current"

              else
                ""
            ]
            :: focusAttributes
        )
        [ case ( index, ctx.interactive ) of
            ( Just i, True ) ->
                srOnly (t.changeOf (i + 1) ctx.changeCount ++ ": ")

            _ ->
                Html.text ""
        , Html.span [ Internal.cls [ "klar-diff__entry-mark" ], ariaHidden ] [ Html.text sign ]
        , Html.span
            [ Internal.cls
                [ "klar-diff__entry-label"
                , case source of
                    Env.FromJson ->
                        "klar-diff__entry-label--path"

                    Env.FromFields ->
                        ""
                ]
            ]
            [ Html.text entry.label ]
        , srOnly ": "
        , Html.span [ Internal.cls [ "klar-diff__entry-values" ] ] body
        ]


{-| A value of an entry. A value that was added is an `ins` and one that was
removed a `del`; in a changed entry the parts that changed inside the value are.
-}
viewShown : Ctx msg -> Maybe RowKind -> Shown -> Html msg
viewShown ctx side shown =
    case shown of
        Text { parts, truncated } ->
            let
                whole =
                    String.concat (List.map .text parts)

                wrap content =
                    case side of
                        Just AddedRow ->
                            if List.any .changed parts then
                                content

                            else
                                [ Html.ins [ Internal.cls [ "klar-diff__ins", "klar-diff__ins--whole" ] ] content ]

                        Just RemovedRow ->
                            if List.any .changed parts then
                                content

                            else
                                [ Html.del [ Internal.cls [ "klar-diff__del", "klar-diff__del--whole" ] ] content ]

                        _ ->
                            content
            in
            if whole == "" then
                Html.span [ Internal.cls [ "klar-diff__value", "klar-diff__value--empty" ] ] [ Html.text ctx.t.emptyValue ]

            else
                Html.span [ Internal.cls [ "klar-diff__value" ] ]
                    (wrap (viewPartsWith (Maybe.withDefault ContextRow side) False parts)
                        ++ (if truncated then
                                [ Html.span [ Internal.cls [ "klar-diff__cut" ] ]
                                    [ Html.span [ ariaHidden ] [ Html.text "… " ]
                                    , Html.text ("(" ++ ctx.t.shortened ++ ")")
                                    ]
                                ]

                            else
                                []
                           )
                    )

        NotJson ->
            Html.span [ Internal.cls [ "klar-diff__value", "klar-diff__value--note" ] ] [ Html.text ctx.t.notJson ]

        TooDeep ->
            Html.span [ Internal.cls [ "klar-diff__value", "klar-diff__value--note" ] ] [ Html.text ctx.t.tooDeep ]
