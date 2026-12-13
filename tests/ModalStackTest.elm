module ModalStackTest exposing (suite)

{-| Two dialogs open at once, and the backdrop (audit 17, overlays):

  - the dialog under another one is `inert`, as the page is, so clicks, keys and
    screen readers reach only the one on top and `Escape` closes that one alone;
  - the dialog on top, and a dialog alone, are never `inert`;
  - the backdrop is a sibling of the dialog, not around it, so the click that ends a
    text selection dragged out of the dialog never lands on the backdrop.

-}

import Expect
import Html exposing (Html)
import Html.Attributes
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Drawer as Drawer
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Lower Modal.Msg
    | Upper Modal.Msg
    | Confirm ConfirmDialog.Msg


open : String -> Modal.State
open id =
    Modal.init id |> Modal.open "" |> Tuple.first


lowerView : Modal.State -> Overlay Msg
lowerView state =
    Modal.view Lower [] state "Edit order" [ Html.button [ Html.Attributes.id "save" ] [ Html.text "Save" ] ]


upperView : Modal.State -> Overlay Msg
upperView state =
    Modal.view Upper [] state "Discard changes?" []


page : List (Overlay Msg) -> Query.Single Msg
page overlays =
    Overlay.host { attributes = [], page = [ Html.text "the page" ], overlays = overlays }
        |> Query.fromHtml


inert : Selector.Selector
inert =
    Selector.attribute (Html.Attributes.attribute "inert" "")


{-| The root of the dialog with this id (`klar-modal`, around the backdrop and the
dialog element).
-}
rootOf : String -> Query.Single Msg -> Query.Single Msg
rootOf id =
    Query.find [ Selector.class "klar-modal", Selector.containing [ Selector.id id ] ]


suite : Test
suite =
    describe "Dialogs on top of each other"
        [ describe "the dialog under another one"
            [ test "is inert while the upper one is open" <|
                \_ ->
                    page [ lowerView (open "lower"), upperView (open "upper") ]
                        |> rootOf "lower"
                        |> Query.has [ inert ]
            , test "the upper one is not" <|
                \_ ->
                    page [ lowerView (open "lower"), upperView (open "upper") ]
                        |> rootOf "upper"
                        |> Query.hasNot [ inert ]
            , test "is usable again once the upper one is closed" <|
                \_ ->
                    page [ lowerView (open "lower"), upperView (Modal.init "upper") ]
                        |> rootOf "lower"
                        |> Query.hasNot [ inert ]
            , test "a dialog alone is never inert" <|
                \_ ->
                    page [ lowerView (open "lower") ]
                        |> rootOf "lower"
                        |> Query.hasNot [ inert ]
            , test "a drawer under a confirmation is inert too" <|
                \_ ->
                    page
                        [ Drawer.view Lower [] (open "drawer") "Order 1042" []
                        , ConfirmDialog.view Confirm [] (ConfirmDialog.init "confirm" |> ConfirmDialog.open "" |> Tuple.first) "Cancel order?"
                        ]
                        |> Expect.all
                            [ rootOf "drawer" >> Query.has [ inert ]
                            , rootOf "confirm" >> Query.hasNot [ inert ]
                            ]
            , test "only the dialog on top closes on Escape: the lower one's keys sit inside the inert root" <|
                \_ ->
                    page [ lowerView (open "lower"), upperView (open "upper") ]
                        |> Query.findAll [ Selector.class "klar-modal", inert ]
                        |> Query.each (Query.has [ Selector.id "lower" ])
            ]
        , describe "the backdrop"
            [ test "is a sibling of the dialog, so a drag that ends over it does not click it" <|
                \_ ->
                    page [ lowerView (open "lower") ]
                        |> Query.find [ Selector.class "klar-modal__backdrop" ]
                        |> Query.hasNot [ Selector.containing [ Selector.id "lower" ] ]
            , test "a click on the backdrop itself still closes the dialog" <|
                \_ ->
                    case
                        page [ lowerView (open "lower") ]
                            |> Query.find [ Selector.class "klar-modal__backdrop" ]
                            |> Event.simulate Event.click
                            |> Event.toResult
                    of
                        Ok (Lower inner) ->
                            Modal.update inner (open "lower")
                                |> Tuple.first
                                |> Modal.isOpen
                                |> Expect.equal False

                        _ ->
                            Expect.fail "the backdrop sent no message of the dialog"
            ]
        ]
