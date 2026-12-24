module Page.EventEdit.Availability exposing (Ask, Msg, State, init, sync, update, view, windowOf)

{-| Under the guest field: one row per person with what they have at the time the form shows,
and "2 of 4 free". It only informs; the save goes through either way.
-}

import Api exposing (Failure)
import Api.Schedule as Schedule exposing (Answer, Person, Question, Status(..))
import Copy.Schedule as Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Date as Date exposing (Date)
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Klar.TimePicker as TimePicker
import Page.EventEdit.Wall exposing (wallOf)


type alias Ask =
    { people : List String
    , window : Maybe { from : String, to : String }
    , allDay : Bool
    , zone : String
    , exclude : Maybe String
    }


type alias State =
    { asked : Maybe Question
    , answer : Remote Answer
    }


type Msg
    = Got Question (Result Failure Answer)
    | Retry


init : State
init =
    { asked = Nothing, answer = Remote.NotAsked }


{-| The time to ask for: the two clocks of a timed event, whole days of an all-day one, nothing
while a field is empty.
-}
windowOf : Bool -> ( Maybe Date, Maybe TimePicker.Time ) -> ( Maybe Date, Maybe TimePicker.Time ) -> Maybe { from : String, to : String }
windowOf allDay ( startDate, startTime ) ( endDate, endTime ) =
    let
        window =
            if allDay then
                Maybe.map2 (\from to -> { from = Date.toIso from ++ "T00:00", to = Date.toIso (Date.addDays 1 to) ++ "T00:00" }) startDate endDate

            else
                Maybe.map2 (\from to -> { from = from, to = to }) (Maybe.map2 wallOf startDate startTime) (Maybe.map2 wallOf endDate endTime)
    in
    window
        |> Maybe.andThen
            (\w ->
                if w.from < w.to then
                    Just w

                else
                    Nothing
            )


{-| Asks again when the people or the time changed. While a time is half typed the last answer
stays; without guests there is nothing to show.
-}
sync : Ask -> State -> ( State, Cmd Msg )
sync ask state =
    case ( ask.people, ask.window ) of
        ( [], _ ) ->
            ( init, Cmd.none )

        ( _, Nothing ) ->
            ( state, Cmd.none )

        ( _, Just window ) ->
            let
                question =
                    { people = ask.people, rooms = [], from = window.from, to = window.to, zone = ask.zone, allDay = ask.allDay, exclude = ask.exclude }
            in
            if state.asked == Just question || ask.zone == "" then
                ( state, Cmd.none )

            else
                ( { asked = Just question, answer = Remote.refresh state.answer }, Schedule.freeBusy question (Got question) )


update : Msg -> State -> State
update msg state =
    case msg of
        Got question result ->
            -- An answer to an earlier question is dropped.
            if state.asked == Just question then
                { state | answer = Remote.settle state.answer (Result.mapError Api.toProblem result) }

            else
                state

        Retry ->
            -- `sync` runs after every message and asks again.
            { state | asked = Nothing }


view : Settings -> State -> Html Msg
view settings state =
    let
        locale =
            Settings.locale settings
    in
    if state.asked == Nothing && Remote.isNotAsked state.answer then
        Html.text ""

    else
        Layout.stack [ Layout.gap 2 ]
            (RemoteView.view [ RemoteView.settings settings, RemoteView.onRetry Retry ]
                state.answer
                (\answer ->
                    [ summary locale answer
                    , ListItem.keyedList [ ListItem.ariaLabel (Copy.heading locale), ListItem.bordered, ListItem.maxHeight 260 ]
                        (List.map (\p -> ( p.id, row settings locale p )) answer.people)
                    ]
                )
            )


summary : Locale -> Answer -> Html msg
summary locale answer =
    let
        without =
            List.length answer.people - answer.withCalendar

        parts =
            [ Just (Copy.freeOf locale answer.free answer.withCalendar)
            , if without > 0 then
                Just (Copy.unknown locale without)

              else
                Nothing
            , if answer.total > List.length answer.people then
                Just (Copy.firstOf locale (List.length answer.people) answer.total)

              else
                Nothing
            ]
    in
    Html.div [] [ Html.strong [] [ Html.text (Copy.heading locale ++ ": ") ], Html.text (String.join ", " (List.filterMap identity parts)) ]


row : Settings -> Locale -> Person -> Html msg
row settings locale person =
    ListItem.view
        (ListItem.trailing [ Badge.view [ Badge.tone (toneOf person.status), Badge.settings settings ] (Copy.statusName locale person.status) ]
            :: (if person.status == OutsideHours then
                    [ ListItem.secondary (Copy.localTime locale { from = person.localStart, to = person.localEnd, place = placeOf person.zone }) ]

                else
                    []
               )
        )
        (if person.me then
            Copy.you locale person.name

         else
            person.name
        )


{-| "America/New\_York" is read as New York.
-}
placeOf : String -> String
placeOf zone =
    String.split "/" zone |> List.reverse |> List.head |> Maybe.withDefault zone |> String.replace "_" " "


toneOf : Status -> Theme.Tone
toneOf status =
    case status of
        Free ->
            Theme.Success

        Busy ->
            Theme.Danger

        OutOfOffice ->
            Theme.Danger

        Focus ->
            Theme.Warning

        Holiday ->
            Theme.Warning

        OutsideHours ->
            Theme.Warning

        Tentative ->
            Theme.Warning

        NoCalendar ->
            Theme.Neutral
