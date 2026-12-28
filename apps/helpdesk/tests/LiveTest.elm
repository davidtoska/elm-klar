module LiveTest exposing (suite)

{-| The bell: what is marked is so on the screen at once, and is as it was again when the server did not take it.
And the settings of the person who signs in.
-}

import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.Overlay as Overlay
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Live
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time
import Types


step : Live.Msg -> Live.State -> Live.State
step msg state =
    case Live.update Locale.en msg state of
        ( next, _, _ ) ->
            next


{-| The answer to a mark of these notifications.
-}
answer : List Int -> KlarApi.Answer -> Live.Msg
answer ids given =
    KlarApi.writeAnew { method = "POST", url = "/api/notifications/read", body = Nothing } (D.succeed ()) (KlarApi.keys "other")
        |> Tuple.second
        |> (\request -> Live.Marked ids (request.read given))


refused : KlarApi.Answer
refused =
    KlarApi.Answered 503 """{"message":"Closed for the night."}"""


{-| Three notifications, of which 1 and 2 are unread.
-}
loaded : Live.State
loaded =
    let
        item id =
            { id = id, kind = "reply", route = Nothing, title = "", body = "", at = Time.millisToPosix 0, read = id == 3 }
    in
    Live.init (KlarApi.keys "seed") |> step (Live.GotNotifications (Ok { items = List.map item [ 1, 2, 3 ], unread = 2 }))


shown : Live.State -> ( List ( Int, Bool ), Int )
shown state =
    ( List.map (\item -> ( item.id, item.read )) state.items, state.unread )


browser : Settings
browser =
    Settings.default |> Settings.withLocale Locale.nb


look : Settings -> ( String, Theme.Mode, Theme.Density )
look settings =
    ( Locale.toCode (Settings.locale settings), Settings.mode settings, Settings.density settings )


{-| Somebody with these preferences, after one who chose English, dark and compact.
-}
signedIn : Maybe E.Value -> ( String, Theme.Mode, Theme.Density )
signedIn preferences =
    browser
        |> Settings.withLocale Locale.en
        |> Settings.withMode Theme.Dark
        |> Settings.withDensity Theme.Compact
        |> Types.withPreferences browser preferences
        |> look


suite : Test
suite =
    describe "The bell and the settings of the person"
        [ test "a dismissal the server did not take brings the notification back" <|
            \_ ->
                [ step (Live.DismissOne 2) loaded, loaded |> step (Live.DismissOne 2) |> step (answer [ 2 ] refused) ]
                    |> List.map shown
                    |> Expect.equal [ ( [ ( 1, False ), ( 3, True ) ], 1 ), shown loaded ]
        , test "so does a mark, without undoing what was marked beside it" <|
            \_ ->
                loaded
                    |> step (Live.ReadMany [ 1 ])
                    |> step (Live.ReadMany [ 2, 3 ])
                    |> step (answer [ 2, 3 ] KlarApi.NoAnswer)
                    |> step (answer [ 1 ] (KlarApi.Answered 204 ""))
                    |> shown
                    |> Expect.equal ( [ ( 1, True ), ( 2, False ), ( 3, True ) ], 1 )
        , test "the failure says that nothing was changed, and why" <|
            \_ ->
                loaded
                    |> step (Live.DismissOne 2)
                    |> step (answer [ 2 ] refused)
                    |> Live.overlays Settings.default
                    |> (\overlays -> Overlay.host { attributes = [], page = [], overlays = overlays })
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "The notifications were not changed", Selector.text "Closed for the night." ]
        , test "somebody who never chose gets the language and the look of the browser" <|
            \_ -> signedIn Nothing |> Expect.equal (look browser)
        , test "what was chosen wins, and the browser has the rest" <|
            \_ -> signedIn (Just (E.object [ ( "locale", E.string "en" ) ])) |> Expect.equal ( "en", Settings.mode browser, Settings.density browser )
        ]
