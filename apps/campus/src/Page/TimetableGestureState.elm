module Page.TimetableGestureState exposing
    ( Adding
    , Asked
    , Draft
    , Model
    , Msg(..)
    , Scope(..)
    , Slot(..)
    , addLength
    , lengthOf
    , slotOf
    )

{-| The state and messages of the gesture path (S11), apart from `Page.TimetableGesture` so the
view module can use them.
-}

import Api.Timetable exposing (Lesson, Period, SeriesAnswer, Suggestion, Verdict)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.DatePicker as DatePicker
import Klar.Modal as Modal
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.TimeGrid as TimeGrid
import Timetable


type Scope
    = ThisLesson
    | Series


type alias Draft =
    { lesson : Lesson
    , when : TimeGrid.When
    , room : String
    , date : String
    , startsMin : Int
    , endsMin : Int
    , opener : String
    }


{-| What was asked of the server, kept so a suggestion or an override reason can ask again.
-}
type alias Asked =
    { method : String
    , path : String
    , fields : List ( String, Encode.Value )
    , series : Bool
    , lessonId : Int
    }


type alias Adding =
    { date : String, startsMin : Int, endsMin : Int, room : String, opener : String }


type alias Model =
    { dialog : Modal.State
    , draft : Maybe Draft
    , scope : Scope
    , from : DatePicker.State
    , busy : Bool
    , error : Maybe String
    , refusal : Maybe ( Asked, Verdict )
    , asking : Maybe Asked
    , adding : Maybe Adding
    , sections : Select.State Int
    , found : Remote (List (Select.Option Int))
    , reason : String
    , notice : Maybe SeriesAnswer
    , periods : List Period
    , periodsAsked : Bool
    , keys : KlarApi.Keys
    , dialogKeys : KlarApi.Keys
    }


type Msg
    = DialogMsg Modal.Msg
    | ChooseScope Scope
    | FromMsg DatePicker.Msg
    | Save
    | Cancel
    | Use Suggestion
    | SetReason String
    | SaveAnyway
    | Dismiss
    | GotLesson (KlarApi.Reply Lesson)
    | GotSeries (KlarApi.Reply SeriesAnswer)
    | GotPeriods (Result Remote.Problem (List Period))
    | SectionMsg (Select.Msg Int)
    | GotFound String (Result Remote.Problem (List (Select.Option Int)))
    | RetrySections


{-| How many periods a gesture covers: the lesson's own length when its duration is unchanged,
else the periods from the one at its start to the one its end falls in. 0 when the end is not
the end of a period; the server refuses a length it cannot use.
-}
lengthOf : List Period -> Draft -> Int
lengthOf periods draft =
    if draft.endsMin - draft.startsMin == draft.lesson.endsMin - draft.lesson.startsMin then
        draft.lesson.length

    else
        case ( Timetable.periodFor periods draft.startsMin, List.filter (\p -> p.endsMin == draft.endsMin) periods |> List.head ) of
            ( Just first, Just last ) ->
                last.number - first.number + 1

            _ ->
                0


{-| One period, or the periods from the slot's start to the end of the period its end falls in.
-}
addLength : List Period -> Adding -> Int
addLength periods adding =
    case ( Timetable.periodFor periods adding.startsMin, List.filter (\p -> p.endsMin == adding.endsMin) periods |> List.head ) of
        ( Just first, Just last ) ->
            max 1 (last.number - first.number + 1)

        _ ->
            1


{-| The time a lesson will get from where it was dropped or pressed: the server puts it in the period of
its start, so the dialog says that period and not the quarter of an hour under the pointer.
-}
type Slot
    = Fits Int Int
    | NotAPeriod
    | NotWholePeriods


{-| The slot for a start, an end and a number of periods. Until the bell schedule is known the time
stands as it was given.
-}
slotOf : List Period -> { startsMin : Int, endsMin : Int, length : Int } -> Slot
slotOf periods given =
    if List.isEmpty periods then
        Fits given.startsMin given.endsMin

    else
        case Timetable.periodFor periods given.startsMin of
            Nothing ->
                NotAPeriod

            Just first ->
                case ( given.length > 0, List.filter (\p -> p.number == first.number + given.length - 1) periods ) of
                    ( True, last :: _ ) ->
                        Fits first.startsMin last.endsMin

                    _ ->
                        NotWholePeriods
