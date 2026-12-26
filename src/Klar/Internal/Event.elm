module Klar.Internal.Event exposing
    ( on, preventDefaultOn, stopPropagationOn, custom, renewed
    , onBlur, onFocusOut
    )

{-| The event handlers of the library: `Html.Events.on`, `preventDefaultOn`,
`stopPropagationOn` and `custom`, with a decoder that is renewed in every view, and the
`blur` and `focusout` that an element taken out of the page does not send.

**Why.** Elm keeps an element's handler when the new decoder is equal to the old
one, and elm/json compares two `Decode.oneOf` as equal whatever they hold (it reads
the `length` of an Elm list, which has none). A handler built on `Decode.oneOf` (or a
`Decode.map` of one with the same function) would then keep the decoder of the first
view for ever: a menu whose Enter picks the highlighted item would always pick the
item highlighted when it opened. The handlers here are new in every view, so the
decoder is always the one of the view on the screen.

`npm run check:rules` fails on `Html.Events.on`, `preventDefaultOn`,
`stopPropagationOn` and `custom` used anywhere else in `src/`.

@docs on, preventDefaultOn, stopPropagationOn, custom, renewed


# Focus that leaves

Chrome fires `blur` and `focusout` for the element with the focus while Elm takes it out of
the page. When a whole page is replaced, Elm has given the handlers the message mapping of
the next page by then: that page gets a message of another type, and reads it wrong or
stops with a TypeError. Firefox and Safari send no event for it. So these two send none
either. `npm run check:rules` fails on `on "blur"`, `on "focusout"` and `Html.Events.onBlur`
anywhere else in `src/`.

The event of a removal names no other element (`relatedTarget`), was caused by no input of
the user (`sourceCapabilities` is null; other browsers have no such field), and leaves the
focus on nothing. Focus that code moves to another element names that element, a window that
loses the focus keeps the element as its `activeElement`, and a control that was disabled (or
made `inert`) under the focus says so: all of them are sent. An event without these fields
(a simulated one in a test) is sent. One case looks the same as a removal and is left out
too: `Browser.Dom.blur`, when nothing else gets the focus.

A component that keeps something until the focus leaves it (a typed text, "held", "open")
hears nothing when it is removed, so it draws `Klar.Overlay.Focus.watch` as long as it does.

@docs onBlur, onFocusOut

-}

import Html exposing (Attribute)
import Html.Events as Events
import Json.Decode as Decode exposing (Decoder)


{-| `Html.Events.on` with a renewed decoder.
-}
on : String -> Decoder msg -> Attribute msg
on event decoder =
    Events.on event (renewed decoder)


{-| `Html.Events.preventDefaultOn` with a renewed decoder.
-}
preventDefaultOn : String -> Decoder ( msg, Bool ) -> Attribute msg
preventDefaultOn event decoder =
    Events.preventDefaultOn event (renewed decoder)


{-| `Html.Events.stopPropagationOn` with a renewed decoder.
-}
stopPropagationOn : String -> Decoder ( msg, Bool ) -> Attribute msg
stopPropagationOn event decoder =
    Events.stopPropagationOn event (renewed decoder)


{-| `Html.Events.custom` with a renewed decoder.
-}
custom : String -> Decoder { message : msg, stopPropagation : Bool, preventDefault : Bool } -> Attribute msg
custom event decoder =
    Events.custom event (renewed decoder)


{-| The same decoder, but never equal to the one of the last view: `Decode.andThen`
compares its function by reference, and this function is made anew every time.
-}
renewed : Decoder a -> Decoder a
renewed decoder =
    Decode.succeed () |> Decode.andThen (\_ -> decoder)


{-| `blur`, not for an element that is taken out of the page.
-}
onBlur : Decoder msg -> Attribute msg
onBlur decoder =
    on "blur" (unlessTakenOut decoder)


{-| `focusout`, not for an element that is taken out of the page.
-}
onFocusOut : Decoder msg -> Attribute msg
onFocusOut decoder =
    on "focusout" (unlessTakenOut decoder)


unlessTakenOut : Decoder msg -> Decoder msg
unlessTakenOut decoder =
    takenOut
        |> Decode.andThen
            (\gone ->
                if gone then
                    Decode.fail "taken out of the page"

                else
                    decoder
            )


takenOut : Decoder Bool
takenOut =
    allOf
        [ Decode.field "relatedTarget" (Decode.null True)
        , Decode.field "sourceCapabilities" (Decode.null True)
        , Decode.oneOf
            [ Decode.at [ "target", "ownerDocument", "activeElement" ]
                (Decode.oneOf [ Decode.null True, Decode.field "tagName" (Decode.map ((==) "BODY") Decode.string) ])
            , Decode.succeed True
            ]
        , Decode.field "target" (Decode.map not (switchedOff 0))
        ]


allOf : List (Decoder Bool) -> Decoder Bool
allOf questions =
    case questions of
        [] ->
            Decode.succeed True

        first :: rest ->
            Decode.oneOf [ first, Decode.succeed False ]
                |> Decode.andThen
                    (\holds ->
                        if holds then
                            allOf rest

                        else
                            Decode.succeed False
                    )


{-| Whether the element, or something around it, was disabled (a `fieldset` too) or made inert.
-}
switchedOff : Int -> Decoder Bool
switchedOff depth =
    if depth > 200 then
        Decode.succeed False

    else
        Decode.map2 (||) (isOn "disabled") (isOn "inert")
            |> Decode.andThen
                (\off ->
                    if off then
                        Decode.succeed True

                    else
                        Decode.oneOf
                            [ Decode.field "parentElement" (Decode.lazy (\_ -> switchedOff (depth + 1)))
                            , Decode.succeed False
                            ]
                )


isOn : String -> Decoder Bool
isOn name =
    Decode.oneOf [ Decode.field name Decode.bool, Decode.succeed False ]
