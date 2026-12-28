module Klar.Internal.Event exposing
    ( on, preventDefaultOn, stopPropagationOn, custom, renewed
    , onBlur, onFocusOut, onFocusEnd, leaving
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
the user in the page (`sourceCapabilities` is null; other browsers have no such field), and
leaves the focus on nothing. Focus that goes to another element, a press on an empty part of
the page and a window that loses the focus say something else, and are sent. An event without
these fields (a simulated one in a test) is sent.

**Not only a removal looks like that.** So do Tab from the last control of the page (and
Shift+Tab from the first) to the toolbar of the browser, focus that goes into an `iframe`, an
element that is disabled or made `inert`, and `Browser.Dom.blur`. Nothing in the event tells
them apart, so a component has to look afterwards, when an element that was taken out is gone:

  - A component that keeps something until the focus leaves it (a typed text, "held", "open")
    draws `Klar.Overlay.Focus.watch` as long as it does. It also settles a component that was
    off the page and is back.
  - One that keeps nothing (the `onBlur` of a text field), or whose state cannot say that it has
    the focus, takes `leaving` or `onFocusEnd` and the class `klar-focus-end`.

@docs onBlur, onFocusOut, onFocusEnd, leaving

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
        , onNothing
        ]


{-| Nothing in the page has the focus. An event that cannot say it says yes.
-}
onNothing : Decoder Bool
onNothing =
    Decode.oneOf
        [ Decode.at [ "target", "ownerDocument", "activeElement" ]
            (Decode.oneOf [ Decode.null True, Decode.map ((==) "BODY") tagName ])
        , Decode.succeed True
        ]


tagName : Decoder String
tagName =
    Decode.field "tagName" Decode.string


{-| Whether the element holds a page of its own.
-}
isFrame : Decoder Bool
isFrame =
    Decode.map (\name -> List.member name [ "IFRAME", "OBJECT", "EMBED" ]) tagName


{-| What `onBlur` and `onFocusOut` cannot tell from a removal: the element with this attribute
is still in the page, and the focus went from it, or from inside it, to nothing or into an
`iframe`. It comes a frame after the focus went. The element needs the class `klar-focus-end`:
the stylesheet starts a transition of 1 ms on it when the focus leaves (of `widows`, which
shows nowhere), and the decoder asks whether the element is still there.

It is sent next to `onBlur` in some cases, for a message that may come twice. It is not sent
for a press in the page, nor in a browser that sends every `blur` anyway.

-}
onFocusEnd : Decoder msg -> Attribute msg
onFocusEnd decoder =
    on "transitionrun"
        (allOf
            [ Decode.field "propertyName" (Decode.map ((==) "widows") Decode.string)

            -- not the transition of an element inside this one
            , Decode.field "eventPhase" (Decode.map ((==) 2) Decode.int)
            , Decode.oneOf
                [ Decode.at [ "target", "ownerDocument", "activeElement" ] (Decode.oneOf [ Decode.null True, Decode.map2 (||) (Decode.map ((==) "BODY") tagName) isFrame ])
                , Decode.succeed False
                ]

            -- the transition can begin just before the element is taken out, and its event comes after
            , Decode.at [ "target", "isConnected" ] Decode.bool
            , Decode.at [ "target", "ownerDocument", "defaultView", "InputDeviceCapabilities" ] (Decode.succeed True)
            ]
            |> Decode.andThen
                (\gone ->
                    if gone then
                        decoder

                    else
                        Decode.fail "not the end of the focus"
                )
        )


{-| The `onBlur` that an application gave a text field: its message, once each time the focus
leaves the field, and not when the field is taken out of the page. For the element with the
focus itself, with the class `klar-focus-end`.
-}
leaving : Maybe msg -> List (Attribute msg)
leaving given =
    case given of
        Just msg ->
            [ on "blur"
                (unsure
                    |> Decode.andThen
                        (\later ->
                            if later then
                                Decode.fail "onFocusEnd looks afterwards"

                            else
                                Decode.map (\_ -> msg) styled
                        )
                )
            , onFocusEnd (Decode.succeed msg)
            ]

        Nothing ->
            []


{-| A `blur` after which `onFocusEnd` sends the message, if the element is still there.
-}
unsure : Decoder Bool
unsure =
    allOf
        [ Decode.field "relatedTarget" (Decode.oneOf [ Decode.null True, isFrame ])
        , Decode.field "sourceCapabilities" (Decode.null True)
        , onNothing
        ]


{-| Reading a size makes the browser apply the stylesheet now, while the button of the mouse is
still down: a rule under `:active` then keeps the transition of `onFocusEnd` from starting for a
`blur` that was sent.
-}
styled : Decoder ()
styled =
    Decode.oneOf [ Decode.at [ "target", "offsetWidth" ] (Decode.succeed ()), Decode.succeed () ]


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
