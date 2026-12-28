module Klar.Diff.Chrome exposing (scrollArea, viewEmpty, viewFooter, viewNotes, viewSummary, viewToolbar)

{-| The parts of the viewer around the changes: the toolbar, the notes, the empty
and summary states, the box that scrolls and the footer that shows more.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Diff.Env as Env exposing (Ctx, Notes, ariaHidden, goTo, keyAt, visibleChanges)
import Klar.Diff.Lines as Lines
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.QuietAlert as QuietAlert
import Klar.Settings as Settings
import Klar.Theme as Theme exposing (Tone(..))


{-| What the toolbar shows depends on the diff, and a static view has none.
-}
viewToolbar : Ctx msg -> { totals : { added : Int, removed : Int, changed : Int }, hasLayout : Bool } -> Html msg
viewToolbar ctx info =
    case ctx.toMsg of
        Nothing ->
            Html.text ""

        Just toMsg ->
            let
                state =
                    ctx.state

                t =
                    ctx.t

                totals =
                    info.totals

                stat tone count word =
                    if count == 0 then
                        Html.text ""

                    else
                        Html.span [ Internal.cls [ "klar-diff__stat", "klar-diff__stat--" ++ tone ] ]
                            [ Html.span [ ariaHidden ] [ Html.text (statMark tone ++ Format.int ctx.config.locale count) ]
                            , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (word count) ]
                            ]

                current =
                    ctx.current

                previous =
                    case current of
                        Just index ->
                            if index > 0 then
                                Just (index - 1)

                            else
                                Nothing

                        Nothing ->
                            Nothing

                next =
                    case current of
                        Just index ->
                            if index + 1 < ctx.changeCount then
                                Just (index + 1)

                            else
                                Nothing

                        Nothing ->
                            if ctx.changeCount > 0 then
                                Just 0

                            else
                                Nothing

                step label icon target =
                    Button.view
                        [ Button.small
                        , Button.ghost
                        , Button.icon icon
                        , Button.disabled (target == Nothing)
                        , case target of
                            Just index ->
                                Button.onClick (toMsg (goTo ctx index))

                            Nothing ->
                                Button.htmlAttrs []
                        ]
                        label

                layoutButton label isSplitChoice =
                    Button.view
                        [ Button.small
                        , Button.ghost
                        , Button.pressed (state.split == isSplitChoice)
                        , Button.onClick (toMsg (Env.SetSplit isSplitChoice))
                        ]
                        label

                hasChanges =
                    ctx.changeCount > 0
            in
            Html.div [ Internal.cls [ "klar-diff__toolbar" ] ]
                [ Html.div [ Internal.cls [ "klar-diff__stats" ] ]
                    [ stat "added" totals.added t.addedCount
                    , stat "removed" totals.removed t.removedCount
                    , stat "changed" totals.changed t.changedCount
                    ]
                , Html.div [ Internal.cls [ "klar-diff__tools" ] ]
                    [ if info.hasLayout then
                        Html.div
                            [ Internal.cls [ "klar-diff__layout" ]
                            , Attr.attribute "role" "group"
                            , Attr.attribute "aria-label" t.layout
                            ]
                            [ layoutButton t.unified False, layoutButton t.split True ]

                      else
                        Html.text ""
                    , if hasChanges then
                        Html.div [ Internal.cls [ "klar-diff__nav" ], Attr.attribute "role" "group", Attr.attribute "aria-label" t.stepThrough ]
                            [ Html.span [ Internal.cls [ "klar-diff__counter", "klar-tabular" ] ]
                                [ Html.text
                                    (case current of
                                        Just index ->
                                            t.changeOf (index + 1) ctx.changeCount

                                        Nothing ->
                                            t.changeCount ctx.changeCount
                                    )
                                ]
                            , step t.previousChange Icon.chevronUp previous
                            , step t.nextChange Icon.chevronDown next
                            ]

                      else
                        Html.text ""
                    ]
                ]


statMark : String -> String
statMark tone =
    case tone of
        "added" ->
            "+"

        "removed" ->
            "−"

        _ ->
            "~"


{-| "Differences in white space are ignored" and the like, so that a result that was
computed with an option is never taken for a full comparison.
-}
viewNotes : Ctx msg -> Notes -> Html msg
viewNotes ctx notes =
    let
        t =
            ctx.t

        items =
            List.filterMap identity
                [ if notes.ignoreWhitespace then
                    Just t.whitespaceIgnored

                  else
                    Nothing
                , if notes.ignoreCase then
                    Just t.caseIgnored

                  else
                    Nothing
                , if notes.lineEndsDiffer then
                    Just t.lineEndsDiffer

                  else
                    Nothing
                ]
    in
    if List.isEmpty items then
        Html.text ""

    else
        Html.ul [ Internal.cls [ "klar-diff__notes" ] ]
            (List.map (\item -> Html.li [ Internal.cls [ "klar-diff__note" ] ] [ Html.text item ]) items)


viewEmpty : Ctx msg -> Notes -> Html msg
viewEmpty ctx notes =
    Html.div [ Internal.cls [ "klar-diff__empty" ] ]
        [ Html.p [ Internal.cls [ "klar-diff__empty-text" ] ] [ Html.text ctx.t.noChanges ]
        , viewNotes ctx notes
        ]


viewSummary : Ctx msg -> Lines.Summary -> Html msg
viewSummary ctx summary =
    let
        t =
            ctx.t

        row label n =
            DescriptionList.text label (t.lineCount n)
    in
    Html.div [ Internal.cls [ "klar-diff__summary" ] ]
        [ QuietAlert.view { tone = Warning, icon = Icon.warning, title = Nothing, actions = [] }
            [ Html.text t.tooLarge ]
        , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.labelBeside, DescriptionList.bordered, DescriptionList.density Theme.Compact, DescriptionList.settings (Settings.withLocale ctx.config.locale Settings.default) ]
            [ row t.summaryOld summary.oldLines
            , row t.summaryNew summary.newLines
            , row t.summaryStart summary.sameAtStart
            , row t.summaryEnd summary.sameAtEnd
            , row t.summaryOnlyOld summary.onlyInOld
            , row t.summaryOnlyNew summary.onlyInNew
            ]
        , Html.p [ Internal.cls [ "klar-diff__summary-note" ] ] [ Html.text t.summaryNote ]
        ]


{-| The box that scrolls: sideways for long lines, and up and down when there is a
`maxHeight`. It is a tab stop with a name when it can scroll (a table of lines that
are not wrapped, wrapped lines with a `maxHeight`, a list of changes with a
`maxHeight`), so the arrow keys scroll it. In the viewer the table of lines is always
a tab stop, so that `n` and `p` can be reached with Tab; they go to the next and the
previous change while the focus is anywhere inside.
-}
scrollArea : Ctx msg -> String -> Bool -> List (Html msg) -> Html msg
scrollArea ctx label tabStop content =
    let
        state =
            ctx.state

        current =
            ctx.current

        keys =
            case ctx.toMsg of
                Just toMsg ->
                    List.filterMap identity
                        [ case current of
                            Just index ->
                                if index + 1 < ctx.changeCount then
                                    Just ( "n", toMsg (goTo ctx (index + 1)) )

                                else
                                    Nothing

                            Nothing ->
                                if ctx.changeCount > 0 then
                                    Just ( "n", toMsg (goTo ctx 0) )

                                else
                                    Nothing
                        , case current of
                            Just index ->
                                if index > 0 then
                                    Just ( "p", toMsg (goTo ctx (index - 1)) )

                                else
                                    Nothing

                            Nothing ->
                                Nothing
                        ]

                Nothing ->
                    []
    in
    Html.div
        ([ Internal.cls [ "klar-diff__scroll" ]
         , case ctx.config.maxHeight of
            Just pixels ->
                Internal.styleVars [ ( "max-height", Internal.px pixels ) ]

            Nothing ->
                Internal.noAttr
         ]
            ++ (if tabStop then
                    [ Attr.tabindex 0

                    -- the viewer is a landmark of the page; a static diff is one of many in
                    -- a list (an audit log), and fifty landmarks would flood the list of them
                    , Attr.attribute "role"
                        (if ctx.interactive then
                            "region"

                         else
                            "group"
                        )
                    , Attr.attribute "aria-label" label
                    ]
                        ++ (if ctx.interactive then
                                [ Internal.idAttr (state.id ++ "-scroll") ]

                            else
                                []
                           )

                else
                    []
               )
            ++ [ Internal.attrIf (not (List.isEmpty keys)) (Internal.onKeys keys) ]
        )
        content


viewFooter : Ctx msg -> Html msg
viewFooter ctx =
    case ctx.toMsg of
        Nothing ->
            -- a static view cannot show more: it says how many changes it left out
            if visibleChanges ctx < ctx.changeCount then
                Html.div [ Internal.cls [ "klar-diff__footer" ] ]
                    [ Html.span [ Internal.cls [ "klar-diff__footer-text", "klar-tabular" ] ]
                        [ Html.text (ctx.t.showing (visibleChanges ctx) ctx.changeCount) ]
                    ]

            else
                Html.text ""

        Just toMsg ->
            let
                visible =
                    visibleChanges ctx

                total =
                    ctx.changeCount

                t =
                    ctx.t

                step =
                    min (total - visible) ctx.config.maxChanges
            in
            if visible >= total then
                Html.text ""

            else
                Html.div [ Internal.cls [ "klar-diff__footer" ] ]
                    [ Html.span [ Internal.cls [ "klar-diff__footer-text", "klar-tabular" ] ] [ Html.text (t.showing visible total) ]
                    , Button.view
                        [ Button.small
                        , Button.ghost
                        , Button.onClick (toMsg (Env.ShowMore (visible + step) visible (keyAt ctx visible)))
                        ]
                        (t.showMore step)
                    , if total - visible <= 1000 && total - visible > step then
                        Button.view
                            [ Button.small
                            , Button.ghost
                            , Button.onClick (toMsg (Env.ShowMore total visible (keyAt ctx visible)))
                            ]
                            (t.showAll total)

                      else
                        Html.text ""
                    ]
