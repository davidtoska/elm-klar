module ContextMenuPressTest exposing (suite)

{-| A long press opens a context menu on a touch screen, where no `contextmenu`
event comes (iOS). Only a finger starts a press; the timing is tested in a real
browser (scripts/media-browser.test.mjs).
-}

import Expect
import Html exposing (Html)
import Json.Encode as Encode
import Klar.ContextMenu as ContextMenu
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query


type Msg
    = Context (ContextMenu.Msg String)


area : Html Msg
area =
    ContextMenu.area Context (ContextMenu.init "orders-menu") { id = "order-row", target = "1042" } [ Html.text "Order 1042" ]


pointerDown : String -> Encode.Value
pointerDown kind =
    Encode.object
        [ ( "pointerType", Encode.string kind )
        , ( "clientX", Encode.float 40 )
        , ( "clientY", Encode.float 20 )
        , ( "timeStamp", Encode.float 1000 )
        , ( "view", Encode.object [ ( "innerWidth", Encode.int 800 ), ( "innerHeight", Encode.int 600 ) ] )
        , ( "target", Encode.object [ ( "tagName", Encode.string "DIV" ), ( "isContentEditable", Encode.bool False ) ] )
        , ( "currentTarget", Encode.object [ ( "id", Encode.string "order-row" ) ] )
        ]


press : String -> Result String Msg
press kind =
    area
        |> Query.fromHtml
        |> Event.simulate (Event.custom "pointerdown" (pointerDown kind))
        |> Event.toResult


suite : Test
suite =
    describe "ContextMenu long press"
        [ test "a finger on the area starts a press" <|
            \_ -> press "touch" |> Expect.ok
        , test "a mouse button does not: the right button sends contextmenu" <|
            \_ -> press "mouse" |> Expect.err
        , test "a pen does not: its barrel button sends contextmenu" <|
            \_ -> press "pen" |> Expect.err
        , test "a finger lifting ends the press" <|
            \_ ->
                area
                    |> Query.fromHtml
                    |> Event.simulate (Event.custom "pointerup" (Encode.object [ ( "pointerType", Encode.string "touch" ) ]))
                    |> Event.toResult
                    |> Expect.ok
        ]
