module Showcase.CalendarApplication exposing (view)

{-| A link to the independent calendar consumer. The website demonstrates the
Calendar component separately, without embedding another application.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Layout as Layout


view : Html msg
view =
    Layout.stack [ Layout.gap 3 ]
        [ Html.text "The standalone Calendar app has accounts, sharing and a Go/SQLite backend."
        , Html.div [ Attr.class "local-app-link" ]
            [ Html.a [ Attr.href "/calendar-app/", Attr.target "_blank", Attr.rel "noopener" ] [ Html.text "Open full calendar" ] ]
        , Html.a [ Attr.href "https://github.com/davidtoska/elm-klar/tree/main/apps/calendar", Attr.target "_blank", Attr.rel "noopener" ] [ Html.text "Source and setup" ]
        ]
