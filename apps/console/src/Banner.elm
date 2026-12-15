module Banner exposing (countDown, stop, tickMs, view)

{-| The slot above the page for banners: a stack of `Alert.banner`s. A staff member who views as a
member sees who, as whom, in which mode, the minutes left and Stop, on every route until the
session ends. The minutes count down from `leftMs`, the time the server said was left at its last
answer: the browser's clock and the server's may differ (`--clock`), so they are never compared.
-}

import Api
import Api.Session exposing (Session)
import Copy.Support as Texts
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


{-| How often the clock of a session ticks, in milliseconds.
-}
tickMs : Int
tickMs =
    15000


{-| Stop viewing: ends the caller's own session; the answer is the tenant that was viewed.
-}
stop : Locale -> String -> (Result Api.Failure Int -> msg) -> Cmd msg
stop locale key toMsg =
    Api.request
        { locale = locale
        , method = "DELETE"
        , path = "/api/impersonations/current"
        , key = key
        , body = Just (Encode.object [])
        , decoder = Decode.field "tenantId" Decode.int
        , toMsg = toMsg
        }


{-| One tick later: the session with less time left, and whether the time is up.
-}
countDown : Session -> ( Session, Bool )
countDown session =
    case session.impersonation of
        Just viewing ->
            let
                left =
                    viewing.leftMs - tickMs
            in
            ( { session | impersonation = Just { viewing | leftMs = left } }, left <= 0 )

        Nothing ->
            ( session, False )


view : Settings -> Session -> msg -> List (AppShell.Attribute msg)
view settings signedIn onStop =
    case ( signedIn.impersonation, signedIn.actor ) of
        ( Just viewing, Just actor ) ->
            let
                locale =
                    Settings.locale settings

                left =
                    max 0 (ceiling (toFloat viewing.leftMs / 60000))
            in
            [ AppShell.banner
                (Layout.stack [ Layout.gap 0 ]
                    [ Alert.view
                        [ Alert.banner
                        , Alert.tone Theme.Warning
                        , Alert.id "impersonation-banner"
                        , Alert.icon Icon.eye
                        , Alert.actions
                            [ Button.view [ Button.small, Button.id "impersonation-stop", Button.onClick onStop, Button.settings settings ] (Texts.stop locale) ]
                        , Alert.settings settings
                        ]
                        (Texts.bannerText locale { tenant = viewing.tenantName, member = signedIn.user.name, actor = actor.name }
                            ++ " - "
                            ++ Texts.bannerMode locale viewing.mode
                            ++ " - "
                            ++ Texts.minutesLeft locale left
                        )
                    ]
                )
            ]

        _ ->
            []
