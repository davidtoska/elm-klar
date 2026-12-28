module NotificationCenterTest exposing (suite)

import Expect
import Html exposing (Html)
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.NotificationCenter as Notifications
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S
import Time


inbox : List (Notifications.Attribute Int msg) -> Html msg
inbox attributes =
    Notifications.view attributes
        { label = "Inbox"
        , ids = Ids.int
        , items =
            Remote.Loaded
                [ Notifications.notification { id = 1, title = "One", body = "Body", at = Time.millisToPosix 0, unread = True }
                , Notifications.notification { id = 2, title = "Two", body = "Body", at = Time.millisToPosix 0, unread = False }
                ]
        }


type Msg
    = ReadAll (List Int)
    | Filter Bool


allRead : List (Notifications.Attribute Int msg) -> Html msg
allRead attributes =
    Notifications.view attributes
        { label = "Inbox"
        , ids = Ids.int
        , items = Remote.Loaded [ Notifications.notification { id = 2, title = "Two", body = "Body", at = Time.millisToPosix 0, unread = False } ]
        }


suite : Test
suite =
    describe "Klar.NotificationCenter"
        [ test "without unreadCount the status counts the loaded items" <|
            \_ ->
                inbox [] |> Query.fromHtml |> Query.has [ S.text "1 unread of 2 loaded" ]
        , test "unreadCount gives the server's unread count" <|
            \_ ->
                inbox [ Notifications.unreadCount 57 ] |> Query.fromHtml |> Query.has [ S.text "57 unread · 2 loaded" ]
        , test "an unreadCount below the loaded unread items is ignored" <|
            \_ ->
                inbox [ Notifications.unreadCount 0 ] |> Query.fromHtml |> Query.has [ S.text "1 unread · 2 loaded" ]
        , test "unreadCount in Norwegian" <|
            \_ ->
                inbox [ Notifications.unreadCount 57, Notifications.settings (Settings.withLocale Locale.nb Settings.default) ]
                    |> Query.fromHtml
                    |> Query.has [ S.text "57 uleste · 2 innlastede" ]
        , test "unreadCount leaves the unread filter and onReadAll to the loaded items" <|
            \_ ->
                inbox [ Notifications.unreadCount 57, Notifications.unreadOnly True Filter, Notifications.onReadAll ReadAll ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ S.text "One" ]
                        , Query.hasNot [ S.text "Two" ]
                        , Query.find [ S.tag "button", S.containing [ S.text "Mark loaded as read" ] ] >> Event.simulate Event.click >> Event.expect (ReadAll [ 1 ])
                        ]
        , test "the unread filter says none are loaded while the server has unread" <|
            \_ ->
                allRead [ Notifications.unreadCount 3, Notifications.unreadOnly True Filter ]
                    |> Query.fromHtml
                    |> Query.has [ S.text "No unread notifications loaded" ]
        , test "the unread filter says none without a higher server count" <|
            \_ ->
                allRead [ Notifications.unreadOnly True Filter ]
                    |> Query.fromHtml
                    |> Expect.all [ Query.has [ S.text "No unread notifications" ], Query.hasNot [ S.text "No unread notifications loaded" ] ]
        , test "the none-loaded text in Norwegian" <|
            \_ ->
                allRead [ Notifications.unreadCount 3, Notifications.unreadOnly True Filter, Notifications.settings (Settings.withLocale Locale.nb Settings.default) ]
                    |> Query.fromHtml
                    |> Query.has [ S.text "Ingen uleste varsler er lastet inn" ]
        ]
