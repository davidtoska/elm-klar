module Klar.Transfer.View exposing (unknownLabel, viewButtons, viewLegend, viewLoading, viewPane, viewRearrange, viewRow)

{-| The markup of the transfer: legend, the two lists with their rows, and the buttons between them.

Not for application code.

-}

import Array exposing (Array)
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.Field as Field
import Klar.Field.Config as FieldConfig
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.ChoicePopup as ChoicePopup
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Picking.Texts as Texts exposing (Texts)
import Klar.Picking.View as View
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Search as Search
import Klar.Select exposing (Option)
import Klar.Select.Option as Option
import Klar.Transfer.Ids exposing (filterId, rowDomId)
import Klar.Transfer.Lists as Lists exposing (Chosen, PaneRow, Source)
import Klar.Transfer.Moves exposing (cursorIndex, enabledKeys, rowIsEnabled, rowsOf, shownMarked)
import Klar.Transfer.Types exposing (Action(..), Config, Data, Env, Move(..), RowConfig, Side(..), pick)
import Klar.VirtualList as VirtualList
import Set exposing (Set)


viewLegend : Field.Config -> Html msg
viewLegend field =
    case FieldConfig.label field of
        Just _ ->
            Html.legend
                [ Internal.cls
                    [ "klar-field__label"
                    , "klar-transfer__legend"
                    , if FieldConfig.isLabelHidden field then
                        "klar-sr-only"

                      else
                        ""
                    ]
                , Attr.id (Field.labelId field)
                ]
                (FieldConfig.viewLabel field
                    ++ [ Internal.viewIf (FieldConfig.isRequired field)
                            (Html.span [ Internal.cls [ "klar-field__required" ], Attr.attribute "aria-hidden" "true" ] [ Html.text "*" ])
                       , case ( FieldConfig.isRequired field, FieldConfig.optionalText field ) of
                            ( False, Just optional ) ->
                                Html.span [ Internal.cls [ "klar-field__optional" ] ] [ Html.text optional ]

                            _ ->
                                Html.text ""
                       ]
                )

        Nothing ->
            Html.text ""


viewPane : (Action id -> msg) -> Config id msg -> Texts -> Env id -> Data id -> Bool -> Side -> Html msg
viewPane toMsg config t env data interactive side =
    let
        title =
            pick side env.titles

        rows =
            rowsOf side data

        shownCount =
            Array.length rows

        enabledCount =
            rows |> Array.toList |> List.filter rowIsEnabled |> List.length

        markedCount =
            List.length (shownMarked side data)

        query =
            pick side data.queries

        filtering =
            not (List.isEmpty (Lists.filterWords query)) && not (side == Available && env.serverSearch)

        source =
            data.cache |> Maybe.map .source |> Maybe.withDefault Lists.emptySource

        paneTotal =
            case side of
                Available ->
                    Array.length source.items - List.length (List.filter (\c -> Dict.member c.key source.byKey) data.chosen)

                ChosenSide ->
                    List.length data.chosen

        count =
            if filtering then
                t.selectedOfFiltered markedCount shownCount paneTotal

            else
                t.selectedOf markedCount shownCount

        cursor =
            cursorIndex side data

        rc =
            { toMsg = toMsg
            , config = config
            , t = t
            , env = env
            , data = data
            , side = side
            , cursorKey = cursor |> Maybe.andThen (\i -> Array.get i rows) |> Maybe.map .key
            , interactive = interactive
            }

        cursorId =
            case cursor of
                Just i ->
                    let
                        ( from, to ) =
                            View.renderedRange { visibleRows = config.visibleRows, count = shownCount } (pick side data.lists)
                    in
                    if i >= from && i < to then
                        Just (rowDomId data.id side i)

                    else
                        Nothing

                Nothing ->
                    Nothing

        toward =
            case side of
                Available ->
                    "ArrowRight"

                ChosenSide ->
                    "ArrowLeft"

        -- the keys that only move the highlight work in a read-only field too
        navigation =
            [ ( "ArrowDown", toMsg (Key side env Down) )
            , ( "ArrowUp", toMsg (Key side env Up) )
            , ( "PageDown", toMsg (Key side env PageDown) )
            , ( "PageUp", toMsg (Key side env PageUp) )
            , ( "Home", toMsg (Key side env First) )
            , ( "End", toMsg (Key side env Last) )
            ]

        -- Mod is Ctrl, and Cmd on a Mac
        changes =
            [ ( "Shift+ArrowDown", toMsg (Key side env ExtendDown) )
            , ( "Shift+ArrowUp", toMsg (Key side env ExtendUp) )
            , ( " ", toMsg (Key side env ToggleMark) )
            , ( "Mod+a", toMsg (Key side env MarkEverything) )
            , ( "Mod+A", toMsg (Key side env MarkEverything) )
            , ( "Enter", toMsg (Key side env Enter) )
            , ( "Mod+" ++ toward, toMsg (Key side env Transfer) )
            , ( "Mod+Shift+" ++ toward, toMsg (Key side env TransferAll) )
            ]

        -- in the order of moving, Alt with the arrows moves items inside "Chosen"
        -- (not while its filter hides items that a step would jump over)
        rearranging =
            if side == ChosenSide && config.order == Lists.MovedOrder && not filtering then
                [ ( "Alt+ArrowUp", toMsg (Rearrange Lists.Up env) )
                , ( "Alt+ArrowDown", toMsg (Rearrange Lists.Down env) )
                ]

            else
                []

        keys =
            if interactive then
                View.onTriggerKeys (navigation ++ changes ++ rearranging) (Just (\char -> toMsg (Typed side env char)))

            else if not config.disabled then
                View.onTriggerKeys navigation (Just (\char -> toMsg (Typed side env char)))

            else
                Internal.noAttr

        body =
            case ( side, config.items ) of
                ( Available, Failed problem ) ->
                    View.viewFailure
                        { locale = config.locale
                        , onRetry = config.onRetry

                        -- the button goes away when the items load again: focus
                        -- goes to the filter box, which stays
                        , refocus = toMsg (FocusFilter Available)
                        , leave = toMsg NoOp
                        , noop = toMsg NoOp
                        }
                        problem

                ( Available, Loading ) ->
                    viewLoading t

                ( Available, NotAsked ) ->
                    viewLoading t

                _ ->
                    -- the list is always there, also with no rows, so that keyboard
                    -- focus in it survives moving the last item to the other list;
                    -- and the same elements while the items are fresh, refreshed or
                    -- old, so that focus survives a refresh too
                    Html.div
                        (case side of
                            Available ->
                                [ Internal.cls [ Freshness.className config.freshness ], Freshness.busyAttr config.freshness ]

                            ChosenSide ->
                                []
                        )
                        [ case side of
                            Available ->
                                -- a retry sends focus to the filter box, which
                                -- stays, before the button goes away
                                View.viewNotice
                                    { locale = config.locale
                                    , settings = config.settings
                                    , onRetry = config.onRetry
                                    , refocus = toMsg (FocusFilter Available)
                                    , leave = Nothing
                                    , noop = toMsg NoOp
                                    }
                                    config.freshness

                            ChosenSide ->
                                Html.text ""
                        , VirtualList.view (ListMsg side >> toMsg)
                            [ VirtualList.rowHeight View.rowHeight
                            , VirtualList.overscan View.overscan
                            , VirtualList.height (config.visibleRows * View.rowHeight)
                            , VirtualList.htmlAttrs
                                [ Internal.cls [ "klar-select__list", "klar-transfer__list" ]
                                , Attr.attribute "role" "listbox"
                                , Attr.attribute "aria-multiselectable" "true"
                                , Attr.attribute "aria-label" title
                                , Attr.tabindex 0
                                , Internal.attrIf config.disabled (Attr.attribute "aria-disabled" "true")
                                , Internal.attrIf (config.readOnly && not config.disabled) (Attr.attribute "aria-readonly" "true")
                                , Internal.attrMaybe (Attr.attribute "aria-activedescendant") cursorId
                                , keys
                                ]
                            ]
                            { items = rows, viewRow = viewRow rc }
                            (pick side data.lists)
                        , if shownCount == 0 then
                            View.viewEmpty
                                (if filtering then
                                    Icon.search

                                 else
                                    Icon.inbox
                                )
                                (if filtering then
                                    t.noMatches

                                 else
                                    t.noItems
                                )
                                Nothing

                          else
                            Html.text ""
                        ]

        allMarked =
            enabledCount > 0 && markedCount == enabledCount
    in
    Html.div [ Internal.cls [ "klar-transfer__pane" ] ]
        [ Html.div [ Internal.cls [ "klar-transfer__head" ] ]
            [ Checkbox.view
                [ Checkbox.ariaLabel (t.selectAllIn title)
                , Checkbox.checked allMarked
                , Checkbox.indeterminate (markedCount > 0 && not allMarked)
                , Checkbox.disabled (not interactive || enabledCount == 0)
                , Checkbox.onCheck (MarkAll side env >> toMsg)
                ]
            , Html.span [ Internal.cls [ "klar-transfer__title" ] ] [ Html.text title ]
            , Html.span [ Internal.cls [ "klar-transfer__count", "klar-tabular" ] ] [ Html.text count ]
            , if side == ChosenSide && config.order == Lists.MovedOrder then
                -- the buttons move the marked items: without a mark the cursor
                -- they would move is not to be seen, and a filter hides items
                -- that a step would jump over
                viewRearrange toMsg t env interactive (markedCount > 0 && not filtering)

              else
                Html.text ""
            ]
        , Html.div [ Internal.cls [ "klar-select__search", "klar-transfer__filter" ] ]
            [ Html.span [ Internal.cls [ "klar-select__search-icon" ] ] [ Icon.view Icon.search ]
            , Html.input
                [ Internal.cls [ "klar-select__search-input" ]
                , Attr.id (filterId data.id side)
                , Attr.type_ "text"
                , Attr.value query
                , Attr.placeholder t.filterPlaceholder
                , Attr.attribute "aria-label" (t.filterLabel title)
                , Attr.attribute "autocomplete" "off"
                , Attr.spellcheck False
                , Attr.disabled config.disabled
                , Events.onInput (QueryChanged side env >> toMsg)

                -- Enter never submits a surrounding form: it goes on to the list
                , View.onKeydown
                    { handled = [ ( "Enter", toMsg (FocusList side) ), ( "ArrowDown", toMsg (FocusList side) ) ]
                    , passive = []
                    }
                ]
                []
            , if query /= "" then
                Html.button
                    [ Internal.cls [ "klar-input__clear" ]
                    , Attr.type_ "button"
                    , Attr.attribute "aria-label" t.clearQuery
                    , Attr.title t.clearQuery
                    , Events.onClick (toMsg (QueryChanged side env ""))
                    ]
                    [ Icon.view Icon.close ]

              else
                Html.text ""
            ]
        , Html.div [ Internal.cls [ "klar-transfer__body" ] ] [ body ]
        ]


{-| The buttons that move the marked items (or the highlighted one) inside
"Chosen", in the order of moving.
-}
viewRearrange : (Action id -> msg) -> Texts -> Env id -> Bool -> Bool -> Html msg
viewRearrange toMsg t env interactive available =
    let
        button icon labelText placement =
            Button.iconOnly
                [ Button.small
                , Button.ghost
                , Button.ariaDisabled (not (interactive && available))
                , Button.onClick (toMsg (Rearrange placement env))
                , Button.htmlAttrs [ Internal.onMouseDownPrevent (toMsg NoOp) ]
                ]
                icon
                labelText
    in
    Html.span [ Internal.cls [ "klar-transfer__rearrange" ] ]
        [ button Icon.chevronsUp t.moveToTop Lists.ToTop
        , button Icon.chevronUp t.moveUp Lists.Up
        , button Icon.chevronDown t.moveDown Lists.Down
        , button Icon.chevronsDown t.moveToBottom Lists.ToBottom
        ]


viewLoading : Texts -> Html msg
viewLoading t =
    Html.div [ Attr.attribute "aria-busy" "true" ]
        [ View.viewSkeleton 5
        , ChoicePopup.viewFooterQuiet t.loading []
        ]


unknownLabel : Config id msg -> Texts -> PaneRow id -> String
unknownLabel config t row =
    if Option.label row.option /= "" then
        Option.label row.option

    else
        case config.valueText of
            Just toText ->
                toText (Option.value row.option)

            Nothing ->
                case config.items of
                    Loaded _ ->
                        t.unknownValue

                    Failed _ ->
                        t.unavailable

                    _ ->
                        t.loading


viewRow : RowConfig id msg -> Int -> PaneRow id -> Html msg
viewRow rc index row =
    let
        marks =
            pick rc.side rc.data.marks

        isMarked =
            Set.member row.key marks

        isCursor =
            rc.cursorKey == Just row.key

        disabledRow =
            Option.isDisabled row.option

        query =
            pick rc.side rc.data.queries

        count =
            Array.length (rowsOf rc.side rc.data)

        text =
            if row.known then
                Option.label row.option

            else
                unknownLabel rc.config rc.t row

        tooltip =
            case Option.description row.option of
                Just description ->
                    text ++ " – " ++ description

                Nothing ->
                    text

        clickMsg shift =
            rc.toMsg (Mark rc.side rc.env row.key shift)
    in
    Html.div
        ([ Internal.cls
            [ "klar-select__option"
            , "klar-transfer__row"
            , if isCursor then
                "klar-select__option--highlighted"

              else
                ""
            , if isMarked then
                "klar-transfer__row--marked"

              else
                ""
            , if disabledRow then
                "klar-select__option--disabled"

              else
                ""
            , if row.known then
                ""

              else
                "klar-transfer__row--unknown"
            ]
         , Attr.id (rowDomId rc.data.id rc.side index)
         , Attr.attribute "role" "option"
         , Attr.attribute "aria-selected"
            (if isMarked then
                "true"

             else
                "false"
            )
         , Internal.attrIf disabledRow (Attr.attribute "aria-disabled" "true")
         , Attr.attribute "aria-posinset" (String.fromInt (index + 1))
         , Attr.attribute "aria-setsize" (String.fromInt count)
         , Attr.title
            (if disabledRow && rc.side == ChosenSide then
                tooltip ++ " (" ++ rc.t.lockedItem ++ ")"

             else
                tooltip
            )
         ]
            ++ (if rc.interactive && not disabledRow then
                    [ Event.on "click" (Decode.map clickMsg (Decode.oneOf [ Decode.field "shiftKey" Decode.bool, Decode.succeed False ]))
                    , Event.on "dblclick" (Decode.succeed (rc.toMsg (MoveOne rc.side rc.env row.key)))
                    ]

                else
                    []
               )
        )
        [ Html.span [ Internal.cls [ "klar-select__checkbox" ], Attr.attribute "aria-hidden" "true" ]
            [ Checkbox.view [ Checkbox.checked isMarked, Checkbox.disabled disabledRow ] ]
        , Internal.viewMaybe (\icon -> Html.span [ Internal.cls [ "klar-select__option-icon" ] ] [ Icon.view icon ]) (Option.icon row.option)
        , Html.span [ Internal.cls [ "klar-select__option-label" ] ]
            (if row.known then
                Search.highlight query text

             else
                [ Html.text text ]
            )
        , Internal.viewMaybe
            (\description -> Html.span [ Internal.cls [ "klar-select__option-description" ] ] [ Html.text description ])
            (Option.description row.option)
        ]


viewButtons : (Action id -> msg) -> Config id msg -> Texts -> Env id -> Data id -> Bool -> Html msg
viewButtons toMsg _ t env data interactive =
    let
        marked side =
            not (List.isEmpty (shownMarked side data))

        movable side =
            not (List.isEmpty (enabledKeys side data))

        button icon labelText msg available =
            Button.iconOnly
                [ Button.small
                , Button.secondary
                , Button.ariaDisabled (not (interactive && available))
                , Button.onClick msg
                , Button.htmlAttrs [ Internal.onMouseDownPrevent (toMsg NoOp) ]
                ]
                icon
                labelText
    in
    Html.div [ Internal.cls [ "klar-transfer__buttons" ] ]
        [ button Icon.chevronRight (t.moveSelected env.titles.chosen) (toMsg (MoveMarked Available env)) (marked Available)
        , button Icon.chevronsRight (t.moveAll env.titles.chosen) (toMsg (MoveEverything Available env)) (movable Available)
        , button Icon.chevronLeft (t.moveSelected env.titles.available) (toMsg (MoveMarked ChosenSide env)) (marked ChosenSide)
        , button Icon.chevronsLeft (t.moveAll env.titles.available) (toMsg (MoveEverything ChosenSide env)) (movable ChosenSide)
        ]
