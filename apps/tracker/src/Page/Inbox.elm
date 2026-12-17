module Page.Inbox exposing (view)

{-| The Inbox (screen 4): the full page of the bell's list, one item for each issue. The items and
their actions live in `Live`, so the bell and this page always agree.
-}

import Context exposing (Context)
import Copy.Live as Text
import Html exposing (Html)
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings
import Live


view : Context -> Live.Model -> Html Live.Msg
view ctx live =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Text.inbox l), PageHeader.subtitle (Text.inboxHint l) ]
        , Card.view [] [ Live.center ctx.settings "inbox-list" live ]
        ]
