module Shell exposing (actions, inboxCount, notice, otherLanguage, otherMode, printLight, settingsOf, signedOutNotice, startSettings, stillSignedIn, userMenu)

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
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Route exposing (Route)
import Ui


{-| How many requests wait in the Inbox, for the count in the navigation.
-}
inboxCount : Locale -> (Result Remote.Problem Int -> msg) -> Cmd msg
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
the stored preferences. A missing or malformed part falls back to the defaults. `browser` is
how the page is for somebody who has chosen nothing, and `settings` has what was last chosen
at this machine, for the sign-in page.
-}
startSettings : D.Value -> { seed : String, browser : Settings, settings : Settings }
startSettings raw =
    let
        field name decoder otherwise =
            D.decodeValue (D.field name decoder) raw |> Result.withDefault otherwise

        browser =
            Settings.default
                |> Settings.withTheme Theme.violet
                |> Settings.withLocale (Locale.fromCode (field "language" D.string "en") |> Maybe.withDefault Locale.en)
    in
    { seed = field "seed" D.string "seed"
    , browser = browser
    , settings = D.decodeValue (Settings.preferencesDecoder browser) (field "preferences" D.value (E.object [])) |> Result.withDefault browser
    }


{-| The settings of the person who signs in: what the server has stored of their choices, and the
browser's for the rest. What the last person at this machine chose is not theirs, and the server
words its answers in the browser's language for them.
-}
settingsOf : Settings -> D.Value -> Settings -> Settings
settingsOf browser stored settings =
    let
        unchosen =
            settings
                |> Settings.withLocale (Settings.locale browser)
                |> Settings.withMode (Settings.mode browser)
                |> Settings.withDensity (Settings.density browser)
    in
    D.decodeValue (Settings.preferencesDecoder unchosen) stored |> Result.withDefault unchosen


{-| Sign out, beside the page title. An icon with a name: the bar has room for it on a phone.
-}
actions : Settings -> msg -> List (Html msg)
actions settings signOut =
    [ Button.iconOnly [ Button.ghost, Button.small, Button.id "sign-out", Button.settings settings, Button.onClick signOut ] Icon.logOut (Copy.signOutLabel (Settings.locale settings)) ]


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
otherMode : Settings -> Settings
otherMode settings =
    Settings.withMode
        (if Settings.mode settings == Theme.Dark then
            Theme.Light

         else
            Theme.Dark
        )
        settings


{-| What stands above the sign-in form: that the session ended while the person worked (`ended`), or
a failure other than "no session yet".
-}
signedOutNotice : Locale -> Bool -> Remote Me -> Maybe String
signedOutNotice lang ended session =
    if ended then
        Just (Copy.sessionExpired lang)

    else
        case session of
            Remote.Failed problem ->
                if KlarApi.sessionEnded problem then
                    Nothing

                else
                    Just (Ui.explain lang problem)

            _ ->
                Nothing


{-| What to say when a sign-out failed: the session is still open on the server, so the
page stays. A session that had ended already is as good as signed out.
-}
stillSignedIn : Locale -> Result Remote.Problem () -> Maybe String
stillSignedIn lang result =
    case result of
        Ok () ->
            Nothing

        Err problem ->
            if KlarApi.sessionEnded problem then
                Nothing

            else
                Just (Locale.pick lang { nb = "Du er fortsatt innlogget. ", en = "You are still signed in. " } ++ Ui.explain lang problem)


notice : Settings -> msg -> Maybe ( Theme.Tone, String ) -> Html msg
notice settings dismiss shown =
    case shown of
        Nothing ->
            Html.text ""

        Just ( tone, message ) ->
            Alert.view [ Alert.tone tone, Alert.polite, Alert.onDismiss dismiss, Alert.settings settings ] message


{-| The menu beside the name. It is there from the first draw, because the buttons before it
would move under the pointer if it came later. "Switch demo user" joins it when a server run
with --demo has answered with its demo users: it signs in as that user and stays on the same
address.
-}
userMenu : { settings : Settings, toMsg : Menu.Msg -> msg, switch : String -> msg, users : List DemoUser, me : Me } -> Menu.State -> List (AppShell.Attribute msg)
userMenu config state =
    let
        lang =
            Settings.locale config.settings

        title =
            Locale.pick lang { nb = "Bytt demobruker", en = "Switch demo user" }
    in
    [ AppShell.userMenu
        (Menu.view config.toMsg
            [ Menu.kebab (Locale.pick lang { nb = "Kontomeny", en = "Account menu" })
            , Menu.alignEnd
            , Menu.settings config.settings
            , Menu.items
                ((Menu.link (Copy.navSettings lang) (Link.internal (Route.href Route.Settings)) |> Menu.withIcon Icon.settings)
                    :: (if List.isEmpty config.users then
                            []

                        else
                            Menu.heading title
                                :: List.map (\user -> Menu.radioItem (user.name ++ " (" ++ Ui.roleLabel lang user.role ++ ")") (user.email == config.me.user.email) (config.switch user.email)) config.users
                       )
                )
            ]
            state
        )
    ]
