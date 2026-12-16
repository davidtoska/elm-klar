module Page.Status exposing (noAccess, notFound)

{-| The two pages that stand for a result: an address the app does not know (or an event
the person may not know exists), and an address the role may not open. Both are drawn
inside the shell, with one `h1` of their own and a way back.
-}

import Context exposing (Context)
import Copy.Event as Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.StatusPage as StatusPage


actions : Context -> Html msg
actions ctx =
    let
        l =
            Context.locale ctx
    in
    Layout.row [ Layout.gap 2 ]
        [ Button.view [ Button.settings ctx.settings, Button.primary, Button.id "status-calendar", Button.href (Link.internal "#/") ] (Copy.goToCalendar l)
        , Button.view [ Button.settings ctx.settings, Button.id "status-events", Button.href (Link.internal "#/events") ] (Copy.goToEvents l)
        ]


{-| Nothing here: an unknown address, an event that does not exist, or one the person has no role on
(the same page for both, so it does not tell which).
-}
notFound : Context -> Html msg
notFound ctx =
    let
        l =
            Context.locale ctx
    in
    StatusPage.view
        [ StatusPage.title (Copy.notFoundTitle l)
        , StatusPage.description (Copy.notFoundDescription l)
        , StatusPage.actions [ actions ctx ]
        , StatusPage.settings ctx.settings
        ]
        StatusPage.pageNotFound


{-| The page exists, but the role lacks the permission, which the page names.
-}
noAccess : Context -> String -> Html msg
noAccess ctx permission =
    let
        l =
            Context.locale ctx
    in
    StatusPage.view
        [ StatusPage.title (Copy.noAccessTitle l)
        , StatusPage.description (Copy.noAccessDescription l permission)
        , StatusPage.actions [ actions ctx ]
        , StatusPage.settings ctx.settings
        ]
        StatusPage.forbidden
