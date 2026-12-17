module Ui exposing (changes, frame, pageHeader, statusTone, trail)

{-| Small helpers the page modules share: the page frame and the status tones. Nothing here
knows a screen.
-}

import Html exposing (Html)
import Klar.Card as Card
import Klar.Diff as Diff
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Time


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "trial" ->
            Theme.Info

        "active" ->
            Theme.Success

        "suspended" ->
            Theme.Warning

        "pendingDeletion" ->
            Theme.Danger

        _ ->
            Theme.Neutral


pageHeader : { title : String, subtitle : String, actions : List (Html msg) } -> Html msg
pageHeader config =
    PageHeader.view
        ([ PageHeader.title config.title ]
            ++ (if String.isEmpty config.subtitle then
                    []

                else
                    [ PageHeader.subtitle config.subtitle ]
               )
            ++ (if List.isEmpty config.actions then
                    []

                else
                    -- KLAR GAP: PageHeader.actions moves below the title when narrow, but the
                    -- row of actions does not wrap: at 390 px the third button of Billing and of
                    -- the tenant overview runs past the right edge (clipped, no page scroll). A
                    -- Layout.row with wrap (and fill) inside the actions did not help; no fallback.
                    [ PageHeader.actions config.actions ]
               )
        )


{-| The frame of a page: the header, then the body.
-}
frame : { title : String, subtitle : String, actions : List (Html msg) } -> Html msg -> Html msg
frame config body =
    Layout.stack [ Layout.gap 4 ] [ pageHeader config, body ]


{-| The trail of one record: the audit rows that name it, newest first, as a compact timeline in
a card. Every detail page that shows "what happened here" uses this one view.
-}
trail :
    Settings
    -> { id : String, title : String, empty : String, rows : List { r | id : Int, at : Time.Posix, userName : String, summary : String } }
    -> Html msg
trail settings config =
    Card.view [ Card.title config.title ]
        [ if List.isEmpty config.rows then
            Text.paragraph config.empty

          else
            Timeline.view [ Timeline.ariaLabel config.title, Timeline.compact, Timeline.id config.id, Timeline.settings settings ]
                (List.map
                    (\row ->
                        Timeline.event ("trail-" ++ String.fromInt row.id) row.at row.summary
                            |> Timeline.withAuthor row.userName
                    )
                    config.rows
                )
        ]


{-| The changed fields of an audit row as a `Diff`, or a sentence when the row recorded none.
-}
changes : Settings -> String -> String -> List { field : String, before : Maybe String, after : Maybe String } -> Html msg
changes settings title empty list =
    Card.view [ Card.title title ]
        [ if List.isEmpty list then
            Text.paragraph empty

          else
            Diff.viewStatic [ Diff.ariaLabel title, Diff.settings settings ]
                (Diff.fields (List.map (\c -> { label = c.field, before = c.before, after = c.after }) list))
        ]
