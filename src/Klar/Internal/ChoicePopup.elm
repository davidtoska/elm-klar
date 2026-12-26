module Klar.Internal.ChoicePopup exposing
    ( focusRevealing
    , holdSearchFocus
    , listOpenInside
    , onFocusLeave
    , retryFor
    , search
    , viewChevron
    , viewClearButton
    , viewEmpty
    , viewFooter
    , viewFooterQuiet
    , viewLayer
    , viewSkeleton
    , viewStatus
    )

{-| Shared DOM primitives for list and tree pickers. The callers own their
selection, keyboard decoders, ARIA targets and freshness regions. Search input
attributes retain the caller's order and popup semantics; the surrounding DOM
stays stable while loading and retry controls change.
-}

import Browser.Dom as Dom
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Internal.Escape as Escape
import Klar.Internal.Event as Event
import Klar.Overlay.Focus as Focus
import Klar.Remote as Remote
import Klar.Skeleton as Skeleton
import Klar.Spinner as Spinner
import Task


{-| The layer of a combobox list (Select, MultiSelect, TreeSelect, Cascader): the
pass-through variant `klar-layer klar-layer--through`. It takes no pointer events (only
the popup does) and no click, so a press outside the list reaches its target: one click
on Save in the footer of a drawer closes the list and saves. The list closes when focus
leaves the field and the list (`onFocusLeave` on the wrapper of the field with this `id`).
`keys` (the Escape of the list) stay on the layer. Focus that was dropped because its element
went away is `lost` (`Focus.strayed`): it goes back to the search box.

On a touch screen (`hover: none` and `pointer: coarse`, see `Css.Base`) the layer takes
the tap again and sends `dismiss`: iOS does not take focus from the search box on a tap
on a bare area, so focus alone would never close the list. A mouse never reaches this
click (the layer has no pointer events).

Menus, popovers and date pickers keep their own modal layer, which swallows the press.
A modal layer that can hold a combobox (Modal, Popover, FilterBar) checks
`listOpenInside` first, so one press outside closes only the list.

-}
viewLayer : { id : String, keys : Html.Attribute msg, dismiss : msg, lost : msg } -> Html msg -> Html msg
viewLayer options popup =
    Html.div
        [ Internal.cls [ "klar-layer", "klar-layer--through" ]
        , Events.onClick options.dismiss
        , options.keys
        ]
        [ popup, Focus.strayed (anchorId options.id) { lost = options.lost, left = options.dismiss } ]


{-| Whether focus (`target.ownerDocument.activeElement` of the event) is in the open
list of a combobox (`klar-layer--through`). The modal layer of a popup that holds a
combobox reads it on the press: while the list is open, the press keeps focus where it
is (`mousedown` prevented) and the click moves focus to the popup instead of closing it,
so the list closes (it sees focus leave) and the popup stays.
-}
listOpenInside : Decode.Decoder Bool
listOpenInside =
    Decode.oneOf
        [ Decode.at [ "target", "ownerDocument", "activeElement" ] (Escape.withinClass "klar-layer--through")
        , Decode.succeed False
        ]


{-| The id of the wrapper (`klar-anchor`) of a combobox field and its list: focus
that leaves it closes the list.
-}
anchorId : String -> String
anchorId id =
    id ++ "-anchor"


{-| The attributes of the wrapper of a combobox field and its list: its id
(`anchorId id`), and while the list is open the `focusout` of `focusLeft`.
-}
onFocusLeave : { id : String, popup : String, search : String, open : Bool } -> { left : msg, lost : msg } -> List (Html.Attribute msg)
onFocusLeave ids msgs =
    [ Attr.id (anchorId ids.id)
    , if ids.open then
        Event.on "focusout" (focusLeft { anchor = anchorId ids.id, popup = ids.popup, search = ids.search } msgs)

      else
        Internal.noAttr
    ]


{-| The `focusout` of the field and its open list (the element with the id `ids.anchor`):
`left` when focus goes to an element outside it, or to nothing (a press on a bare part of
the page). Focus that moves inside (the field, a chip, the search box) does nothing, and
so does a `focusout` after which the focused element is still inside: the window lost
focus (another window, the address bar, DevTools), and the search box keeps it for when
the user comes back.

An element that is taken out of the page (`isConnected` is false, or in Chrome, which fires
the event before the removal, `sourceCapabilities` is null: no user input moved focus) sends
nothing, as the whole page may be going away and the next one would get the message. When only
a button of the list went away (Clear all, Try again), `Focus.strayed` in the layer finds
that afterwards. A button that was disabled under the focus sends `lost`: focus goes back to
the search box and the list stays open. A press outside while such a button has focus (it
loses focus to nothing too, but is still there) is `left`.

This is how the list closes on a press outside it, with no click-away layer that would
swallow the press: the button pressed outside (a Save in the footer of a drawer) gets
its click the first time. `left` is a dismiss without refocus: focus is already where
the user put it.

-}
focusLeft : { anchor : String, popup : String, search : String } -> { left : msg, lost : msg } -> Decode.Decoder msg
focusLeft ids msgs =
    Decode.map4
        (\related stillHere disabledButton removed ->
            if related == Just True || stillHere then
                Decode.fail "focus stays inside"

            else if related == Nothing && removed then
                Decode.fail "taken out of the page"

            else if related == Nothing && disabledButton then
                Decode.succeed msgs.lost

            else
                Decode.succeed msgs.left
        )
        (Decode.field "relatedTarget" (Decode.nullable (Focus.isInside ids.anchor)))
        (Decode.oneOf
            [ Decode.at [ "target", "ownerDocument", "activeElement" ] (Focus.isInside ids.anchor)
            , Decode.succeed False
            ]
        )
        (Decode.oneOf
            [ Decode.map3 (\inPopup id disabled -> inPopup && id /= ids.search && disabled)
                (Decode.field "target" (Focus.isInside ids.popup))
                (Decode.oneOf [ Decode.at [ "target", "id" ] Decode.string, Decode.succeed "" ])
                (Decode.oneOf [ Decode.at [ "target", "disabled" ] Decode.bool, Decode.succeed False ])
            , Decode.succeed False
            ]
        )
        (Decode.map2 (\gone byScript -> gone || byScript)
            (Decode.oneOf [ Decode.at [ "target", "isConnected" ] Decode.bool |> Decode.map not, Decode.succeed False ])
            -- Chrome fires the focusout of a removed element while it is still in
            -- the page; its sourceCapabilities is null there, and an object for a
            -- press of the user (the field is missing in other browsers)
            (Decode.oneOf [ Decode.field "sourceCapabilities" (Decode.null True), Decode.succeed False ])
        )
        |> Decode.andThen identity


{-| Focus for a popup opened from code, whose field may be scrolled away: the field
(`field`) takes focus first, which makes the browser scroll it into view in the page
and in every scrolling box around it, then the element in the popup (`inside`: the search
box of a list, a day of a calendar), which is in a fixed popup and scrolls nothing. The
popup hangs on the field, so it comes along. A field in view scrolls nothing. The same way
as `Klar.Menu.Core.openRevealing`; focus stays inside the anchor, so `onFocusLeave` does
not close a list. The two are a frame apart: in one frame the popup still hangs where the
field was, and the page would scroll to it. A key pressed in between reaches the field, whose
handler (`onWindowKeys` of a select) must send it on to the list.
-}
focusRevealing : { field : String, inside : String } -> msg -> Cmd msg
focusRevealing ids done =
    Dom.focus ids.field
        |> Task.onError (\_ -> Task.succeed ())
        |> Task.andThen (\_ -> Dom.focus ids.inside)
        |> Task.attempt (\_ -> done)


holdSearchFocus : msg -> Html.Attribute msg
holdSearchFocus msg =
    Event.preventDefaultOn "mousedown"
        (Decode.at [ "target", "tagName" ] Decode.string
            |> Decode.andThen
                (\tag ->
                    if tag == "INPUT" then
                        Decode.fail "the search box takes the press itself"

                    else
                        Decode.succeed ( msg, True )
                )
        )


viewChevron : Html msg
viewChevron =
    Html.span [ Internal.cls [ "klar-select__chevron" ], Attr.attribute "aria-hidden" "true" ] [ Icon.view Icon.chevronDown ]


viewClearButton : String -> msg -> Html msg
viewClearButton label msg =
    Html.button
        [ Internal.cls [ "klar-input__clear", "klar-select__clear" ]
        , Attr.type_ "button"
        , Attr.tabindex -1
        , Attr.attribute "aria-label" label
        , Attr.title label
        , Internal.onClickStop msg
        ]
        [ Icon.view Icon.close ]


search :
    { config
        | query : String
        , onInput : String -> msg
        , loading : Bool
        , loadingLabel : String
        , clearLabel : String
        , noop : msg
    }
    -> List (Html.Attribute msg)
    -> Html msg
search config attributes =
    Html.div [ Internal.cls [ "klar-select__search" ] ]
        [ Html.span [ Internal.cls [ "klar-select__search-icon" ] ] [ Icon.view Icon.search ]
        , Html.input attributes []
        , -- Keep the loading region in the DOM before its announcement changes.
          Html.span
            [ Internal.cls
                [ if config.loading then
                    "klar-select__search-spinner"

                  else
                    "klar-sr-only"
                ]
            ]
            [ Spinner.view [ Spinner.label config.loadingLabel, Spinner.loading config.loading ] ]
        , if config.loading then
            Html.text ""

          else if config.query /= "" then
            Html.button
                [ Internal.cls [ "klar-input__clear" ]
                , Attr.type_ "button"
                , Attr.tabindex -1
                , Attr.attribute "aria-label" config.clearLabel
                , Attr.title config.clearLabel
                , Internal.onMouseDownPrevent config.noop
                , Events.onClick (config.onInput "")
                ]
                [ Icon.view Icon.close ]

          else
            Html.text ""
        ]


{-| The footer with a live status. Pickers that keep one stable `viewStatus`
region in the popup use `viewFooterQuiet` instead, so nothing is said twice.
-}
viewFooter : String -> List (Html msg) -> Html msg
viewFooter status actions =
    footer
        [ Attr.attribute "role" "status"
        , Attr.attribute "aria-live" "polite"
        ]
        status
        actions


{-| The footer with a visible status that is not itself a live region.
-}
viewFooterQuiet : String -> List (Html msg) -> Html msg
viewFooterQuiet =
    footer []


footer : List (Html.Attribute msg) -> String -> List (Html msg) -> Html msg
footer live status actions =
    Html.div [ Internal.cls [ "klar-select__footer" ] ]
        [ Html.span
            (Internal.cls [ "klar-select__status", "klar-tabular", "klar-truncate" ] :: live)
            [ Html.text status ]
        , if List.isEmpty actions then
            Html.text ""

          else
            Html.div [ Internal.cls [ "klar-select__actions" ] ] actions
        ]


{-| One polite live region that stays in the popup for as long as it is open:
only its text changes (the option count, "No matches", "No options", the
loading text), so screen readers announce every change. Put it last in the popup,
outside the body that is swapped while loading and searching.
-}
viewStatus : String -> Html msg
viewStatus text =
    Html.span
        [ Internal.cls [ "klar-sr-only" ]
        , Attr.attribute "role" "status"
        , Attr.attribute "aria-live" "polite"
        ]
        [ Html.text text ]


viewSkeleton : Int -> Html msg
viewSkeleton count =
    Html.div [ Internal.cls [ "klar-select__skeleton" ], Attr.attribute "aria-hidden" "true" ]
        (List.range 0 (max 1 count - 1)
            |> List.map
                (\i ->
                    Html.div [ Internal.cls [ "klar-select__skeleton-row" ] ]
                        [ Skeleton.line (Maybe.withDefault 60 (List.head (List.drop (modBy 5 i) [ 72, 48, 84, 60, 40 ]))) ]
                )
        )


viewEmpty : Icon -> String -> Maybe String -> Html msg
viewEmpty icon title description =
    Html.div [ Internal.cls [ "klar-select__state" ] ]
        [ EmptyState.view
            (List.filterMap identity
                [ Just EmptyState.compact
                , Just (EmptyState.icon icon)
                , Just (EmptyState.title title)
                , Maybe.map EmptyState.description description
                ]
            )
        ]


retryFor : Remote.Problem -> Maybe msg -> Maybe msg
retryFor problem onRetry =
    if Remote.isRetryable problem then
        onRetry

    else
        Nothing
