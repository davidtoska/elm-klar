module CommandPaletteNameTest exposing (suite)

{-| The search box of the palette has an accessible name of its own: the placeholder
that is given, or else the name of the dialog.
-}

import Html.Attributes as Attr
import Klar.CommandPalette as CommandPalette
import Klar.Overlay as Overlay
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


name : String -> List (CommandPalette.Attribute CommandPalette.Msg) -> Test
name expected attributes =
    test expected <|
        \_ ->
            Overlay.host
                { attributes = []
                , page = []
                , overlays = [ CommandPalette.view identity attributes (Tuple.first (CommandPalette.open "" (CommandPalette.init "palette"))) ]
                }
                |> Query.fromHtml
                |> Query.find [ Selector.tag "input" ]
                |> Query.has [ Selector.attribute (Attr.attribute "aria-label" expected) ]


suite : Test
suite =
    describe "the name of the palette's search box"
        [ name "Command palette" []
        , name "Go to" [ CommandPalette.ariaLabel "Go to" ]
        , name "Find an order" [ CommandPalette.ariaLabel "Go to", CommandPalette.placeholder "Find an order" ]
        ]
