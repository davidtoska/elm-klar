module Page.Inbox.Parts exposing (dayView, facts)

{-| Two views of the inbox that ask nothing: what a row says about its invitation, and the day of the
person with the invitation drawn in it.
-}

import Api.Occurrences as Served exposing (Occurrence)
import Api.Replies as Replies exposing (Invitation)
import Context exposing (Context)
import Copy.Replies as Copy
import Html exposing (Html)
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Set exposing (Set)
import Time
import When


{-| The day that is open; `other` is whose it is when it is not the person's own.
-}
type alias Shown a =
    { a | other : Maybe String, dayItems : Remote (List Occurrence), grid : TimeGrid.State }


facts : Locale -> Set String -> Invitation -> List { text : String, tone : Maybe Theme.Tone }
facts l pickedOnes invitation =
    List.filterMap identity
        [ if Set.member (Replies.key invitation) pickedOnes then
            Just { text = Copy.picked l, tone = Just Theme.Info }

          else
            Nothing
        , if invitation.clashes > 0 then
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

        shown =
            Remote.map (List.filter (\o -> o.response /= "declined" || o.eventId == invitation.occurrence.eventId) >> List.map toEvent) model.dayItems
    in
    TimeGrid.view on.grid
        [ TimeGrid.ariaLabel (Copy.dayLabel l model.other (Format.dateLong l day))
        , TimeGrid.settings ctx.settings
        , TimeGrid.remote Ids.string { from = day, to = day } shown
        , TimeGrid.readOnly True
        , TimeGrid.maxHeight 360
        , TimeGrid.onRetry on.retry
        , TimeGrid.workingHours [ { days = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ], from = 8 * 60, to = 17 * 60 } ]
        ]
        model.grid
