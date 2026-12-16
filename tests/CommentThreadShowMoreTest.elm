module CommentThreadShowMoreTest exposing (suite)

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.CommentThread as Thread
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S
import Time


type CommentId
    = CommentId Int


ids : Ids.Ids CommentId
ids =
    Ids.make { toKey = \(CommentId id) -> String.fromInt id, fromKey = String.toInt >> Maybe.map CommentId }


type Msg
    = ThreadMsg Thread.Msg
    | Post (Thread.Submission CommentId)


longText : String
longText =
    String.repeat 40 "The pallet was delivered to the wrong dock. "


comments : List (Thread.Comment CommentId)
comments =
    [ Thread.comment { id = CommentId 1, author = "Ada", body = "Short note.", at = Time.millisToPosix 0 }
    , Thread.comment { id = CommentId 2, author = "Grace", body = longText, at = Time.millisToPosix 1000 }
    ]


widget : List (Thread.Attribute CommentId Msg) -> List (Thread.Comment CommentId) -> Thread.State -> Html Msg
widget attributes list state =
    Thread.view ThreadMsg
        ([ Thread.onSubmit Post ] ++ attributes)
        { label = "Order discussion", ids = ids, comments = Remote.Loaded list }
        state


fresh : Thread.State
fresh =
    Thread.init "discussion"


attr : String -> String -> S.Selector
attr name value =
    S.attribute (Attr.attribute name value)


toggle : List S.Selector
toggle =
    [ S.tag "button", attr "aria-controls" "discussion-body-2" ]


{-| Presses the "Show more" button of the long comment and runs the message.
-}
press : Thread.State -> Thread.State
press state =
    case
        widget [] comments state
            |> Query.fromHtml
            |> Query.find toggle
            |> Event.simulate Event.click
            |> Event.toResult
    of
        Ok (ThreadMsg inner) ->
            Thread.update inner state |> Tuple.first

        _ ->
            state


suite : Test
suite =
    describe "Klar.CommentThread ids and long comments"
        [ test "the composer's text area has the id <id>-draft" <|
            \_ ->
                widget [] comments fresh
                    |> Query.fromHtml
                    |> Query.find [ S.tag "textarea" ]
                    |> Query.has [ S.id "discussion-draft" ]
        , test "a short comment gets no Show more button" <|
            \_ ->
                widget [] [ Thread.comment { id = CommentId 1, author = "Ada", body = "Short note.", at = Time.millisToPosix 0 } ] fresh
                    |> Query.fromHtml
                    |> Query.findAll [ S.tag "button", S.containing [ S.text "Show more" ] ]
                    |> Query.count (Expect.equal 0)
        , test "a long comment is cut with a Show more button that names its body" <|
            \_ ->
                widget [] comments fresh
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find toggle >> Query.has [ S.text "Show more", attr "aria-expanded" "false" ]
                        , Query.find [ S.id "discussion-body-2" ] >> Query.has [ S.text "The pallet was delivered" ]
                        , Query.findAll [ S.tag "button", S.containing [ S.text "Show more" ] ] >> Query.count (Expect.equal 1)
                        ]
        , test "pressing Show more opens the body and the button says Show less" <|
            \_ ->
                widget [] comments (press fresh)
                    |> Query.fromHtml
                    |> Query.find toggle
                    |> Query.has [ S.text "Show less", attr "aria-expanded" "true" ]
        , test "pressing Show less closes it again" <|
            \_ ->
                widget [] comments (press (press fresh))
                    |> Query.fromHtml
                    |> Query.find toggle
                    |> Query.has [ S.text "Show more", attr "aria-expanded" "false" ]
        , test "the button speaks Norwegian with a Norwegian locale" <|
            \_ ->
                widget [ Thread.settings (Settings.withLocale Locale.nb Settings.default) ] comments fresh
                    |> Query.fromHtml
                    |> Query.find toggle
                    |> Query.has [ S.text "Vis mer" ]
        , test "the button names the author of the comment" <|
            \_ ->
                widget [] comments fresh
                    |> Query.fromHtml
                    |> Query.find toggle
                    |> Query.has [ S.text "Show more of the comment by Grace" ]
        , test "the open button names the author too, in Norwegian with a Norwegian locale" <|
            \_ ->
                widget [ Thread.settings (Settings.withLocale Locale.nb Settings.default) ] comments fresh
                    |> Query.fromHtml
                    |> Query.find toggle
                    |> Query.has [ S.text "Vis mer av kommentaren fra Grace" ]
        , test "two long comments have different button names" <|
            \_ ->
                widget []
                    [ Thread.comment { id = CommentId 2, author = "Grace", body = longText, at = Time.millisToPosix 1000 }
                    , Thread.comment { id = CommentId 3, author = "Ada", body = longText, at = Time.millisToPosix 2000 }
                    ]
                    fresh
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.tag "button", attr "aria-controls" "discussion-body-2" ] >> Query.has [ S.text "by Grace" ]
                        , Query.find [ S.tag "button", attr "aria-controls" "discussion-body-3" ] >> Query.has [ S.text "by Ada" ]
                        ]
        , test "many line breaks make a body a candidate too" <|
            \_ ->
                widget [] [ Thread.comment { id = CommentId 7, author = "Ada", body = String.repeat 8 "- item\n", at = Time.millisToPosix 0 } ] fresh
                    |> Query.fromHtml
                    |> Query.findAll [ S.tag "button", attr "aria-controls" "discussion-body-7" ]
                    |> Query.count (Expect.equal 1)
        , test "an event is never cut" <|
            \_ ->
                widget [] [ Thread.event { id = CommentId 3, text = longText, at = Time.millisToPosix 0 } ] fresh
                    |> Query.fromHtml
                    |> Query.findAll [ S.tag "button", S.containing [ S.text "Show more" ] ]
                    |> Query.count (Expect.equal 0)
        , test "a removed comment has no body to cut" <|
            \_ ->
                widget [] [ Thread.comment { id = CommentId 2, author = "Grace", body = longText, at = Time.millisToPosix 0 } |> Thread.removed ] fresh
                    |> Query.fromHtml
                    |> Query.findAll [ S.tag "button", S.containing [ S.text "Show more" ] ]
                    |> Query.count (Expect.equal 0)
        , test "a duplicate id's second body has an id of its own" <|
            \_ ->
                widget [] [ Thread.comment { id = CommentId 2, author = "Grace", body = longText, at = Time.millisToPosix 0 }, Thread.comment { id = CommentId 2, author = "Ada", body = longText, at = Time.millisToPosix 1 } ] fresh
                    |> Query.fromHtml
                    |> Query.findAll [ S.tag "button", S.containing [ S.text "Show more" ] ]
                    |> Query.count (Expect.equal 2)
        , test "keys with a dash cannot give another body's id" <|
            \_ ->
                let
                    dashed =
                        Ids.make { toKey = identity, fromKey = Just }
                in
                Thread.view ThreadMsg
                    []
                    { label = "Discussion"
                    , ids = dashed
                    , comments =
                        Remote.Loaded
                            [ Thread.comment { id = "a", author = "Ada", body = longText, at = Time.millisToPosix 0 }
                            , Thread.comment { id = "a-toggle", author = "Grace", body = longText, at = Time.millisToPosix 1 }
                            ]
                    }
                    fresh
                    |> Query.fromHtml
                    |> Query.findAll [ S.id "discussion-body-a-toggle" ]
                    |> Query.count (Expect.equal 1)
        , test "acknowledge keeps an opened comment open" <|
            \_ ->
                let
                    opened =
                        press fresh |> Thread.setDraft "Thanks"

                    acknowledged =
                        case Thread.submission ids opened of
                            Just sent ->
                                Thread.acknowledge sent opened

                            Nothing ->
                                opened
                in
                widget [] comments acknowledged
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find toggle >> Query.has [ S.text "Show less" ]
                        , \_ -> Expect.equal "" (Thread.draft acknowledged)
                        ]
        , test "reset closes opened comments" <|
            \_ ->
                widget [] comments (Thread.reset (press fresh))
                    |> Query.fromHtml
                    |> Query.find toggle
                    |> Query.has [ S.text "Show more", attr "aria-expanded" "false" ]
        ]
