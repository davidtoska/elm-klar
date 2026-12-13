module Klar.Internal.Escape exposing (unused, withinClass)

{-| The one definition of "an Escape that nothing used", shared by the page-level
listeners that act on a leftover Escape: the tooltips of `AppShell` and
`Overlay.tipArea`, and the open drawer of `AppShell`. One rule in one place, so a
new popup class or a new exception reaches all of them at once.
-}

import Json.Decode as Decode exposing (Decoder)
import Klar.Internal as Internal


{-| Succeeds with the message on an Escape that nothing inside used, and fails on
any other key event:

  - a control that handles Escape itself (a field that clears, a dialog that
    closes) prevents its default, so `defaultPrevented` is true;
  - an Escape inside an open popup (a `klar-layer`: a menu, a select, a date
    picker) belongs to the popup, whether it prevents its default or not;
  - the Escape that ends an IME composition belongs to the input method.

The caller decides whether to prevent the default of the Escape it takes.

-}
unused : msg -> Decoder msg
unused msg =
    Decode.map4
        (\key prevented isComposing inPopup ->
            key == "Escape" && not prevented && not isComposing && not inPopup
        )
        (Decode.field "key" Decode.string)
        (Decode.oneOf [ Decode.field "defaultPrevented" Decode.bool, Decode.succeed False ])
        Internal.composing
        (Decode.oneOf [ Decode.field "target" (withinClass "klar-layer"), Decode.succeed False ])
        |> Decode.andThen
            (\isUnused ->
                if isUnused then
                    Decode.succeed msg

                else
                    Decode.fail "not an unused Escape"
            )


{-| Whether the element or one of its ancestors has the class. Walks up through
`parentElement`; an element without `className` (a test event) has none.
-}
withinClass : String -> Decoder Bool
withinClass name =
    Decode.oneOf [ Decode.field "className" Decode.string, Decode.succeed "" ]
        |> Decode.andThen
            (\className ->
                if List.member name (String.words className) then
                    Decode.succeed True

                else
                    Decode.oneOf
                        [ Decode.field "parentElement" (Decode.null False)
                        , Decode.field "parentElement" (Decode.lazy (\_ -> withinClass name))
                        , Decode.succeed False
                        ]
            )
