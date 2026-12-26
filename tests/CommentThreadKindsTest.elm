module CommentThreadKindsTest exposing (suite)

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.CommentThread as Thread
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Menu as Menu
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
    | Edit CommentId
    | Delete CommentId
    | Save
    | Cancel


comments : List (Thread.Comment CommentId)
comments =
    [ Thread.comment { id = CommentId 1, author = "Ada", body = "Customer asked for a refund.", at = Time.millisToPosix 0 }
    , Thread.comment { id = CommentId 2, author = "Grace", body = "Check the warehouse stock first.", at = Time.millisToPosix 1000 } |> Thread.replyTo (CommentId 1) |> Thread.internal True
    , Thread.event { id = CommentId 3, text = "Ada changed status to Closed", at = Time.millisToPosix 2000 }
    ]


widget : List (Thread.Attribute CommentId Msg) -> Thread.State -> Html Msg
widget attributes state =
    Thread.view ThreadMsg
        ([ Thread.onSubmit Post ] ++ attributes)
        { label = "Order discussion", ids = ids, comments = Remote.Loaded comments }
        state


fresh : Thread.State
fresh =
    Thread.init "discussion"


items : CommentId -> List (Menu.Item Msg)
items id =
    [ Menu.item "Edit" (Edit id), Menu.item "Delete" (Delete id) |> Menu.danger ]


editingFirst : Bool -> Thread.Attribute CommentId Msg
editingFirst saving =
    editingId (CommentId 1) saving Nothing


editingId : CommentId -> Bool -> Maybe String -> Thread.Attribute CommentId Msg
editingId id saving error =
    Thread.editing (Just { id = id, editor = Html.textarea [ Attr.id "edit-comment" ] [], onSave = Save, onCancel = Cancel, saving = saving, error = error })


triggerOf : String -> List S.Selector
triggerOf name =
    [ attr "aria-haspopup" "menu", attr "aria-label" name ]


adaMenu : String
adaMenu =
    "Actions for comment by Ada, " ++ Settings.dateTime Settings.default (Time.millisToPosix 0)


graceMenu : String
graceMenu =
    "Actions for internal note by Grace, " ++ Settings.dateTime Settings.default (Time.millisToPosix 1000)


{-| The thread message an event on the element sends, run through `update`.
-}
step : List (Thread.Attribute CommentId Msg) -> List S.Selector -> ( String, Encode.Value ) -> Thread.State -> Result String ( Thread.State, Thread.Msg )
step attributes selectors event state =
    widget attributes state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate event
        |> Event.toResult
        |> Result.andThen
            (\msg ->
                case msg of
                    ThreadMsg inner ->
                        Ok ( Tuple.first (Thread.update inner state), inner )

                    _ ->
                        Err "Unexpected message"
            )


pointerClick : ( String, Encode.Value )
pointerClick =
    Event.custom "click" (Encode.object [ ( "detail", Encode.int 1 ) ])


isOpenFor : String -> Thread.State -> Expect.Expectation
isOpenFor name state =
    widget [ Thread.menu items ] state
        |> Query.fromHtml
        |> Expect.all
            [ Query.findAll [ attr "role" "menu" ] >> Query.count (Expect.equal 1)
            , Query.find (triggerOf name) >> Query.has [ attr "aria-expanded" "true" ]
            ]


attr : String -> String -> S.Selector
attr name value =
    S.attribute (Attr.attribute name value)


key : String -> ( String, Encode.Value )
key name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            ]
        )


suite : Test
suite =
    describe "Klar.CommentThread kinds, menu and editing"
        [ describe "Kinds"
            [ test "an internal note is named and labelled, not only tinted" <|
                \_ ->
                    widget [] fresh
                        |> Query.fromHtml
                        |> Query.find [ S.tag "article", attr "aria-label" "Internal note by Grace" ]
                        |> Expect.all
                            [ Query.has [ S.class "klar-comment-thread__comment--internal" ]
                            , Query.has [ S.text "Internal note" ]
                            ]
            , test "a public comment keeps its plain name" <|
                \_ ->
                    widget [] fresh
                        |> Query.fromHtml
                        |> Query.find [ S.tag "article", attr "aria-label" "Comment by Ada" ]
                        |> Query.hasNot [ S.class "klar-comment-thread__comment--internal" ]
            , test "Norwegian names and labels for an internal note" <|
                \_ ->
                    widget [ Thread.settings (Settings.withLocale Locale.nb Settings.default) ] fresh
                        |> Query.fromHtml
                        |> Query.find [ S.tag "article", attr "aria-label" "Intern merknad fra Grace" ]
                        |> Query.has [ S.text "Intern merknad" ]
            , test "an event is a compact line with no article and no Reply" <|
                \_ ->
                    widget [] fresh
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ S.class "klar-comment-thread__event" ] >> Query.has [ S.text "Ada changed status to Closed" ]
                            , Query.findAll [ S.tag "article" ] >> Query.count (Expect.equal 2)
                            , Query.findAll [ S.tag "button", S.containing [ S.text "Reply" ] ] >> Query.count (Expect.equal 2)
                            ]
            , test "events are not counted as comments" <|
                \_ ->
                    widget [] fresh |> Query.fromHtml |> Query.has [ S.text "2 loaded comments" ]
            , test "one comment is a comment, in both languages" <|
                \_ ->
                    let
                        one attributes =
                            Thread.view ThreadMsg
                                attributes
                                { label = "Comments", ids = Ids.int, comments = Remote.Loaded [ Thread.comment { id = 1, author = "Ada", body = "Hello", at = Time.millisToPosix 0 } ] }
                                fresh
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> one [] |> Query.has [ S.exactText "1 loaded comment" ]
                        , \_ -> one [ Thread.settings (Settings.withLocale Locale.nb Settings.default) ] |> Query.has [ S.exactText "1 innlastet kommentar" ]
                        ]
                        ()
            , test "internal does not turn an event into a note" <|
                \_ ->
                    Thread.view ThreadMsg
                        []
                        { label = "Order discussion", ids = ids, comments = Remote.Loaded [ Thread.event { id = CommentId 9, text = "Status changed", at = Time.millisToPosix 0 } |> Thread.internal True ] }
                        fresh
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.findAll [ S.tag "article" ] >> Query.count (Expect.equal 0)
                            , Query.has [ S.class "klar-comment-thread__event" ]
                            ]
            , test "an event's line carries the stable comment id" <|
                \_ ->
                    widget [] fresh |> Query.fromHtml |> Query.has [ S.id (Thread.commentId ids (CommentId 3) fresh), S.class "klar-comment-thread__event" ]
            ]
        , describe "Menu"
            [ test "each comment, but no event, gets a menu named after author and time" <|
                \_ ->
                    widget [ Thread.menu items ] fresh
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.findAll [ attr "aria-haspopup" "menu" ] >> Query.count (Expect.equal 2)
                            , Query.has [ attr "aria-label" ("Actions for comment by Ada, " ++ Settings.dateTime Settings.default (Time.millisToPosix 0)) ]
                            , Query.has [ attr "aria-label" ("Actions for internal note by Grace, " ++ Settings.dateTime Settings.default (Time.millisToPosix 1000)) ]
                            ]
            , test "an empty item list draws no button" <|
                \_ ->
                    widget [ Thread.menu (always []) ] fresh |> Query.fromHtml |> Query.findAll [ attr "aria-haspopup" "menu" ] |> Query.count (Expect.equal 0)
            , test "the keyboard opens the comment's menu and Enter sends the item's message" <|
                \_ ->
                    widget [ Thread.menu items ] fresh
                        |> Query.fromHtml
                        |> Query.findAll [ attr "aria-haspopup" "menu" ]
                        |> Query.first
                        |> Event.simulate (Event.custom "click" (Encode.object [ ( "detail", Encode.int 0 ) ]))
                        |> Event.toResult
                        |> Result.andThen
                            (\msg ->
                                case msg of
                                    ThreadMsg inner ->
                                        widget [ Thread.menu items ] (Tuple.first (Thread.update inner fresh))
                                            |> Query.fromHtml
                                            |> Query.find [ attr "role" "menu" ]
                                            |> Event.simulate (key "Enter")
                                            |> Event.toResult

                                    _ ->
                                        Err "Unexpected message"
                            )
                        |> Expect.equal (Ok (Edit (CommentId 1)))
            , test "opening a second comment's menu closes the first" <|
                \_ ->
                    case step [ Thread.menu items ] (triggerOf adaMenu) pointerClick fresh |> Result.andThen (\( a, _ ) -> step [ Thread.menu items ] (triggerOf graceMenu) pointerClick a) of
                        Ok ( state, _ ) ->
                            isOpenFor graceMenu state

                        Err problem ->
                            Expect.fail problem
            , test "a late message from a menu that closed does not close the open one" <|
                \_ ->
                    let
                        attributes =
                            [ Thread.menu items ]
                    in
                    case
                        step attributes (triggerOf adaMenu) pointerClick fresh
                            |> Result.andThen (\( a, _ ) -> step attributes [ S.class "klar-layer" ] Event.click a)
                            |> Result.andThen
                                (\( closed, lateFromAda ) ->
                                    step attributes (triggerOf graceMenu) pointerClick closed
                                        |> Result.map (\( graceOpen, _ ) -> Tuple.first (Thread.update lateFromAda graceOpen))
                                )
                    of
                        Ok state ->
                            isOpenFor graceMenu state

                        Err problem ->
                            Expect.fail problem
            , test "reset closes an open menu" <|
                \_ ->
                    case step [ Thread.menu items ] (triggerOf adaMenu) pointerClick fresh of
                        Ok ( state, _ ) ->
                            widget [ Thread.menu items ] (Thread.reset state) |> Query.fromHtml |> Query.findAll [ attr "role" "menu" ] |> Query.count (Expect.equal 0)

                        Err problem ->
                            Expect.fail problem
            , test "a removed comment gets no menu" <|
                \_ ->
                    Thread.view ThreadMsg
                        [ Thread.menu items ]
                        { label = "Order discussion", ids = ids, comments = Remote.Loaded [ Thread.comment { id = CommentId 1, author = "Ada", body = "Gone", at = Time.millisToPosix 0 } |> Thread.removed ] }
                        fresh
                        |> Query.fromHtml
                        |> Query.findAll [ attr "aria-haspopup" "menu" ]
                        |> Query.count (Expect.equal 0)
            , test "a duplicate id's second record gets no menu and no editor" <|
                \_ ->
                    let
                        draw attributes =
                            Thread.view ThreadMsg
                                attributes
                                { label = "Order discussion"
                                , ids = ids
                                , comments =
                                    Remote.Loaded
                                        [ Thread.comment { id = CommentId 1, author = "Ada", body = "First", at = Time.millisToPosix 0 }
                                        , Thread.comment { id = CommentId 1, author = "Ada", body = "Second", at = Time.millisToPosix 0 }
                                        ]
                                }
                                fresh
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> draw [ Thread.menu items ] |> Query.findAll [ attr "aria-haspopup" "menu" ] |> Query.count (Expect.equal 1)
                        , \_ -> draw [ editingFirst False ] |> Query.findAll [ S.id "edit-comment" ] |> Query.count (Expect.equal 1)
                        , \_ -> draw [ editingFirst False ] |> Query.has [ S.text "Second" ]
                        ]
                        ()
            , test "Norwegian menu names carry the kind" <|
                \_ ->
                    widget [ Thread.menu items, Thread.settings (Settings.withLocale Locale.nb Settings.default) ] fresh
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ attr "aria-label" ("Handlinger for kommentar fra Ada, " ++ Settings.dateTime (Settings.withLocale Locale.nb Settings.default) (Time.millisToPosix 0)) ]
                            , Query.has [ attr "aria-label" ("Handlinger for intern merknad fra Grace, " ++ Settings.dateTime (Settings.withLocale Locale.nb Settings.default) (Time.millisToPosix 1000)) ]
                            ]
            ]
        , describe "Editing"
            [ test "the application's editor replaces the body in a named group" <|
                \_ ->
                    widget [ editingFirst False ] fresh
                        |> Query.fromHtml
                        |> Query.find [ S.tag "article", attr "aria-label" "Comment by Ada" ]
                        |> Expect.all
                            [ Query.find [ attr "role" "group", attr "aria-label" "Edit comment by Ada" ] >> Query.has [ S.id "edit-comment" ]
                            , Query.hasNot [ S.text "Customer asked for a refund." ]
                            , Query.findAll [ S.tag "button", S.containing [ S.text "Reply" ] ] >> Query.count (Expect.equal 0)
                            ]
            , test "other comments are untouched" <|
                \_ ->
                    widget [ editingFirst False ] fresh |> Query.fromHtml |> Query.has [ S.text "Check the warehouse stock first." ]
            , test "Save sends the application's message" <|
                \_ ->
                    widget [ editingFirst False ] fresh |> Query.fromHtml |> Query.find [ S.tag "button", S.containing [ S.text "Save" ] ] |> Event.simulate Event.click |> Event.expect Save
            , test "Cancel sends the application's message" <|
                \_ ->
                    widget [ editingFirst False ] fresh |> Query.fromHtml |> Query.find [ S.tag "button", S.containing [ S.text "Cancel" ] ] |> Event.simulate Event.click |> Event.expect Cancel
            , test "Save and Cancel are blocked while saving" <|
                \_ ->
                    widget [ editingFirst True ] fresh
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ S.tag "button", S.containing [ S.text "Save" ] ] >> isBlocked
                            , Query.find [ S.tag "button", S.containing [ S.text "Cancel" ] ] >> isBlocked
                            ]
            , test "the editor's alert region is mounted empty and shows a failed save" <|
                \_ ->
                    Expect.all
                        [ \_ -> widget [ editingFirst False ] fresh |> Query.fromHtml |> Query.find [ attr "role" "group" ] |> Query.find [ attr "role" "alert" ] |> Query.hasNot [ S.class "klar-comment-thread__error" ]
                        , \_ -> widget [ editingId (CommentId 1) False (Just "Could not save") ] fresh |> Query.fromHtml |> Query.find [ attr "role" "group" ] |> Query.find [ attr "role" "alert" ] |> Query.has [ S.text "Could not save" ]
                        ]
                        ()
            , test "an internal note's editor group names the note" <|
                \_ ->
                    Expect.all
                        [ \_ -> widget [ editingId (CommentId 2) False Nothing ] fresh |> Query.fromHtml |> Query.has [ attr "role" "group", attr "aria-label" "Edit internal note by Grace" ]
                        , \_ -> widget [ editingId (CommentId 2) False Nothing, Thread.settings (Settings.withLocale Locale.nb Settings.default) ] fresh |> Query.fromHtml |> Query.has [ attr "role" "group", attr "aria-label" "Rediger intern merknad fra Grace" ]
                        ]
                        ()
            , test "an event or an id that is not loaded shows no editor" <|
                \_ ->
                    Expect.all
                        [ \_ -> widget [ editingId (CommentId 3) False Nothing ] fresh |> Query.fromHtml |> Query.hasNot [ S.id "edit-comment" ]
                        , \_ -> widget [ editingId (CommentId 99) False Nothing ] fresh |> Query.fromHtml |> Query.hasNot [ S.id "edit-comment" ]
                        ]
                        ()
            , test "the composer names an event target without an empty author" <|
                \_ ->
                    widget [] (Thread.setReplyTo ids (Just (CommentId 3)) fresh) |> Query.fromHtml |> Query.has [ S.text "Replying to an update" ]
            , test "Save is blocked while the history is stale" <|
                \_ ->
                    Thread.view ThreadMsg
                        [ editingFirst False ]
                        { label = "Order discussion", ids = ids, comments = Remote.refreshWith (Remote.Loaded comments) (Err (Remote.problem Remote.network)) (Time.millisToPosix 0) }
                        fresh
                        |> Query.fromHtml
                        |> Query.find [ S.tag "button", S.containing [ S.text "Save" ] ]
                        |> isBlocked
            , test "the edited comment hides its menu, so focus can go to the editor" <|
                \_ ->
                    widget [ editingFirst False, Thread.menu items ] fresh |> Query.fromHtml |> Query.findAll [ attr "aria-haspopup" "menu" ] |> Query.count (Expect.equal 1)
            , test "a removed comment shows no editor" <|
                \_ ->
                    Thread.view ThreadMsg
                        [ editingFirst False ]
                        { label = "Order discussion", ids = ids, comments = Remote.Loaded [ Thread.comment { id = CommentId 1, author = "Ada", body = "Gone", at = Time.millisToPosix 0 } |> Thread.removed ] }
                        fresh
                        |> Query.fromHtml
                        |> Query.hasNot [ S.id "edit-comment" ]
            , test "Norwegian Save and Cancel" <|
                \_ ->
                    widget [ editingFirst False, Thread.settings (Settings.withLocale Locale.nb Settings.default) ] fresh
                        |> Query.fromHtml
                        |> Expect.all [ Query.has [ S.text "Lagre" ], Query.has [ S.text "Avbryt" ], Query.has [ attr "aria-label" "Rediger kommentar fra Ada" ] ]
            ]
        ]


{-| Blocked without `disabled`, which would drop the focus of the button: it says so to a
screen reader and a click sends nothing.
-}
isBlocked : Query.Single Msg -> Expect.Expectation
isBlocked button =
    button
        |> Expect.all
            [ Query.has [ S.attribute (Attr.attribute "aria-disabled" "true") ]
            , Query.hasNot [ S.disabled True ]
            , Event.simulate Event.click >> Event.toResult >> Expect.err
            ]
