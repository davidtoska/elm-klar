module Klar.TreeSelect.ViewControl exposing (viewControl)

{-| The closed field: the button, or the chips of a multiple field.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode
import Klar.Field as Field
import Klar.Field.Config as FieldConfig
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Picking.Index as Index
import Klar.Picking.Texts exposing (Texts)
import Klar.Picking.View as View
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Settings as Settings
import Klar.Tag as Tag
import Klar.Theme exposing (Size(..), Tone(..))
import Klar.TreeSelect.Config exposing (Config)
import Klar.TreeSelect.Types exposing (Action(..), Chosen, Data, Env, Move(..), popupId)
import Set


{-| What the closed field shows for a chosen node.
-}
type Shown
    = Labelled String
    | NotLoadedYet
    | LoadFailed
    | Unknown


shownFor : Config id msg -> Dict String String -> List ( String, Chosen id ) -> List ( String, Chosen id, Shown )
shownFor config fresh chosen =
    let
        unlabelled c =
            case config.nodes of
                Loaded _ ->
                    case config.valueText of
                        Just toText ->
                            Labelled (toText c.id)

                        Nothing ->
                            Unknown

                Failed _ ->
                    LoadFailed

                _ ->
                    NotLoadedYet

        labelOf ( key, c ) =
            -- the label that the nodes have now wins over the one remembered when
            -- the node was chosen (the application may have renamed it)
            case firstOf [ Dict.get key fresh, c.label ] of
                Just text ->
                    Labelled text

                Nothing ->
                    unlabelled c
    in
    List.map (\entry -> ( Tuple.first entry, Tuple.second entry, labelOf entry )) chosen


firstOf : List (Maybe a) -> Maybe a
firstOf options =
    case options of
        [] ->
            Nothing

        (Just found) :: _ ->
            Just found

        Nothing :: rest ->
            firstOf rest


shownText : Texts -> Shown -> String
shownText t shown =
    case shown of
        Labelled text ->
            text

        NotLoadedYet ->
            t.loading

        LoadFailed ->
            t.unavailable

        Unknown ->
            t.unknownValue


{-| The chosen nodes in the order they were chosen, each with what the field
shows for it. The label is the one that the nodes you give have now (the
application may have renamed a node since it was chosen): from the index when the
field has one of exactly these nodes, otherwise by one walk of the tree that
stops when everything is found. A field that has never seen the nodes (no popup
was open) shows the label it remembers, and walks the tree only for a node it has
no label for.
-}
resolveChosen : Config id msg -> Data id -> Int -> List ( String, Chosen id, Shown )
resolveChosen config data limit =
    let
        shown =
            Dict.toList data.chosen |> List.sortBy (Tuple.second >> .order) |> List.take limit

        nodes_ =
            Remote.withDefault [] config.nodes

        wanted =
            shown |> List.map Tuple.first |> Set.fromList

        unlabelled =
            shown
                |> List.filter (\( _, c ) -> c.label == Nothing)
                |> List.map Tuple.first
                |> Set.fromList

        fresh =
            case data.cache of
                Just cache ->
                    if config.sameNodes then
                        wanted
                            |> Set.toList
                            |> List.filterMap (\key -> Index.get key cache.index |> Maybe.map (\entry -> ( key, entry.label )))
                            |> Dict.fromList

                    else
                        Index.findLabels wanted nodes_

                Nothing ->
                    Index.findLabels unlabelled nodes_
    in
    shownFor config fresh shown


{-| The path to a chosen node as a tooltip (several nodes can have the same
label), when the field has an index of the nodes you give.
-}
pathOf : Config id msg -> Data id -> String -> Maybe String
pathOf config data key =
    case data.cache of
        Just cache ->
            if config.sameNodes then
                case Index.labelPath key cache.index of
                    [] ->
                        Nothing

                    path ->
                        Just (String.join " / " path)

            else
                Nothing

        Nothing ->
            Nothing


viewControl : (Action id -> msg) -> Config id msg -> Field.Config -> Texts -> Env id -> Data id -> Html msg
viewControl toMsg config field t env data =
    let
        interactive =
            not config.disabled && not config.readOnly

        count =
            Dict.size data.chosen

        openMsg =
            toMsg (Open env "")

        showClear =
            config.clearable && interactive && count > 0

        typed =
            Just (\char -> toMsg (Open env char))

        triggerKeys =
            if interactive && not data.open then
                View.onTriggerKeys
                    ([ ( "Enter", openMsg ), ( " ", openMsg ), ( "ArrowDown", openMsg ), ( "ArrowUp", openMsg ) ]
                        ++ (if count > 0 && data.multiple then
                                [ ( "Backspace", toMsg RemoveLast ) ]

                            else if showClear then
                                [ ( "Backspace", toMsg Clear ), ( "Delete", toMsg Clear ) ]

                            else
                                []
                           )
                    )
                    typed

            else if interactive then
                -- keys typed after the popup opened but before focus reached its
                -- search box still belong to the search
                View.onWindowKeys
                    { typed = \char -> toMsg (Open env char)
                    , backspace = toMsg (Backspace env)
                    , move = \move -> toMsg (Key env (fromViewMove move))
                    , close = toMsg Close
                    , leave = toMsg Dismiss
                    }

            else
                Internal.noAttr

        triggerAttributes extra =
            Field.controlAttributes field
                ++ [ Attr.type_ "button"
                   , Attr.attribute "role" "combobox"
                   , Attr.attribute "aria-haspopup" "tree"
                   , Attr.attribute "aria-expanded"
                        (if data.open && interactive then
                            "true"

                         else
                            "false"
                        )
                   , Internal.attrIf (data.open && interactive) (Attr.attribute "aria-controls" (popupId data.id))
                   , Attr.disabled config.disabled
                   , Internal.attrIf config.readOnly (Attr.attribute "aria-readonly" "true")
                   , triggerKeys
                   ]
                ++ extra

        controlClasses =
            [ "klar-input"
            , "klar-input--" ++ Internal.sizeSuffix config.size
            , "klar-select__control"
            , if data.multiple then
                "klar-select__control--multi"

              else
                ""
            , if FieldConfig.error field /= Nothing then
                "klar-input--invalid"

              else
                ""
            , if config.disabled then
                "klar-input--disabled"

              else
                ""
            , if config.readOnly then
                "klar-input--readonly"

              else
                ""
            ]
    in
    if data.multiple then
        viewMultipleControl toMsg config t data controlClasses triggerAttributes openMsg showClear interactive

    else
        let
            shown =
                resolveChosen config data 1 |> List.head
        in
        Html.div
            (Internal.cls controlClasses :: pressWhileOpen toMsg interactive data.open openMsg)
            [ Html.button
                (triggerAttributes
                    [ Internal.cls [ "klar-select__trigger" ]
                    , case shown of
                        Just ( _, _, Labelled text ) ->
                            Attr.title (pathTitle data text)

                        _ ->
                            Internal.noAttr
                    ]
                )
                (case shown of
                    Just ( _, _, status ) ->
                        [ Html.span
                            [ Internal.cls
                                (case status of
                                    Labelled _ ->
                                        [ "klar-select__value" ]

                                    _ ->
                                        [ "klar-select__value", "klar-select__value--unknown" ]
                                )
                            ]
                            [ Html.text (shownText t status) ]
                        ]

                    Nothing ->
                        [ Html.span [ Internal.cls [ "klar-select__placeholder" ] ]
                            [ Html.text (Maybe.withDefault t.placeholder config.placeholder) ]
                        ]
                )
            , if showClear then
                View.viewClearButton t.clearSelection (toMsg Clear)

              else
                Html.text ""
            , if config.readOnly then
                Html.text ""

              else
                View.viewChevron
            ]


{-| The tooltip of a single field: the path to the node, when the component knows
the tree.
-}
pathTitle : Data id -> String -> String
pathTitle data text =
    case ( Dict.keys data.chosen, data.cache ) of
        ( key :: _, Just cache ) ->
            case Index.labelPath key cache.index of
                [] ->
                    text

                path ->
                    String.join " / " path

        _ ->
            text


fromViewMove : View.Move -> Move
fromViewMove move =
    case move of
        View.MoveDown ->
            Down

        View.MoveUp ->
            Up

        View.MovePageDown ->
            PageDown

        View.MovePageUp ->
            PageUp

        View.MoveFirst ->
            First

        View.MoveLast ->
            Last

        View.MoveChoose ->
            Enter


{-| The press on a single field: a click opens the popup, or closes it while it
is open.
-}
pressWhileOpen : (Action id -> msg) -> Bool -> Bool -> msg -> List (Html.Attribute msg)
pressWhileOpen toMsg interactive open openMsg =
    (if interactive && open then
        Events.onClick (toMsg Close)

     else if interactive then
        Events.onClick openMsg

     else
        Internal.noAttr
    )
        :: holdWhileOpen toMsg interactive open


{-| While the popup is open, a press on the field (or a chip's ×) leaves focus in
the search box, so the popup does not take it for focus leaving.
-}
holdWhileOpen : (Action id -> msg) -> Bool -> Bool -> List (Html.Attribute msg)
holdWhileOpen toMsg interactive open =
    [ Internal.attrIf (interactive && open) (Internal.onMouseDownPrevent (toMsg NoOp)) ]


{-| A click that started on a chip's remove button must not open the popup.
-}
fromRemoveButton : Decode.Decoder Bool
fromRemoveButton =
    let
        hasClass path =
            Decode.oneOf
                [ Decode.at (path ++ [ "className" ]) Decode.string |> Decode.map (String.contains "klar-tag__remove")
                , Decode.succeed False
                ]
    in
    Decode.map2 (||) (hasClass [ "target" ]) (hasClass [ "target", "parentElement" ])


viewMultipleControl :
    (Action id -> msg)
    -> Config id msg
    -> Texts
    -> Data id
    -> List String
    -> (List (Html.Attribute msg) -> List (Html.Attribute msg))
    -> msg
    -> Bool
    -> Bool
    -> Html msg
viewMultipleControl toMsg config t data controlClasses triggerAttributes openMsg showClear interactive =
    let
        count =
            Dict.size data.chosen

        chipLimit =
            config.maxVisibleChips

        asChips =
            count <= chipLimit

        resolved =
            resolveChosen config data (min count (max chipLimit 10))

        tagSize =
            if config.size == Small then
                Small

            else
                Medium

        chip ( key, _, status ) =
            case status of
                Labelled text ->
                    Html.span [ Internal.cls [ "klar-select__chip" ], Attr.title (Maybe.withDefault text (pathOf config data key)) ]
                        [ Tag.view
                            ([ Tag.size tagSize, Tag.settings (Settings.withLocale config.locale Settings.default) ]
                                ++ (if interactive then
                                        [ Tag.onRemove (toMsg (Remove key)) ]

                                    else
                                        []
                                   )
                            )
                            text
                        ]

                _ ->
                    Html.span [ Internal.cls [ "klar-select__chip", "klar-select__chip--unknown" ] ]
                        [ Tag.view [ Tag.size tagSize, Tag.outline, Tag.settings (Settings.withLocale config.locale Settings.default) ] (shownText t status) ]

        -- the same chip as a Tag draws, with a remove button that is named for
        -- what it does ("Clear the selection"), not "Remove 40 selected"
        summaryChip =
            Html.span [ Internal.cls [ "klar-select__chip" ] ]
                [ Html.span
                    [ Internal.cls
                        [ "klar-tag"
                        , "klar-tag--" ++ Internal.toneSuffix Neutral
                        , "klar-tag--" ++ Internal.sizeSuffix tagSize
                        ]
                    ]
                    [ Html.span [ Internal.cls [ "klar-tag__label" ] ] [ Html.text (t.selected count) ]
                    , if interactive then
                        Html.button
                            [ Internal.cls [ "klar-tag__remove" ]
                            , Attr.type_ "button"
                            , Attr.attribute "aria-label" t.clearChosen
                            , Attr.title t.clearChosen
                            , Events.onClick (toMsg Clear)
                            ]
                            [ Icon.sized Icon.ExtraSmall Icon.close ]

                      else
                        Html.text ""
                    ]
                ]

        summary =
            if count == 0 then
                Maybe.withDefault t.placeholder config.placeholder

            else
                t.selected count
                    ++ ": "
                    ++ String.join ", " (List.map (\( _, _, status ) -> shownText t status) (List.take 10 resolved))
                    ++ (if count > 10 then
                            ", …"

                        else
                            ""
                       )
    in
    Html.div
        (Internal.cls controlClasses
            :: (if interactive then
                    Event.on "click"
                        (fromRemoveButton
                            |> Decode.andThen
                                (\isRemove ->
                                    if isRemove then
                                        Decode.fail "chip removed"

                                    else if data.open then
                                        -- a click on the field closes its open popup
                                        Decode.succeed (toMsg Close)

                                    else
                                        Decode.succeed openMsg
                                )
                        )

                else
                    Internal.noAttr
               )
            :: holdWhileOpen toMsg interactive data.open
        )
        [ Html.button
            (triggerAttributes [ Internal.cls [ "klar-select__trigger", "klar-select__trigger--overlay" ] ])
            [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text summary ] ]
        , Html.div [ Internal.cls [ "klar-select__chips" ] ]
            (if count == 0 then
                [ Html.span [ Internal.cls [ "klar-select__placeholder" ], Attr.attribute "aria-hidden" "true" ]
                    [ Html.text (Maybe.withDefault t.placeholder config.placeholder) ]
                ]

             else if asChips then
                List.map chip resolved

             else
                [ summaryChip ]
            )
        , if showClear && asChips then
            View.viewClearButton t.clearAll (toMsg Clear)

          else
            Html.text ""
        , if config.readOnly then
            Html.text ""

          else
            View.viewChevron
        ]
