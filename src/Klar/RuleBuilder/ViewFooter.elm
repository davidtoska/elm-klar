module Klar.RuleBuilder.ViewFooter exposing (viewFooter)

{-| The footer: summary, toolbar, count, and the JSON and import panels.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Rule as Rule exposing (Rule(..))
import Klar.RuleBuilder.Count as Count
import Klar.RuleBuilder.DomIds exposing (clearDomId, importButtonDomId, importDomId, importPanelDomId, jsonDomId, undoDomId)
import Klar.RuleBuilder.Texts exposing (Texts)
import Klar.RuleBuilder.Tree exposing (childrenOf, hasComplete)
import Klar.RuleBuilder.Types exposing (Action(..), Config, Ctx, ImportProblem(..), Panel(..), UndoReason(..))


{-| The summary sentence; a rule with no complete condition reads the
application's `emptyText` in place of "All rows" when it gave one.
-}
sentence : Config row msg -> Rule -> String
sentence config rule =
    case config.emptyText of
        Just text ->
            if hasComplete config.fields rule then
                Rule.describe config.locale config.fields rule

            else
                text

        Nothing ->
            Rule.describe config.locale config.fields rule


viewFooter : Ctx row msg -> Html msg
viewFooter ctx =
    let
        t =
            ctx.texts

        s =
            ctx.state

        config =
            ctx.config

        isEmpty =
            List.isEmpty (childrenOf s.rule)
    in
    Html.div [ Internal.cls [ "klar-rules__footer" ] ]
        [ Html.div [ Internal.cls [ "klar-rules__summary" ] ]
            [ Html.span [ Internal.cls [ "klar-rules__summary-icon" ] ] [ Icon.view Icon.filter ]
            , Html.p [ Internal.cls [ "klar-rules__sentence" ] ]
                [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (t.summary ++ ": ") ]
                , Html.text (sentence config s.rule)
                ]
            , viewCount ctx
            ]
        , Html.div [ Internal.cls [ "klar-rules__toolbar" ] ]
            (List.concat
                [ [ Button.view
                        [ Button.ghost
                        , Button.small
                        , Button.icon Icon.refresh
                        , Button.id (clearDomId s.id)
                        , Button.disabled isEmpty
                        , Button.onClick (ctx.toMsg ClearClicked)
                        ]
                        t.reset
                  ]
                , if config.json then
                    [ Button.view
                        [ Button.ghost
                        , Button.small
                        , Button.icon Icon.code
                        , Button.expanded (s.panel == JsonPanel)

                        -- the panel is only in the page while it is open
                        , Button.htmlAttrs [ Internal.attrIf (s.panel == JsonPanel) (Attr.attribute "aria-controls" (jsonDomId s.id)) ]
                        , Button.onClick (ctx.toMsg (PanelToggled JsonPanel))
                        ]
                        (if s.panel == JsonPanel then
                            t.hideJson

                         else
                            t.showJson
                        )
                    ]

                  else
                    []
                , if config.importJson then
                    [ Button.view
                        [ Button.ghost
                        , Button.small
                        , Button.icon Icon.upload
                        , Button.id (importButtonDomId s.id)
                        , Button.expanded (s.panel == ImportPanel)
                        , Button.htmlAttrs [ Internal.attrIf (s.panel == ImportPanel) (Attr.attribute "aria-controls" (importPanelDomId s.id)) ]
                        , Button.onClick (ctx.toMsg (PanelToggled ImportPanel))
                        ]
                        t.importJson
                    ]

                  else
                    []
                , config.actions
                , [ Html.span [ Internal.cls [ "klar-rules__undo" ], Attr.attribute "role" "status" ]
                        (case s.undo of
                            Just undo ->
                                [ Html.span [] [ Html.text (undoText t undo.reason) ]
                                , Button.view
                                    [ Button.link
                                    , Button.id (undoDomId s.id)
                                    , Button.onClick (ctx.toMsg UndoClicked)
                                    ]
                                    t.undo
                                ]

                            Nothing ->
                                []
                        )
                  ]
                ]
            )
        , case s.panel of
            JsonPanel ->
                if config.json then
                    viewJson ctx

                else
                    Html.text ""

            ImportPanel ->
                if config.importJson then
                    viewImport ctx

                else
                    Html.text ""

            NoPanel ->
                Html.text ""
        ]


viewCount : Ctx row msg -> Html msg
viewCount ctx =
    Count.view
        { locale = ctx.config.locale
        , count = ctx.config.matchCount
        , total = ctx.config.totalCount
        , onRetry = ctx.config.onRetry
        , retryId = ctx.state.id ++ "-count-retry"
        , classes = [ "klar-rules__matches" ]
        }


undoText : Texts -> UndoReason -> String
undoText t reason =
    case reason of
        RemovedCondition ->
            t.removedRule

        RemovedGroup ->
            t.removedGroup

        ClearedAll ->
            t.cleared

        ImportedRule ->
            t.imported


viewJson : Ctx row msg -> Html msg
viewJson ctx =
    let
        text =
            Encode.encode 2 (Rule.encode ctx.state.rule)
    in
    Html.div [ Internal.cls [ "klar-rules__panel" ] ]
        [ Html.div [ Internal.cls [ "klar-rules__panel-head" ] ]
            [ Html.span [ Internal.cls [ "klar-rules__panel-title" ] ] [ Html.text "JSON" ]
            , Button.view
                [ Button.ghost
                , Button.small
                , Button.icon Icon.download
                , Button.onClick (ctx.toMsg (DownloadClicked ctx.texts.fileName))
                ]
                ctx.texts.download
            ]
        , Html.pre
            [ Internal.cls [ "klar-rules__json" ]
            , Attr.id (jsonDomId ctx.state.id)
            , Attr.tabindex 0
            , Attr.attribute "aria-label" "JSON"
            ]
            [ Html.code [] [ Html.text text ] ]
        ]


viewImport : Ctx row msg -> Html msg
viewImport ctx =
    let
        t =
            ctx.texts

        s =
            ctx.state

        problemId =
            importDomId s.id ++ "-error"
    in
    Html.div [ Internal.cls [ "klar-rules__panel" ], Attr.id (importPanelDomId s.id) ]
        [ Html.label [ Internal.cls [ "klar-field__label" ], Attr.for (importDomId s.id) ] [ Html.text t.importLabel ]
        , Html.textarea
            [ Internal.cls
                [ "klar-rules__import"
                , if s.importProblem /= Nothing then
                    "klar-rules__import--invalid"

                  else
                    ""
                ]
            , Attr.id (importDomId s.id)
            , Attr.value s.importText
            , Attr.rows 6
            , Attr.spellcheck False
            , Attr.placeholder "{ \"type\": \"group\", \"combinator\": \"all\", \"children\": [ ... ] }"
            , Events.onInput (\text -> ctx.toMsg (ImportTyped text))
            , Internal.attrIf (s.importProblem /= Nothing) (Attr.attribute "aria-invalid" "true")
            , Internal.attrIf (s.importProblem /= Nothing) (Attr.attribute "aria-describedby" problemId)
            ]
            []
        , case s.importProblem of
            Just problem ->
                Html.p [ Internal.cls [ "klar-rules__issue" ], Attr.id problemId ]
                    [ Icon.sized Icon.Small Icon.errorCircle
                    , Html.span []
                        [ Html.text
                            (case problem of
                                NotJson ->
                                    t.notJson

                                NotARule ->
                                    t.notARule

                                TooDeep depth limit ->
                                    t.tooDeep depth limit

                                Negated ->
                                    t.negated
                            )
                        ]
                    ]

            Nothing ->
                Html.p [ Internal.cls [ "klar-rules__hint" ] ] [ Html.text t.importHint ]
        , Html.div [ Internal.cls [ "klar-rules__panel-actions" ] ]
            [ Button.view [ Button.primary, Button.small, Button.onClick (ctx.toMsg (ImportApplied { maxDepth = ctx.config.maxDepth, negation = ctx.config.negation })) ] t.apply
            , Button.view [ Button.small, Button.onClick (ctx.toMsg (PanelToggled ImportPanel)) ] t.cancel
            ]
        ]
