module Page.TimetableGestureState exposing
    ( Adding
    , Asked
    , Draft
    , Model
    , Msg(..)
    , Scope(..)
    )

{-| The state and messages of the gesture path (S11), apart from `Page.TimetableGesture` so the
view module can use them.
-}

import Api
import Api.Timetable exposing (Lesson, Period, SeriesAnswer, Suggestion, Verdict)
import Json.Encode as Encode
import Klar.DatePicker as DatePicker
import Klar.Modal as Modal
import Klar.Remote exposing (Remote)
import Klar.Select as Select
import Klar.TimeGrid as TimeGrid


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
    , keys : Api.Keys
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
    | GotLesson (Result Api.Failure Lesson)
    | GotSeries (Result Api.Failure SeriesAnswer)
    | GotPeriods (Result Api.Failure (List Period))
    | SectionMsg (Select.Msg Int)
    | GotFound String (Result Api.Failure (List (Select.Option Int)))
