module Page.SectionParts exposing (fillBar, historyPanel, machine, orDash, say, statusName, studentColumns)

{-| What the section screen draws from a section or an event alone: the fill bar, the status
machine and its events, the history timeline, and the small text helpers (S6).
-}

import Api.Sections exposing (Event, Roster, RosterRow, Section)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.StateMachine as Machine
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Page.ListKit as ListKit
import Route


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


{-| From, to and the text of the button.
-}
statusEvents : Locale -> List ( String, String, String )
statusEvents locale =
    let
        cancel =
            say "Avlys gruppen" "Cancel section" locale
    in
    [ ( "planned", "open", say "Åpne gruppen" "Open section" locale )
    , ( "open", "closed", say "Avslutt gruppen" "Close section" locale )
    , ( "planned", "cancelled", cancel )
    , ( "open", "cancelled", cancel )
    ]


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "planned" ->
            say "Planlagt" "Planned" locale

        "open" ->
            say "Åpen" "Open" locale

        "closed" ->
            say "Avsluttet" "Closed" locale

        _ ->
            say "Avlyst" "Cancelled" locale


{-| The section statuses as a machine; the event is the status it leads to.
-}
machine : Locale -> Section -> Machine.Machine String String
machine locale s =
    { states = List.map (\st -> { id = st, label = statusName locale st, terminal = st == "closed" || st == "cancelled" }) [ "planned", "open", "closed", "cancelled" ]
    , transitions = List.map (\( from, to, label ) -> { from = from, to = to, event = to, label = label }) (statusEvents locale)
    , current = s.status
    }


fillBar : Settings.Settings -> Locale -> Section -> Html msg
fillBar settings locale s =
    Progress.view
        [ Progress.outOf s.enrolled s.capacity
        , Progress.valueText (String.fromInt s.enrolled ++ " / " ++ String.fromInt s.capacity)
        , Progress.showValue
        , Progress.label (say "Fylt" "Filled" locale)
        , Progress.tone
            (if s.enrolled >= s.capacity then
                Theme.Warning

             else
                Theme.Primary
            )
        , Progress.settings settings
        ]


eventText : Locale -> Event -> String
eventText locale e =
    let
        what =
            case e.kind of
                "enrolled" ->
                    say "meldt på" "enrolled" locale

                "waitlisted" ->
                    say "satt på venteliste" "put on the waiting list" locale

                "promoted" ->
                    say "flyttet opp fra ventelisten" "promoted from the waiting list" locale

                "skipped" ->
                    say "hoppet over på ventelisten" "skipped on the waiting list" locale

                "dropped" ->
                    say "meldt av" "dropped" locale

                "moved" ->
                    say "byttet gruppe" "changed section" locale

                "withdrawn" ->
                    say "meldt ut av skolen" "withdrawn from the school" locale

                "override" ->
                    say "regel overstyrt" "rule overridden" locale

                other ->
                    other
    in
    e.student ++ ": " ++ what


orDash : String -> String
orDash value =
    if String.isEmpty value then
        "–"

    else
        value


historyPanel : Context -> msg -> Remote Roster -> Html msg
historyPanel context retry roster =
    let
        locale =
            Settings.locale context.settings

        toEvent e =
            Timeline.event (String.fromInt e.id) e.at (eventText locale e)
                |> (if String.isEmpty e.note then
                        identity

                    else
                        Timeline.withDescription e.note
                   )
                |> (if String.isEmpty e.actor then
                        identity

                    else
                        Timeline.withAuthor e.actor
                   )
    in
    Timeline.viewRemote
        [ Timeline.settings context.settings
        , Timeline.onRetry retry
        , Timeline.id "section-history"
        , Timeline.ariaLabel (say "Historikk" "History" locale)
        , Timeline.emptyTitle (say "Ingen hendelser" "No events" locale)
        ]
        (Remote.map (.events >> List.map toEvent) roster)


studentColumns : (String -> RosterRow -> msg) -> Settings.Settings -> Locale -> Bool -> List (Table.Column RosterRow msg)
studentColumns askDrop settings locale canDrop =
    [ Table.text (Table.columnId "name")
        (say "Navn" "Name" locale)
        .name
        [ Table.minWidth 200
        , Table.cell
            (\r ->
                Layout.row [ Layout.gap 2 ]
                    [ ListKit.link settings (Route.StudentDetail r.studentId) r.name
                    , if r.medical then
                        Badge.view [ Badge.tone Theme.Danger, Badge.settings settings ] (say "Medisinsk" "Medical" locale)

                      else
                        Html.text ""
                    ]
            )
        ]
    , Table.text (Table.columnId "number") (say "Nummer" "Number" locale) .number [ Table.width 120 ]
    , Table.text (Table.columnId "group") (say "Klasse" "Group" locale) .group [ Table.width 100 ]
    , Table.text (Table.columnId "override") (say "Overstyrt" "Override" locale) (.overrideReason >> orDash) [ Table.minWidth 160, Table.unsortable ]
    ]
        ++ (if canDrop then
                [ Table.text (Table.columnId "drop")
                    (say "Handling" "Action" locale)
                    (\_ -> "")
                    [ Table.width 130
                    , Table.unsortable
                    , Table.cell
                        (\r ->
                            let
                                opener =
                                    "section-drop-" ++ String.fromInt r.id
                            in
                            Button.view
                                [ Button.small
                                , Button.secondary
                                , Button.id opener
                                , Button.onClick (askDrop opener r)
                                , Button.title (say "Meld av " "Drop " locale ++ r.name)
                                , Button.settings settings
                                ]
                                (say "Meld av" "Drop" locale)
                        )
                    ]
                ]

            else
                []
           )
