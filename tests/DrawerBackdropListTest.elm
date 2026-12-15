module DrawerBackdropListTest exposing (suite)

{-| A press on the backdrop of a drawer while a list that lets the pointer through is
open in it (a `Klar.MultiSelect`, `klar-layer--through`) closes only that list: the
drawer moves focus to itself and stays open. Without such a list, the press closes
the drawer as before.
-}

import Expect
import Html
import Json.Encode as Encode
import Klar.Drawer as Drawer
import Klar.Overlay as Overlay
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


opened : Drawer.State
opened =
    Drawer.init "order-drawer" |> Drawer.open "" |> Tuple.first


{-| The state after a click on the backdrop whose document has this focused element.
-}
pressBackdrop : Encode.Value -> Result String Drawer.State
pressBackdrop activeElement =
    Overlay.host { attributes = [], page = [], overlays = [ Drawer.view identity [] opened "Order" [ Html.text "Details" ] ] }
        |> Query.fromHtml
        |> Query.find [ Selector.class "klar-modal__backdrop" ]
        |> Event.simulate
            ( "click"
            , Encode.object
                [ ( "target", Encode.object [ ( "ownerDocument", Encode.object [ ( "activeElement", activeElement ) ] ) ] ) ]
            )
        |> Event.toResult
        |> Result.map (\msg -> Drawer.update msg opened |> Tuple.first)


classed : String -> Encode.Value -> Encode.Value
classed name parent =
    Encode.object [ ( "className", Encode.string name ), ( "parentElement", parent ) ]


suite : Test
suite =
    describe "Klar.Drawer, a press on the backdrop"
        [ test "with a pass-through list open in the drawer, the drawer stays open" <|
            \_ ->
                pressBackdrop (classed "klar-select__search-input" (classed "klar-popup" (classed "klar-layer klar-layer--through" Encode.null)))
                    |> Result.map Drawer.isOpen
                    |> Expect.equal (Ok True)
        , test "with focus elsewhere, the drawer closes" <|
            \_ ->
                pressBackdrop (classed "klar-button" Encode.null)
                    |> Result.map Drawer.isOpen
                    |> Expect.equal (Ok False)
        ]
