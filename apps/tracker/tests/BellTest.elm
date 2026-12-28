module BellTest exposing (suite)

{-| A press in the bell that does not reach the server: the inbox is as it was, and the bell says so.
-}

import Expect
import Html
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Live exposing (Model, Msg(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


item : Int -> Int -> { id : Int, issue : Maybe Int, key : String, kind : String, title : String, at : Time.Posix, unread : Int, count : Int, actors : List String, to : String }
item id unread =
    { id = id, issue = Just id, key = "WEB-" ++ String.fromInt id, kind = "mention", title = "x", at = Time.millisToPosix 0, unread = unread, count = 1, actors = [ "Ola" ], to = "" }


{-| The bell with two unread items and one that is read, as the server has said.
-}
start : Model
start =
    Live.blank "bell" |> step (Loaded False (Ok { items = [ item 1 2, item 2 1, item 3 0 ], unread = 2 }))


step : Msg -> Model -> Model
step msg model =
    let
        ( next, _, _ ) =
            Live.update Locale.en msg model
    in
    next


answered : KlarApi.Answer -> Model -> Model
answered answer model =
    KlarApi.writeAnew { method = "POST", url = "/api/notifications/read", body = Nothing } (D.field "unread" D.int) model.keys
        |> (\( _, request ) -> step (Marked (request.read answer)) model)


shown : Model -> ( List ( Int, Int ), Int )
shown model =
    ( Remote.withDefault [] model.items |> List.map (\one -> ( one.id, one.unread )), model.unread )


sentences : Model -> Query.Single Msg
sentences model =
    Html.div [] [ Live.center Settings.default "bell-list" model ] |> Query.fromHtml


suite : Test
suite =
    describe "a mark in the bell that fails"
        [ test "the item is read at once, and unread again when the server did not hear of it" <|
            \_ ->
                [ start |> step (ReadItem "bell-list" 1), start |> step (ReadItem "bell-list" 1) |> answered KlarApi.NoAnswer ]
                    |> List.map shown
                    |> Expect.equal [ ( [ ( 1, 0 ), ( 2, 1 ), ( 3, 0 ) ], 1 ), ( [ ( 1, 2 ), ( 2, 1 ), ( 3, 0 ) ], 2 ) ]
        , test "a dismissed item is back" <|
            \_ ->
                start |> step (DismissItem "bell-list" 2) |> answered (KlarApi.Answered 500 "") |> shown |> Expect.equal (shown start)
        , test "it is no failed read: the items are not old, and the bell says that it is not certain" <|
            \_ ->
                let
                    after =
                        start |> step (ReadItems [ 1, 2 ]) |> answered KlarApi.NoAnswer
                in
                Expect.all
                    [ \_ -> Expect.equal start.items after.items
                    , \_ -> sentences after |> Query.has [ Selector.text "It is not certain that the notifications were changed" ]
                    ]
                    ()
        , test "an inbox read well takes the uncertainty away, and a refusal stays" <|
            \_ ->
                let
                    readAfter answer =
                        start
                            |> step (ReadItem "bell-list" 1)
                            |> answered answer
                            |> step (Loaded False (Ok { items = [ item 2 1 ], unread = 1 }))
                in
                Expect.all
                    [ \_ -> (readAfter KlarApi.TimedOut).markFailed |> Expect.equal Nothing
                    , \_ -> readAfter (KlarApi.Answered 403 "") |> sentences |> Query.has [ Selector.text "The notifications were not changed" ]
                    ]
                    ()
        , test "the next press takes the sentence away, and one that went well stays when a later one fails" <|
            \_ ->
                let
                    after =
                        start |> step (ReadItem "bell-list" 1) |> answered KlarApi.NoAnswer |> step (ReadItem "bell-list" 1)
                in
                Expect.all
                    [ \_ -> sentences after |> Query.hasNot [ Selector.text "It is not certain that the notifications were changed" ]
                    , \_ ->
                        after
                            |> answered (KlarApi.Answered 200 "{\"unread\":1}")
                            |> step (DismissItem "bell-list" 2)
                            |> answered KlarApi.TimedOut
                            |> shown
                            |> Expect.equal ( [ ( 1, 0 ), ( 2, 1 ), ( 3, 0 ) ], 1 )
                    ]
                    ()
        ]
