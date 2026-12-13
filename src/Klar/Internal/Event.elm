module Klar.Internal.Event exposing (on, preventDefaultOn, stopPropagationOn, custom, renewed)

{-| The event handlers of the library: `Html.Events.on`, `preventDefaultOn`,
`stopPropagationOn` and `custom`, with a decoder that is renewed in every view.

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
