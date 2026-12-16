module Shell exposing (actions, inboxCount, notice, otherLanguage, otherMode, printLight, signedOutNotice, startSettings, userMenu)

{-| Parts of the shell that do not depend on its model: what `boot.js` hands over, the
notice above a page, the failure shown on the sign-in page and the demo-user menu.
-}

import Api
import Api.Session exposing (DemoUser, Me)
import Context exposing (Out(..))
import Copy
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Route exposing (Route)
import Ui


{-| How many requests wait in the Inbox, for the count in the navigation.
-}
inboxCount : Locale -> (Result Api.Failure Int -> msg) -> Cmd msg
inboxCount language toMsg =
    Api.get language "/api/inbox?pageSize=1" (D.field "total" D.int) toMsg


{-| The print documents are drawn in light mode whatever the person's mode is (COMMON 1.19).
-}
printLight : Route -> Settings -> Settings
printLight route settings =
    if Route.isPrint route then
        Settings.withMode Theme.Light settings

    else
        settings


{-| What `boot.js` hands over: a seed for the Idempotency-Keys, the browser's language and
the stored preferences. A missing or malformed part falls back to the defaults.
-}
startSettings : D.Value -> ( String, Settings )
startSettings raw =
    let
        field name decoder otherwise =
            D.decodeValue (D.field name decoder) raw |> Result.withDefault otherwise

        fallback =
            Settings.default
                |> Settings.withTheme Theme.violet
                |> Settings.withLocale (Locale.fromCode (field "language" D.string "en") |> Maybe.withDefault Locale.en)
    in
    ( field "seed" D.string "seed"
    , D.decodeValue (Settings.preferencesDecoder fallback) (field "preferences" D.value (E.object []))
        |> Result.withDefault fallback
    )


{-| The search and sign-out buttons beside the page title.
-}
actions : Settings -> msg -> msg -> List (Html msg)
actions settings search signOut =
    let
        lang =
            Settings.locale settings
    in
    [ Button.view [ Button.ghost, Button.small, Button.id "open-palette", Button.settings settings, Button.icon Icon.search, Button.onClick search ]
        (Locale.pick lang { nb = "Søk (Ctrl K)", en = "Search (Ctrl K)" })
    , Button.view [ Button.ghost, Button.small, Button.id "sign-out", Button.settings settings, Button.icon Icon.logOut, Button.onClick signOut ] (Copy.signOutLabel lang)
    ]


{-| The other language, as the request a page makes: the palette's "Switch language".
-}
otherLanguage : Settings -> Out
otherLanguage settings =
    ChooseLocale
        (if Settings.locale settings == Locale.nb then
            "en"

         else
            "nb"
        )


{-| The other of light and dark, for the palette's "Dark mode".
-}
otherMode : Settings -> Out
otherMode settings =
    SettingsChanged
        (Settings.withMode
            (if Settings.mode settings == Theme.Dark then
                Theme.Light

             else
                Theme.Dark
            )
            settings
        )


{-| A failure other than "no session yet" is shown above the sign-in form.
-}
signedOutNotice : Locale -> Remote Me -> Maybe String
signedOutNotice lang session =
    case session of
        Remote.Failed p ->
            if Remote.code p == Just "unauthenticated" then
                Nothing

            else if Remote.code p == Just "sessionExpired" then
                Just (Copy.sessionExpired lang)

            else
                Remote.detail lang p

        _ ->
            Nothing


notice : Settings -> msg -> Maybe ( Theme.Tone, String ) -> Html msg
notice settings dismiss shown =
    case shown of
        Nothing ->
            Html.text ""

        Just ( tone, message ) ->
            Alert.view [ Alert.tone tone, Alert.polite, Alert.onDismiss dismiss, Alert.settings settings ] message


{-| "Switch demo user" in the user menu, only when the server runs with --demo and
answered with its demo users. It signs in as that user and stays on the same address.
-}
userMenu : { settings : Settings, toMsg : Menu.Msg -> msg, switch : String -> msg, users : List DemoUser, me : Me } -> Menu.State -> List (AppShell.Attribute msg)
userMenu config state =
    let
        lang =
            Settings.locale config.settings

        title =
            Locale.pick lang { nb = "Bytt demobruker", en = "Switch demo user" }
    in
    if List.isEmpty config.users then
        []

    else
        [ AppShell.userMenu
            (Menu.view config.toMsg
                [ Menu.label title
                , Menu.alignEnd
                , Menu.settings config.settings
                , Menu.items
                    (Menu.heading title
                        :: List.map (\user -> Menu.radioItem (user.name ++ " (" ++ Ui.roleLabel lang user.role ++ ")") (user.email == config.me.user.email) (config.switch user.email)) config.users
                    )
                ]
                state
            )
        ]
