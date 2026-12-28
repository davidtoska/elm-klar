module InboxTest exposing (suite)

import Context exposing (Out(..))
import Expect
import Klar.Api as KlarApi
import Klar.Remote as Remote
import Klar.Settings as Settings
import Shell.Bell as Bell
import Test exposing (Test, describe, test)


{-| An answer of the inbox: the ids of the notices, and those of them that are unread.
-}
body : List Int -> List Int -> KlarApi.Answer
body ids unread =
    let
        item id =
            """{"id":"""
                ++ String.fromInt id
                ++ ""","at":0,"kind":"invitationAccepted","params":{"tenantId":"3"},"entity":"tenant","entityId":3,"unread":"""
                ++ (if List.member id unread then
                        "true}"

                    else
                        "false}"
                   )
    in
    KlarApi.Answered 200 ("""{"items":[""" ++ String.join "," (List.map item ids) ++ """],"unread":""" ++ String.fromInt (List.length unread) ++ "}")


read : KlarApi.Answer -> Bell.Msg
read answer =
    Bell.Got (KlarApi.inbox.read answer)


marked : List Int -> KlarApi.Answer -> Bell.Model -> Bell.Msg
marked ids answer model =
    KlarApi.markRead ids model.keys |> Tuple.second |> (\request -> Bell.Marked (request.read answer))


step : Bell.Msg -> Bell.Model -> Bell.Model
step msg model =
    case Bell.update Settings.default msg model of
        ( next, _, _ ) ->
            next


told : Bell.Msg -> Bell.Model -> List Out
told msg model =
    case Bell.update Settings.default msg model of
        ( _, _, outs ) ->
            outs


poll : Int -> Int -> Bell.Model -> Bell.Model
poll unread newest model =
    Bell.sync Settings.default { unread = unread, newestNotification = newest } model |> Tuple.first


loaded : Bell.Model
loaded =
    Bell.init (KlarApi.keys "seed")
        |> (Bell.load Settings.default >> Tuple.first)
        |> step (read (body [ 2, 1 ] [ 2, 1 ]))


shown : Bell.Model -> Maybe ( List Int, Int )
shown model =
    Remote.toMaybe model.inbox |> Maybe.map (\inbox -> ( List.map .id inbox.items, inbox.unread ))


toldNotChanged : Out -> Bool
toldNotChanged =
    tells "The notifications were not changed. "


toldUncertain : Out -> Bool
toldUncertain =
    tells "It is not certain that the notifications were changed. "


tells : String -> Out -> Bool
tells beginning out =
    case out of
        Notify _ text ->
            String.startsWith beginning text

        _ ->
            False


suite : Test
suite =
    describe "the inbox behind the bell"
        [ test "a poll with the same numbers asks for nothing, one with other numbers does" <|
            \_ ->
                [ poll 2 2, poll 2 3, poll 1 2 ]
                    |> List.map (\news -> (news loaded).asked)
                    |> Expect.equal [ 0, 1, 1 ]
        , test "a poll that says what was marked here asks for nothing" <|
            \_ ->
                loaded
                    |> step (Bell.Read 2)
                    |> (\model -> step (marked [ 2 ] (body [ 2, 1 ] [ 1 ]) model) model)
                    |> poll 1 2
                    |> (\model -> ( model.asked, shown model ))
                    |> Expect.equal ( 0, Just ( [ 2, 1 ], 1 ) )
        , test "an inbox that could not be read is asked for again by the next poll, also the first one" <|
            \_ ->
                [ loaded |> poll 3 3 |> step (read KlarApi.NoAnswer) |> poll 3 3
                , Bell.init (KlarApi.keys "seed") |> (Bell.load Settings.default >> Tuple.first) |> step (read KlarApi.NoAnswer) |> poll 0 0
                ]
                    |> List.map .asked
                    |> Expect.equal [ 1, 1 ]
        , test "an answer that comes while another is awaited is passed over, and the inbox is asked for once more" <|
            \_ ->
                let
                    waiting =
                        loaded |> step Bell.Retry |> step (Bell.Read 2)

                    first =
                        step (marked [ 2 ] (body [ 2, 1 ] [ 1 ]) waiting) waiting

                    old =
                        step (read (body [ 2, 1 ] [ 2, 1 ])) first

                    last =
                        step (read (body [ 2, 1 ] [ 1 ])) old
                in
                [ waiting, first, old, last ]
                    |> List.map (\model -> ( model.asked, shown model ))
                    |> Expect.equal
                        [ ( 2, Just ( [ 2, 1 ], 2 ) )
                        , ( 1, Just ( [ 2, 1 ], 2 ) )
                        , ( 1, Just ( [ 2, 1 ], 2 ) )
                        , ( 0, Just ( [ 2, 1 ], 1 ) )
                        ]
        , test "a mark that failed leaves the inbox as it was, and is told" <|
            \_ ->
                let
                    asked =
                        step (Bell.Read 2) loaded

                    after answer =
                        marked [ 2 ] answer asked
                            |> (\msg -> ( (step msg asked).inbox == loaded.inbox, told msg asked |> List.map toldNotChanged, told msg asked |> List.map toldUncertain ))
                in
                ( asked.inbox == loaded.inbox, List.map after [ KlarApi.Answered 403 """{"code":"forbidden"}""", KlarApi.NoAnswer, KlarApi.TimedOut ] )
                    |> Expect.equal ( True, [ ( True, [ True ], [ False ] ), ( True, [ False ], [ True ] ), ( True, [ False ], [ True ] ) ] )
        , test "a mark that failed while the inbox is read: the inbox is asked for once more" <|
            \_ ->
                let
                    waiting =
                        loaded |> step Bell.Retry |> step (Bell.Read 2)
                in
                waiting
                    |> step (read (body [ 3, 2, 1 ] [ 3, 2, 1 ]))
                    |> step (marked [ 2 ] KlarApi.NoAnswer waiting)
                    |> (\model -> ( model.asked, model.passed, shown model ))
                    |> Expect.equal ( 1, False, Just ( [ 2, 1 ], 2 ) )
        , test "a dismissed notice is gone when the server has said so" <|
            \_ ->
                let
                    asked =
                        step (Bell.Dismiss 2) loaded

                    dismissed =
                        KlarApi.dismiss [ 2 ] asked.keys |> Tuple.second |> (\request -> Bell.Marked (request.read (body [ 1 ] [ 1 ])))
                in
                [ asked, step dismissed asked ]
                    |> List.map (\model -> ( model.asked, shown model ))
                    |> Expect.equal [ ( 1, Just ( [ 2, 1 ], 2 ) ), ( 0, Just ( [ 1 ], 1 ) ) ]
        , test "a dismissal pressed again is another request, never the first one's stored answer" <|
            \_ ->
                loaded
                    |> step (Bell.Dismiss 2)
                    |> (\model -> ( model.keys, step (Bell.Dismiss 2) model |> .keys ))
                    |> (\( once, twice ) -> once == twice)
                    |> Expect.equal False
        , test "opening a notice goes to its organisation, and marks it only when it is unread" <|
            \_ ->
                let
                    half =
                        step (read (body [ 2, 1 ] [ 2 ])) loaded
                in
                [ 2, 1 ]
                    |> List.map (\id -> ( told (Bell.OpenItem id) half, (step (Bell.OpenItem id) half).asked ))
                    |> Expect.equal [ ( [ Go "/tenants/3" ], 1 ), ( [ Go "/tenants/3" ], 0 ) ]
        , test "a session that has ended is told, also from a mark" <|
            \_ ->
                let
                    ended =
                        KlarApi.Answered 401 """{"code":"unauthorized"}"""
                in
                [ told (read ended) loaded, told (marked [ 2 ] ended loaded) loaded ]
                    |> Expect.equal [ [ SessionEnded ], [ SessionEnded ] ]
        ]
