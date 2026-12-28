module Page.Gallery.Examples exposing (preview, view)

{-| Standalone consumers with their own Elm client, Go HTTP server and SQLite data.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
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
        , Text.paragraph "Complete applications that use the public Klar API. Each has an Elm client, a Go HTTP backend and persistent SQLite data. Run npm run dev in the repository to start the website and these applications together. Hosted documentation links to their source; the applications run locally."
        , Layout.grid [ Layout.minColumn 300, Layout.gap 4 ]
            [ application "Northstar / Calendar"
                "A company workspace with 5,006 employees, 30,000 tasks, roles, approvals, shared calendars, invitations, notifications and Google Calendar synchronization."
                "calendar"
                "/calendar-app/"
                [ ( "Company workspace", "/calendar-app/#/workplace" )
                , ( "Invitations and notifications", "/calendar-app/#/invitations" )
                , ( "Google connections", "/calendar-app/#/import" )
                ]
            , application "Kitchen Sink" "A broad API exercise: server queries, forms, file uploads, dashboards, review, collaboration and workflow definitions. Real persistence, explicit failure cases and retained remote data." "kitchen-sink" "/kitchen-sink-app/" []
            , application "Conduit / RealWorld" "A publishing community with articles, Markdown editing, comments, favorites, author feeds and profiles. Choose a demo identity with one click; no real login required." "realworld" "/realworld-app/" []
            ]
        ]


application : String -> String -> String -> String -> List ( String, String ) -> Html msg
application title description directory localUrl routes =
    Card.view [ Card.title title, Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.paragraph description
            , Html.div [ Attr.class "local-app-link" ]
                [ Layout.stack [ Layout.gap 2 ]
                    (Button.view [ Button.primary, Button.href (Link.internal localUrl), Button.newTab ] "Open local application"
                        :: List.map (\( label, href ) -> Button.view [ Button.href (Link.internal href), Button.newTab ] label) routes
                    )
                ]
            , Link.view [] (Link.external ("https://github.com/davidtoska/elm-klar/tree/main/apps/" ++ directory) |> Maybe.withDefault (Link.internal "#/components/examples")) "Source and setup"
            ]
        ]
