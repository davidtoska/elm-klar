module InboxTest exposing (suite)

import Context exposing (Context)
import Expect
import Klar.Api as KlarApi
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.Settings as Settings
import Notices
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


{-| An answer of the inbox: the ids of the notices, and those of them that are unread.
-}
body : List Int -> List Int -> KlarApi.Answer
body ids unread =
    let
        item id =
            """{"id":"""
                ++ String.fromInt id
                ++ ""","at":0,"kind":"note","params":{},"entity":"order","entityId":1,"unread":"""
                ++ (if List.member id unread then
                        "true}"

                    else
                        "false}"
                   )
    in
    KlarApi.Answered 200 ("""{"items":[""" ++ String.join "," (List.map item ids) ++ """],"unread":""" ++ String.fromInt (List.length unread) ++ "}")


read : KlarApi.Answer -> Notices.Msg
read answer =
    Notices.Got (KlarApi.inbox.read answer)


marked : List Int -> KlarApi.Answer -> Notices.Model -> Notices.Msg
marked ids answer model =
    KlarApi.markRead ids model.keys |> Tuple.second |> (\request -> Notices.Marked (request.read answer))


step : Notices.Msg -> Notices.Model -> Notices.Model
step msg model =
    case Notices.update ctx msg model of
        ( next, _, _ ) ->
            next


ctx : Context
ctx =
    Context.make Settings.default (Time.millisToPosix 0) Nothing


{-| The address a step goes to.
-}
address : Notices.Msg -> Notices.Model -> Maybe String
address msg model =
    case Notices.update ctx msg model of
        ( _, _, go ) ->
            go


loaded : Notices.Model
loaded =
    Notices.init (KlarApi.keys "seed")
        |> Notices.syncLive { unread = 2, newest = 2, answer = 1 }
        |> Tuple.first
        |> step Notices.Retry
        |> step (read (body [ 2, 1 ] [ 2, 1 ]))


shown : Notices.Model -> Maybe ( List Int, Int )
shown model =
    Remote.toMaybe model.inbox |> Maybe.map (\inbox -> ( List.map .id inbox.items, inbox.unread ))


refused : KlarApi.Answer
refused =
    KlarApi.Answered 403 """{"code":"forbidden"}"""


drawn : Notices.Model -> Query.Single Notices.Msg
drawn model =
    Overlay.host { attributes = [], page = [], overlays = [ Notices.overlay ctx (step Notices.Toggle model) ] }
        |> Query.fromHtml


suite : Test
suite =
    describe "the inbox behind the bell"
        [ test "a poll with the same numbers asks for nothing, one with a newer notice does" <|
            \_ ->
                [ { unread = 2, newest = 2, answer = 2 }, { unread = 2, newest = 3, answer = 2 }, { unread = 1, newest = 2, answer = 2 } ]
                    |> List.map (\news -> (Notices.syncLive news loaded |> Tuple.first).asked)
                    |> Expect.equal [ 0, 1, 1 ]
        , test "a poll that says what was marked here asks for nothing" <|
            \_ ->
                loaded
                    |> step (Notices.Read 2)
                    |> (\model -> step (marked [ 2 ] (body [ 2, 1 ] [ 1 ]) model) model)
                    |> Notices.syncLive { unread = 1, newest = 2, answer = 2 }
                    |> Tuple.first
                    |> (\model -> ( model.asked, shown model ))
                    |> Expect.equal ( 0, Just ( [ 2, 1 ], 1 ) )
        , test "an inbox that could not be read is asked for again by the next poll, though it says the same" <|
            \_ ->
                let
                    poll answer model =
                        Notices.syncLive { unread = 3, newest = 3, answer = answer } model |> Tuple.first

                    failed =
                        poll 2 loaded |> step (read KlarApi.NoAnswer)
                in
                [ failed, poll 2 failed, poll 3 failed ]
                    |> List.map .asked
                    |> Expect.equal [ 0, 0, 1 ]
        , test "an inbox older than the poll is asked for again by the next one" <|
            \_ ->
                loaded
                    |> (Notices.syncLive { unread = 3, newest = 3, answer = 2 } >> Tuple.first)
                    |> step (read (body [ 2, 1 ] [ 2, 1 ]))
                    |> (Notices.syncLive { unread = 3, newest = 3, answer = 3 } >> Tuple.first)
                    |> .asked
                    |> Expect.equal 1
        , test "a page message between two polls asks for nothing after a mark" <|
            \_ ->
                loaded
                    |> step (Notices.Read 2)
                    |> (\model -> step (marked [ 2 ] (body [ 2, 1 ] [ 1 ]) model) model)
                    |> (Notices.syncLive { unread = 2, newest = 2, answer = 1 } >> Tuple.first)
                    |> .asked
                    |> Expect.equal 0
        , test "an answer that comes while another is awaited is passed over, and the inbox is asked for once more" <|
            \_ ->
                let
                    waiting =
                        loaded |> step Notices.Retry |> step (Notices.Dismiss 2)

                    first =
                        step (marked [ 2 ] (body [ 1 ] [ 1 ]) waiting) waiting

                    old =
                        step (read (body [ 2, 1 ] [ 2, 1 ])) first

                    last =
                        step (read (body [ 1 ] [ 1 ])) old
                in
                [ waiting, first, old, last ]
                    |> List.map (\model -> ( model.asked, shown model ))
                    |> Expect.equal
                        [ ( 2, Just ( [ 2, 1 ], 2 ) )
                        , ( 1, Just ( [ 2, 1 ], 2 ) )
                        , ( 1, Just ( [ 2, 1 ], 2 ) )
                        , ( 0, Just ( [ 1 ], 1 ) )
                        ]
        , test "a mark that failed leaves the inbox as it was, and is told on its own until the next one" <|
            \_ ->
                let
                    failed answer =
                        loaded
                            |> step (Notices.Read 2)
                            |> (\model -> step (marked [ 2 ] answer model) model)

                    again =
                        failed KlarApi.NoAnswer |> step (Notices.Read 2)
                in
                [ failed KlarApi.NoAnswer, failed refused, again ]
                    |> List.map (\model -> ( model.inbox == loaded.inbox, model.asked, model.markFailed /= Nothing ))
                    |> Expect.equal [ ( True, 0, True ), ( True, 0, True ), ( True, 1, False ) ]
        , test "a mark that failed while the inbox is read: it is asked for once more. A refusal stays, a lost answer is told until then" <|
            \_ ->
                let
                    waiting =
                        loaded |> step Notices.Retry |> step (Notices.Read 2)

                    both answer =
                        waiting |> step (marked [ 2 ] answer waiting) |> step (read (body [ 3, 2, 1 ] [ 3, 2, 1 ]))

                    after answer =
                        step (read (body [ 3, 2, 1 ] [ 3, 2, 1 ])) (both answer)
                in
                [ both refused, after refused, both KlarApi.NoAnswer, after KlarApi.NoAnswer ]
                    |> List.map (\model -> ( model.asked, shown model, model.markFailed /= Nothing ))
                    |> Expect.equal
                        [ ( 1, Just ( [ 2, 1 ], 2 ), True )
                        , ( 0, Just ( [ 3, 2, 1 ], 3 ), True )
                        , ( 1, Just ( [ 2, 1 ], 2 ), True )
                        , ( 0, Just ( [ 3, 2, 1 ], 3 ), False )
                        ]
        , test "a lost answer is told as uncertain and a refusal as not changed, also after an inbox that could not be read" <|
            \_ ->
                let
                    failed answer =
                        loaded |> step (Notices.Read 2) |> (\model -> step (marked [ 2 ] answer model) model)

                    says yes no answer =
                        [ failed answer, failed answer |> step Notices.Retry |> step (read KlarApi.NoAnswer) ]
                            |> List.map (\model () -> drawn model |> Expect.all [ Query.has [ Selector.text yes ], Query.hasNot [ Selector.text no ] ])

                    uncertain =
                        "It is not certain that the notifications were changed"

                    unchanged =
                        "The notifications were not changed"
                in
                Expect.all
                    (List.concat
                        [ says uncertain unchanged KlarApi.NoAnswer
                        , says uncertain unchanged KlarApi.TimedOut
                        , says unchanged uncertain refused
                        ]
                    )
                    ()
        , test "a session that ended during a mark is no failed mark" <|
            \_ ->
                let
                    ended =
                        KlarApi.Answered 401 """{"code":"unauthorized"}"""
                in
                loaded
                    |> step (Notices.Read 2)
                    |> (\model -> step (marked [ 2 ] ended model) model)
                    |> (\model -> ( model.inbox == loaded.inbox, model.markFailed ))
                    |> Expect.equal ( True, Nothing )
        , test "a session that has ended is told, also from a mark" <|
            \_ ->
                let
                    ended =
                        KlarApi.Answered 401 """{"code":"unauthorized"}"""
                in
                [ read ended, marked [ 2 ] ended loaded ]
                    |> List.map (Notices.failure >> Maybe.map KlarApi.sessionEnded)
                    |> Expect.equal [ Just True, Just True ]
        , test "opening one marks it as read and goes to its record; one that is read is only opened" <|
            \_ ->
                let
                    oneRead =
                        loaded |> step (read (body [ 2, 1 ] [ 1 ]))
                in
                List.map (\model -> ( (step (Notices.Open 2) model).asked, address (Notices.Open 2) model )) [ loaded, oneRead ]
                    |> Expect.equal [ ( 1, Just "/orders/1" ), ( 0, Just "/orders/1" ) ]
        , test "before the inbox has come nothing is asked twice" <|
            \_ ->
                Notices.init (KlarApi.keys "seed")
                    |> (Notices.syncLive { unread = 2, newest = 2, answer = 1 } >> Tuple.first)
                    |> .asked
                    |> Expect.equal 0
        ]
