module LibraryAdditionsTest exposing (suite)

import Expect
import Html
import Html.Attributes as Attr
import Klar
import Klar.Checkbox as Checkbox
import Klar.Color as Color
import Klar.CommentThread as CommentThread
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale
import Klar.NotificationCenter as NotificationCenter
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.Timeline as Timeline
import Klar.Toast as Toast
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S
import Time


type alias GridRow =
    { id : String, name : String, price : Int }


gridAttrs : List (Grid.Attribute String GridRow ())
gridAttrs =
    [ Grid.rowId Ids.string .id
    , Grid.ariaLabel "Prices"
    , Grid.remote (Remote.Loaded [ { id = "r1", name = "Widget", price = 10 } ])
    , Grid.columns
        [ Grid.text (Grid.columnId "name") { header = "Name", get = .name, set = \v r -> { r | name = v } } |> Grid.wrap
        , Grid.number (Grid.columnId "price") { header = "Price", get = \r -> Just (toFloat r.price), set = \v r -> { r | price = v |> Maybe.map round |> Maybe.withDefault r.price } }
        ]
    ]


suite : Test
suite =
    describe "Extracted library additions"
        [ test "Klar.neighbour returns next item, falling back to previous" <|
            \_ ->
                Expect.all
                    [ \_ -> Expect.equal (Just "c") (Klar.neighbour "b" [ "a", "b", "c" ])
                    , \_ -> Expect.equal (Just "b") (Klar.neighbour "a" [ "a", "b", "c" ])
                    , \_ -> Expect.equal (Just "b") (Klar.neighbour "c" [ "a", "b", "c" ])
                    , \_ -> Expect.equal Nothing (Klar.neighbour "a" [ "a" ])
                    , \_ -> Expect.equal Nothing (Klar.neighbour "x" [ "a", "b" ])
                    ]
                    ()
        , test "Locale.fromLanguageTag parses BCP-47 and Accept-Language with q weights and q=0" <|
            \_ ->
                Expect.all
                    [ \_ -> Expect.equal Locale.nb (Locale.fromLanguageTag "nb-NO,en;q=0.8")
                    , \_ -> Expect.equal Locale.en (Locale.fromLanguageTag "en-US;q=0.9,nb;q=0.5")
                    , \_ -> Expect.equal Locale.en (Locale.fromLanguageTag "nb;q=0,en;q=0.5")
                    , \_ -> Expect.equal Locale.nb (Locale.fromLanguageTag "nn-NO")
                    , \_ -> Expect.equal Locale.en (Locale.fromLanguageTag "")
                    ]
                    ()
        , test "Settings.Saving tracks coalesced saves without dropping latest request" <|
            \_ ->
                let
                    ( s1, t1 ) =
                        Settings.requestSave Settings.idleSaving

                    ( s2, t2 ) =
                        Settings.requestSave s1

                    ( s3, retry ) =
                        case t1 of
                            Just token ->
                                Settings.saveFinished token s2

                            Nothing ->
                                ( s2, Nothing )

                    ( s4, done ) =
                        case retry of
                            Just token ->
                                Settings.saveFinished token s3

                            Nothing ->
                                ( s3, Nothing )
                in
                Expect.all
                    [ \_ -> Expect.equal False (Settings.isSaving Settings.idleSaving)
                    , \_ -> Expect.equal True (Settings.isSaving s1)
                    , \_ -> Expect.equal Nothing t2
                    , \_ -> Expect.equal True (Settings.isSaving s3)
                    , \_ -> Expect.equal True (retry /= Nothing)
                    , \_ -> Expect.equal False (Settings.isSaving s4)
                    , \_ -> Expect.equal Nothing done
                    ]
                    ()
        , test "Theme.css emits CSS custom properties" <|
            \_ ->
                Expect.equal True (String.contains "--klar-" (Theme.css Theme.teal Theme.Light))
        , test "ListItem.color and Checkbox.color render color swatch dots" <|
            \_ ->
                let
                    item =
                        ListItem.view
                            [ ListItem.color (Color.rgb 255 0 0)
                            , ListItem.href (Link.internal "#/orders/1")
                            ]
                            "Order 1"

                    disabledItem =
                        ListItem.view
                            [ ListItem.href (Link.external "https://example.com" |> Maybe.withDefault (Link.internal "#/"))
                            , ListItem.disabled True
                            ]
                            "External"

                    checkbox =
                        Checkbox.view [ Checkbox.label "Urgent", Checkbox.color (Color.rgb 0 128 0) ]
                in
                Expect.all
                    [ \_ -> Query.fromHtml item |> Query.has [ S.tag "a", S.attribute (Attr.href "#/orders/1") ]
                    , \_ -> Query.fromHtml item |> Query.has [ S.class "klar-dot" ]
                    , \_ -> Query.fromHtml disabledItem |> Query.has [ S.attribute (Attr.target "_self") ]
                    , \_ -> Query.fromHtml checkbox |> Query.has [ S.class "klar-dot" ]
                    ]
                    ()
        , test "Timeline.withHref accepts Link.Target" <|
            \_ ->
                Timeline.view []
                    [ Timeline.event "e1" (Time.millisToPosix 1000) "Shipped"
                        |> Timeline.withHref (Link.internal "#/shipments/1")
                    ]
                    |> Query.fromHtml
                    |> Query.has [ S.tag "a", S.attribute (Attr.href "#/shipments/1") ]
        , test "Toast.actions renders multiple action buttons" <|
            \_ ->
                let
                    ( stack, _ ) =
                        Toast.init "t"
                            |> Toast.push
                                [ Toast.message "Deleted."
                                , Toast.actions [ ( "Undo", Ok "undo" ), ( "Details", Ok "details" ) ]
                                ]
                in
                Overlay.host { attributes = [], page = [], overlays = [ Toast.view (\_ -> Err ()) [] stack ] }
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ S.tag "button", S.text "Undo" ]
                        , Query.has [ S.tag "button", S.text "Details" ]
                        ]
        , test "TimeGrid.creatable False omits create help text" <|
            \_ ->
                TimeGrid.init "tg"
                    |> TimeGrid.view identity
                        [ TimeGrid.ariaLabel "Calendar"
                        , TimeGrid.creatable False
                        ]
                    |> Query.fromHtml
                    |> Query.hasNot [ S.text "Enter starts a new event" ]
        , test "CommentThread supports allowReplies False, authorHref, and authorImage" <|
            \_ ->
                let
                    comment =
                        CommentThread.comment { id = "c1", author = "Ada", at = Time.millisToPosix 1000, body = "Hello" }
                            |> CommentThread.authorHref (Link.internal "#/users/ada")
                            |> CommentThread.authorImage "https://example.com/ada.png"

                    rendered =
                        CommentThread.init "ct"
                            |> CommentThread.view identity
                                [ CommentThread.allowReplies False
                                ]
                                { ids = Ids.string, label = "Comments", comments = Remote.Loaded [ comment ] }
                in
                Query.fromHtml rendered
                    |> Expect.all
                        [ Query.has [ S.tag "a", S.attribute (Attr.href "#/users/ada") ]
                        , Query.has [ S.class "klar-avatar__image" ]
                        , Query.hasNot [ S.text "Reply" ]
                        ]
        , test "DataGrid.unreadable reports problems, blocks saving, and clears when edited and accepted or row removed" <|
            \_ ->
                let
                    flagged =
                        Grid.init "dg"
                            |> Grid.unreadable gridAttrs
                                [ { id = "r1", column = Grid.columnId "price", text = "abc", problem = "Not a number" } ]

                    removedAttrs =
                        [ Grid.rowId Ids.string .id
                        , Grid.ariaLabel "Prices"
                        , Grid.remote (Remote.Loaded [])
                        , Grid.columns
                            [ Grid.text (Grid.columnId "name") { header = "Name", get = .name, set = \v r -> { r | name = v } } |> Grid.wrap
                            , Grid.number (Grid.columnId "price") { header = "Price", get = \r -> Just (toFloat r.price), set = \v r -> { r | price = v |> Maybe.map round |> Maybe.withDefault r.price } }
                            ]
                        ]

                    acceptedAfterRemoval =
                        Grid.accept removedAttrs flagged

                    fixed =
                        flagged
                            |> Grid.setCells gridAttrs [ { id = "r1", column = Grid.columnId "price", text = "10" } ]

                    acceptedAfterFix =
                        Grid.accept gridAttrs fixed
                in
                Expect.all
                    [ \_ -> Expect.equal 1 (List.length (Grid.problems gridAttrs flagged))
                    , \_ -> Expect.equal False (Grid.canSave gridAttrs flagged)
                    , \_ -> Expect.equal 0 (List.length (Grid.problems removedAttrs acceptedAfterRemoval))
                    , \_ -> Expect.equal 0 (List.length (Grid.problems gridAttrs acceptedAfterFix))
                    ]
                    ()
        , test "DataGrid.wrap adds wrapping class to cell" <|
            \_ ->
                Grid.view (\_ -> ()) gridAttrs (Grid.init "dg")
                    |> Query.fromHtml
                    |> Query.has [ S.class "klar-data-grid__cell--wrap" ]
        , test "NotificationCenter.bell and bellButton localize unread counts" <|
            \_ ->
                let
                    nb =
                        Settings.withLocale Locale.nb Settings.default

                    en =
                        Settings.withLocale Locale.en Settings.default
                in
                Expect.all
                    [ \_ -> Expect.equal "Varsler, 3 uleste" (NotificationCenter.bell nb 3)
                    , \_ -> Expect.equal "Notifications" (NotificationCenter.bell en 0)
                    , \_ ->
                        NotificationCenter.bellButton [] en 2
                            |> Query.fromHtml
                            |> Query.has [ S.tag "button", S.attribute (Attr.attribute "aria-label" "Notifications, 2 unread") ]
                    ]
                    ()
        ]
