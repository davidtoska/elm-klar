module Page.Gallery.Examples exposing (preview, view)

{-| Standalone consumers with their own Elm client, Go HTTP server and SQLite data.
-}

import Html exposing (Html)
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Text as Text


view : Html msg
view =
    Layout.stack [ Layout.gap 4 ] [ Text.title "Applications", preview ]


preview : Html msg
preview =
    Layout.stack [ Layout.gap 4 ]
        [ Text.heading "Real applications"
        , Text.paragraph "Complete applications that use the public Klar API live in the separate elm-klar-apps repository, together with the companion klar-go backend and elm-klar-api client packages."
        , Layout.grid [ Layout.minColumn 300, Layout.gap 4 ]
            [ application "Northstar / Calendar"
                "A company workspace with 5,006 employees, 30,000 tasks, roles, approvals, shared calendars, invitations, notifications and Google Calendar synchronization."
                "calendar"
            , application "Kitchen Sink"
                "A broad API exercise: server queries, forms, file uploads, dashboards, review, collaboration and workflow definitions. Real persistence, explicit failure cases and retained remote data."
                "kitchen-sink"
            , application "Conduit / RealWorld"
                "A publishing community with articles, Markdown editing, comments, favorites, author feeds and profiles. Choose a demo identity with one click; no real login required."
                "realworld"
            ]
        ]


application : String -> String -> String -> Html msg
application title description directory =
    Card.view [ Card.title title, Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.paragraph description
            , Link.view []
                (Link.external ("https://github.com/davidtoska/elm-klar-apps/tree/main/apps/" ++ directory) |> Maybe.withDefault (Link.internal "#/components/examples"))
                "Source and setup"
            ]
        ]
