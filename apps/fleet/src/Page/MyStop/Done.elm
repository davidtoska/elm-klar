module Page.MyStop.Done exposing (view)

{-| A stop that is recorded: the outcome, when, why, and the files.
-}

import Api.Driver exposing (Stop)
import Clock
import Context exposing (Context)
import Copy.Driver as Words
import Html exposing (Html)
import Klar.Card as Card
import Klar.ListItem as ListItem
import Klar.Settings as Settings
import Klar.Text as Text


view : Context -> Stop -> Html msg
view ctx s =
    let
        completed =
            case s.completedAt of
                Just at ->
                    [ Text.paragraph (Words.doneText ctx.locale (Settings.time ctx.settings at)) ]

                Nothing ->
                    []

        counted =
            case Words.countedParcels ctx.locale s of
                "" ->
                    []

                text ->
                    [ Text.paragraph text ]

        reason =
            if String.isEmpty s.failureReason then
                []

            else
                [ Text.paragraph
                    (if s.failureReason == "refused" then
                        Words.serviceWord ctx.locale s.service "refused"

                     else
                        Words.failureReason ctx.locale s.failureReason
                    )
                ]
    in
    Card.view [ Card.title (Words.outcome ctx.locale s.service s.status), Card.headingLevel 2, Card.id "stop-done" ]
        (completed
            ++ counted
            ++ reason
            ++ [ Text.caption (Clock.window s.windowFromMin s.windowToMin)
               , ListItem.list [ ListItem.ariaLabel (Words.word ctx.locale "added"), ListItem.settings ctx.settings ] (List.map (\f -> ListItem.view [] f.filename) s.files)
               ]
        )
