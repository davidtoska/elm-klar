module Page.Invitations exposing (view)

{-| The invitations page: the meetings the person is invited to (`Page.Inbox`), and under them the
invitations to share a calendar and the notifications, which keep their place on the page
without a click.
-}

import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader


view : Context -> { meetings : Html msg, sharing : Html msg } -> Html msg
view ctx parts =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.invitations l)
            , PageHeader.subtitle (Copy.invitationsSubtitle l)
            ]
        , parts.meetings
        , parts.sharing
        ]
