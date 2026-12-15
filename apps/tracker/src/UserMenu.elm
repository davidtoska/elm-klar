module UserMenu exposing (languageButton, view)

{-| The account menu. With --demo it lists the demo users: choosing one switches the session
without typing a password.
-}

import Api exposing (DemoUser, Session)
import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Settings as Settings exposing (Settings)


{-| A button that switches between Norwegian and English.
-}
languageButton : Settings -> (Locale -> msg) -> Html msg
languageButton settings toMsg =
    let
        current =
            Settings.locale settings
    in
    Button.view
        [ Button.ghost
        , Button.small
        , Button.onClick
            (toMsg
                (if current == Locale.en then
                    Locale.nb

                 else
                    Locale.en
                )
            )
        , Button.settings settings
        ]
        (if current == Locale.en then
            "Norsk"

         else
            "English"
        )


view :
    { toMsg : Menu.Msg -> msg, switch : String -> msg, signOut : msg }
    -> Settings
    -> Locale
    -> Session
    -> List DemoUser
    -> Menu.State
    -> Html msg
view config settings l session demoUsers state =
    Menu.view config.toMsg
        [ Menu.kebab (Copy.accountMenu l)
        , Menu.alignEnd
        , Menu.settings settings
        , Menu.items
            (if session.demo && not (List.isEmpty demoUsers) then
                Menu.heading (Copy.switchDemoUser l)
                    :: List.map
                        (\user ->
                            Menu.item (user.name ++ " (" ++ user.role ++ ")") (config.switch user.email)
                                |> (if user.email == session.user.email then
                                        Menu.disabledItem

                                    else
                                        identity
                                   )
                        )
                        demoUsers
                    ++ [ Menu.separator, Menu.item (Copy.signOut l) config.signOut ]

             else
                [ Menu.item (Copy.signOut l) config.signOut ]
            )
        ]
        state
