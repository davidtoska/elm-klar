module Page.Status exposing (noAccess, notFound, ofRecord)

{-| The two pages that stand for a result: an address the app does not know (or an event
the person may not know exists), and an address the role may not open. Both are drawn
inside the shell, with one `h1` of their own and a way back.
-}

import Context exposing (Context)
import Copy.Admin
import Copy.Event as Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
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


{-| The page of one record: `page`, or, when the server knows no such record, one sentence and the way
back to the list. An address that somebody wrote or kept is no fault to try again.
-}
ofRecord : Context -> { href : String, label : String } -> Remote a -> (() -> Html msg) -> Html msg
ofRecord ctx list record page =
    let
        l =
            Context.locale ctx

        missing =
            case record of
                Remote.Failed problem ->
                    Remote.kind problem == Remote.notFound

                _ ->
                    False
    in
    if missing then
        StatusPage.view
            [ StatusPage.title (Copy.recordMissingTitle l)
            , StatusPage.description (Copy.recordMissingHelp l)
            , StatusPage.actions [ Button.view [ Button.settings ctx.settings, Button.primary, Button.id "status-list", Button.href (Link.internal list.href) ] list.label ]
            , StatusPage.settings ctx.settings
            ]
            StatusPage.pageNotFound

    else
        page ()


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
        , StatusPage.description (Copy.noAccessDescription l (Copy.Admin.permission l permission))
        , StatusPage.actions [ actions ctx ]
        , StatusPage.settings ctx.settings
        ]
        StatusPage.forbidden
