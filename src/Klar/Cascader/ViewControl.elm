module Klar.Cascader.ViewControl exposing (Shown(..), shownPath, viewControl)

{-| The closed field: the control that shows the chosen path.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar.Cascader.Cursor exposing (fromViewMove)
import Klar.Cascader.Ids exposing (popupId)
import Klar.Cascader.Layout exposing (shorten)
import Klar.Cascader.Types exposing (Action(..), Config, Data, Env, Move(..))
import Klar.Field as Field
import Klar.Field.Config as FieldConfig
import Klar.Internal as Internal
import Klar.Picking.Index as Index exposing (Index, Kids(..))
import Klar.Picking.Texts as Texts exposing (Texts)
import Klar.Picking.View as View
import Klar.Remote as Remote exposing (Remote(..))


{-| What the closed field shows for the chosen path.
-}
type Shown
    = Path (List String)
    | NotLoadedYet
    | LoadFailed
    | Unknown


shownPath : Config id msg -> Data id -> Maybe Shown
shownPath config data =
    case data.path of
        [] ->
            Nothing

        steps ->
            let
                remembered =
                    List.filterMap .label steps
            in
            -- the labels that the nodes have now win over the ones remembered
            -- when the path was chosen; only the nodes along the path are walked
            case Index.followPath (List.map .key steps) (Remote.withDefault [] config.nodes) of
                Just labels ->
                    Just (Path labels)

                Nothing ->
                    if List.length remembered == List.length steps then
                        Just (Path remembered)

                    else
                        case config.valueText of
                            Just toText ->
                                Just (Path (List.map (\s -> Maybe.withDefault (toText s.id) s.label) steps))

                            Nothing ->
                                case config.nodes of
                                    Loaded _ ->
                                        Just Unknown

                                    Failed _ ->
                                        Just LoadFailed

                                    _ ->
                                        Just NotLoadedYet


viewControl : (Action id -> msg) -> Config id msg -> Field.Config -> Texts -> Env id -> Data id -> Html msg
viewControl toMsg config field t env data =
    let
        interactive =
            not config.disabled && not config.readOnly

        shown =
            shownPath config data

        showClear =
            config.clearable && interactive && data.path /= []

        openMsg =
            toMsg (Open env "")

        typed =
            Just (\char -> toMsg (Open env char))

        triggerKeys =
            if interactive && not data.open then
                View.onTriggerKeys
                    ([ ( "Enter", openMsg ), ( " ", openMsg ), ( "ArrowDown", openMsg ), ( "ArrowUp", openMsg ) ]
                        ++ (if showClear then
                                [ ( "Backspace", toMsg Clear ), ( "Delete", toMsg Clear ) ]

                            else
                                []
                           )
                    )
                    typed

            else if interactive then
                View.onWindowKeys
                    { typed = \char -> toMsg (Open env char)
                    , backspace = toMsg (Backspace env)
                    , move = \move -> toMsg (Key env (fromViewMove move))
                    , close = toMsg Close
                    , leave = toMsg Dismiss
                    }

            else
                Internal.noAttr
    in
    Html.div
        [ Internal.cls
            [ "klar-input"
            , "klar-input--" ++ Internal.sizeSuffix config.size
            , "klar-select__control"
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
        , if interactive && data.open then
            -- a click on the field closes its open popup
            Events.onClick (toMsg Close)

          else if interactive then
            Events.onClick openMsg

          else
            Internal.noAttr
        , -- While the popup is open, a press on the field leaves focus in the
          -- search box, so the popup does not take it for focus leaving.
          Internal.attrIf (interactive && data.open) (Internal.onMouseDownPrevent (toMsg NoOp))
        ]
        [ Html.button
            (Field.controlAttributes field
                ++ [ Internal.cls [ "klar-select__trigger" ]
                   , Attr.type_ "button"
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
                   , case shown of
                        Just (Path labels) ->
                            Attr.title (String.join config.separator labels)

                        _ ->
                            Internal.noAttr
                   , triggerKeys
                   ]
            )
            (case shown of
                Just (Path labels) ->
                    [ Html.span [ Internal.cls [ "klar-select__value" ], Attr.attribute "aria-hidden" "true" ]
                        [ Html.text (shorten config.separator labels) ]
                    , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (String.join config.separator labels) ]
                    ]

                Just NotLoadedYet ->
                    [ Html.span [ Internal.cls [ "klar-select__value", "klar-select__value--unknown" ] ] [ Html.text t.loading ] ]

                Just LoadFailed ->
                    [ Html.span [ Internal.cls [ "klar-select__value", "klar-select__value--unknown" ] ] [ Html.text t.unavailable ] ]

                Just Unknown ->
                    [ Html.span [ Internal.cls [ "klar-select__value", "klar-select__value--unknown" ] ] [ Html.text t.unknownValue ] ]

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
