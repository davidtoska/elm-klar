module Klar.MultiSelect.Helpers exposing (focusLeft, isLoaded, viewLoading)

{-| Small helpers of `Klar.MultiSelect` that need neither its state nor its
messages. Unexposed.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode exposing (Decoder)
import Klar.Overlay.Focus as Focus
import Klar.Remote exposing (Remote(..))
import Klar.Select.Popup as Popup


{-| Whether the options are there to show: loaded, or kept from before.
-}
isLoaded : Remote a -> Bool
isLoaded remote =
    case remote of
        Loaded _ ->
            True

        Kept _ ->
            True

        _ ->
            False


viewLoading : Popup.Texts -> Html msg
viewLoading t =
    Html.div [ Attr.attribute "aria-busy" "true" ]
        [ Popup.viewSkeleton 5
        , Popup.viewFooter t.loading []
        ]


{-| The `focusout` of the field and its open list (the element with the id `ids.anchor`):
`left` when focus goes to an element outside it, or to nothing (a press on a bare part of
the page). Focus that moves inside (the field, a chip, the search box) does nothing, and
so does a `focusout` after which the focused element is still inside: the window lost
focus (another window, the address bar, DevTools), and the search box keeps it for when
the user comes back.

A button of the list (Select all, Clear all, Try again) that loses focus to nothing sends
`lost` instead: it was taken out of the page or disabled under the focus (Try again makes
way for the loading rows), so focus goes back to the search box and the list stays open.
Those buttons take no focus from the mouse, so only the keyboard puts it there.

This is how the list closes on a press outside it, with no click-away layer that would
swallow the press: the button pressed outside (a Save in the footer of a drawer) gets
its click the first time.

-}
focusLeft : { anchor : String, popup : String, search : String } -> { left : msg, lost : msg } -> Decoder msg
focusLeft ids msgs =
    Decode.map3
        (\related stillHere fromButton ->
            if related == Just True || stillHere then
                Decode.fail "focus stays inside"

            else if related == Nothing && fromButton then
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
            [ Decode.map2 (\inPopup id -> inPopup && id /= ids.search)
                (Decode.field "target" (Focus.isInside ids.popup))
                (Decode.oneOf [ Decode.at [ "target", "id" ] Decode.string, Decode.succeed "" ])
            , Decode.succeed False
            ]
        )
        |> Decode.andThen identity
