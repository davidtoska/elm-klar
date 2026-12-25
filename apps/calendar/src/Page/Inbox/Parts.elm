module Page.Inbox.Parts exposing (answerForm, bulk, dayView, facts, opensAt, setResponse, shown, summary)

{-| The views of the inbox that ask nothing: the bar for a common answer, what a row says about its invitation (and so what the search
finds), and the day of the person with the invitation drawn in it. And the answer as the page writes it before the server is asked again.
-}

import Api.Occurrences as Served exposing (Occurrence)
import Api.Replies as Replies exposing (Invitation)
import Context exposing (Context)
import Copy.Replies as Copy
import Html exposing (Html)
import Klar.BulkBar as BulkBar
import Klar.Button as Button
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.Toolbar as Toolbar
import Queue
import Time
import When


{-| The day that is open; `other` is whose it is when it is not the person's own.
-}
type alias Shown a =
    { a | other : Maybe String, dayItems : Remote (List Occurrence), grid : TimeGrid.State }


summary : Context -> Invitation -> String
summary ctx invitation =
    When.range ctx invitation.occurrence ++ " · " ++ invitation.organizerName


{-| The rows that the search of the queue shows.
-}
shown : Context -> String -> List Invitation -> List Invitation
shown ctx query =
    List.filter (\i -> Queue.found query (summary ctx i :: i.occurrence.title :: List.map .text (facts (Context.locale ctx) i)))


{-| The minute at the top of the day beside an invitation: an hour before the meeting.
-}
opensAt : Context -> Occurrence -> Int
opensAt ctx o =
    if o.allDay then
        8 * 60

    else
        max 0 (Time.toHour ctx.zone (Time.millisToPosix o.startMs) * 60 - 60)


facts : Locale -> Invitation -> List { text : String, tone : Maybe Theme.Tone }
facts l invitation =
    List.filterMap identity
        [ if invitation.clashes > 0 then
            Just { text = Copy.clash l, tone = Just Theme.Danger }

          else
            Nothing
        , Just
            { text = Copy.answerNames l invitation.occurrence.response
            , tone =
                Just
                    (case invitation.occurrence.response of
                        "accepted" ->
                            Theme.Success

                        "declined" ->
                            Theme.Neutral

                        "tentative" ->
                            Theme.Info

                        _ ->
                            Theme.Warning
                    )
            }
        ]


{-| The person's own day, read-only, with the invitation drawn as a proposal in it.
-}
dayView : { grid : TimeGrid.Msg -> msg, retry : msg } -> Context -> Shown a -> Invitation -> Html msg
dayView on ctx model invitation =
    let
        l =
            Context.locale ctx

        day =
            When.dayOf ctx invitation.occurrence

        toEvent o =
            let
                own =
                    o.calendarId == invitation.occurrence.calendarId && o.eventId == invitation.occurrence.eventId
            in
            TimeGrid.event (Served.key o)
                { title = o.title
                , when =
                    case ( o.allDay, o.from, o.to ) of
                        ( True, Just from, Just to ) ->
                            TimeGrid.AllDay { from = from, to = to }

                        _ ->
                            TimeGrid.Timed { start = Time.millisToPosix o.startMs, end = Time.millisToPosix o.endMs }
                }
                (if own then
                    [ TimeGrid.pending
                    , TimeGrid.tone
                        (if invitation.clashes > 0 then
                            Theme.Danger

                         else
                            Theme.Success
                        )
                    ]

                 else
                    [ TimeGrid.locked, TimeGrid.tone Theme.Neutral ]
                )

        events =
            Remote.map (List.filter (\o -> o.response /= "declined" || o.eventId == invitation.occurrence.eventId) >> List.map toEvent) model.dayItems
    in
    TimeGrid.view on.grid
        [ TimeGrid.ariaLabel (Copy.dayLabel l model.other (Format.dateLong l day))
        , TimeGrid.settings ctx.settings
        , TimeGrid.remote Ids.string { from = day, to = day } events
        , TimeGrid.readOnly True
        , TimeGrid.maxHeight 360
        , TimeGrid.onRetry on.retry
        , TimeGrid.workingHours [ { days = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ], from = 8 * 60, to = 17 * 60 } ]
        ]
        model.grid


setResponse : String -> Occurrence -> Occurrence
setResponse response occurrence =
    { occurrence | response = response }


{-| The bar above the queue: all the unanswered ones, and one answer to those that are checked.
-}
bulk : { pickWaiting : msg, clear : msg, reply : String -> msg } -> Context -> { sending : Bool, picked : Int, anyWaiting : Bool } -> Html msg
bulk on ctx now =
    let
        l =
            Context.locale ctx
    in
    BulkBar.view [ BulkBar.id "invitations-bulk", BulkBar.itemName (Copy.itemNames l), BulkBar.settings ctx.settings ]
        { toolbar =
            Toolbar.view [ Toolbar.ariaLabel (Copy.inboxTitle l) ]
                [ Button.view
                    [ Button.id "invitations-select"
                    , Button.settings ctx.settings
                    , Button.disabled (not now.anyWaiting)
                    , Button.onClick on.pickWaiting
                    ]
                    (Copy.selectWaiting l)
                ]
        , selected = now.picked
        , onClear = on.clear
        }
        (List.map
            (\response ->
                Button.view [ Button.id ("invitations-all-" ++ response), Button.settings ctx.settings, Button.loading now.sending, Button.onClick (on.reply response) ]
                    (Copy.answerNames l response)
            )
            Replies.answers
        )


{-| The note and the three answers.
-}
answerForm : { note : String -> msg, reply : String -> msg } -> Context -> { a | note : String, sending : Bool } -> Html msg
answerForm on ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 3 ]
        [ TextArea.view
            [ TextArea.id "invitation-note"
            , TextArea.label (Copy.noteLabel l)
            , TextArea.optionalText (Copy.addNote l)
            , TextArea.hint (Copy.noteHint l)
            , TextArea.rows 2
            , TextArea.maxLength 500
            , TextArea.value model.note
            , TextArea.onInput on.note
            , TextArea.settings ctx.settings
            ]
        , Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
            (List.map
                (\response ->
                    Button.view
                        ([ Button.id ("invitation-" ++ response), Button.settings ctx.settings, Button.loading model.sending, Button.onClick (on.reply response) ]
                            ++ (if response == "accepted" then
                                    [ Button.primary ]

                                else
                                    []
                               )
                        )
                        (Copy.answerNames l response)
                )
                Replies.answers
            )
        ]
