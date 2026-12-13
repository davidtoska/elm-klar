module PopoverDismissTest exposing (suite)

{-| How a click outside closes a popover (audit 17, overlays): a press that begins
outside the panel and its click close it; a text selection that begins inside the
panel and is dragged out of it, whose click lands on the layer, does not.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Popover as Popover
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = PopoverMsg Popover.Msg


opened : Popover.State
opened =
    Popover.init "filter" |> Popover.open |> Tuple.first


draw : Popover.State -> Html Msg
draw state =
    Popover.view PopoverMsg [] state "Filter" [ Html.p [ Attr.id "note" ] [ Html.text "Orders since Monday" ] ]


{-| Sends this event to the layer and hands the message to `update`.
-}
onLayer : ( String, Encode.Value ) -> Popover.State -> Result String Popover.State
onLayer event state =
    draw state
        |> Query.fromHtml
        |> Query.find [ Selector.class "klar-layer" ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\(PopoverMsg inner) -> Tuple.first (Popover.update inner state))


{-| A press whose target is the paragraph inside the panel.
-}
pressInside : ( String, Encode.Value )
pressInside =
    Event.custom "mousedown"
        (Encode.object
            [ ( "target"
              , Encode.object
                    [ ( "id", Encode.string "note" )
                    , ( "parentElement", Encode.object [ ( "id", Encode.string "filter-popup" ) ] )
                    ]
              )
            ]
        )


{-| A press on the layer itself, outside the panel.
-}
pressOutside : ( String, Encode.Value )
pressOutside =
    Event.custom "mousedown"
        (Encode.object
            [ ( "target"
              , Encode.object [ ( "className", Encode.string "klar-layer" ), ( "parentElement", Encode.null ) ]
              )
            ]
        )


suite : Test
suite =
    describe "Klar.Popover: a click outside"
        [ test "a press and a click outside close the panel" <|
            \_ ->
                Ok opened
                    |> Result.andThen (onLayer pressOutside)
                    |> Result.andThen (onLayer Event.click)
                    |> Result.map Popover.isOpen
                    |> Expect.equal (Ok False)
        , test "a click with no press before it (a tap, a synthetic click) closes the panel" <|
            \_ ->
                onLayer Event.click opened
                    |> Result.map Popover.isOpen
                    |> Expect.equal (Ok False)
        , test "a text selection that begins in the panel and ends outside leaves it open" <|
            \_ ->
                Ok opened
                    |> Result.andThen (onLayer pressInside)
                    |> Result.andThen (onLayer Event.click)
                    |> Result.map Popover.isOpen
                    |> Expect.equal (Ok True)
        , test "after such a selection, the next click outside closes it" <|
            \_ ->
                Ok opened
                    |> Result.andThen (onLayer pressInside)
                    |> Result.andThen (onLayer Event.click)
                    |> Result.andThen (onLayer pressOutside)
                    |> Result.andThen (onLayer Event.click)
                    |> Result.map Popover.isOpen
                    |> Expect.equal (Ok False)
        , test "a press inside is forgotten when the panel closes and opens again" <|
            \_ ->
                Ok opened
                    |> Result.andThen (onLayer pressInside)
                    |> Result.map (Popover.close >> Tuple.first >> Popover.open >> Tuple.first)
                    |> Result.andThen (onLayer Event.click)
                    |> Result.map Popover.isOpen
                    |> Expect.equal (Ok False)
        ]
