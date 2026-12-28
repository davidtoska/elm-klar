module Page.ScheduleModel exposing (Draft, Model, Msg(..), Sent, Span(..), action, findBooking, follow, hoursOf, init, jobs, manages, resources, showDay, showSpan, shownResources, slot, toQuery)

{-| What the schedule keeps, and how its address says it (H29). `Page.Schedule` has the updates and `Page.ScheduleView` the view.
-}

import Api.Records exposing (Outcome)
import Api.Schedule as Schedule exposing (Booking, Job, Plan, Resource)
import Context exposing (Context)
import Dict
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Splitter as Splitter
import Klar.TimeGrid as TimeGrid
import Klar.Toast as Toast
import Narrowed
import Page.ScheduleForm as ScheduleForm exposing (Target(..))
import Time
import Wish exposing (Wish)


type Span
    = Day
    | WorkWeek
    | Month


{-| `day`: the day the grid and the calendar were last taken to. `shown`: the chosen teams and vans,
none for the teams. `saving`: the gesture the server is deciding on. `focusNext`: the work item whose
new booking gets the focus when the plan has come.
-}
type alias Model =
    { grid : TimeGrid.State
    , span : Span
    , day : Maybe Date
    , plan : Remote Plan
    , calendar : Calendar.State
    , dots : Remote (List Booking)
    , backlog : Remote (List Job)
    , shown : MultiSelect.State String
    , split : Splitter.State
    , chosen : Maybe String
    , saving : Maybe Draft
    , focusNext : Maybe String
    , modal : Modal.State
    , form : Maybe ScheduleForm.Model
    , busy : Bool
    , wish : Wish
    , toast : Toast.State Msg
    }


type alias Draft =
    { booking : Maybe Booking, workItem : String, title : String, resource : String, when : TimeGrid.When }


{-| The command the server is answering, and whether the dialog sent it.
-}
type alias Sent =
    { action : String, title : String, dialog : Bool }


type Msg
    = GridMsg TimeGrid.Msg
    | CalendarMsg Calendar.Msg
    | PlanCame String (Result Remote.Problem Plan)
    | DotsCame String (Result Remote.Problem Plan)
    | BacklogCame (Result Remote.Problem (List Job))
    | Step Int
    | GoToday
    | OpenDay Date
    | SetSpan Span
    | ShownMsg (MultiSelect.Msg String)
    | SplitMsg Splitter.Msg
    | Choose String
    | Ask Job
    | OpenBooking String
    | FormMsg ScheduleForm.Msg
    | ModalMsg Modal.Msg
    | CloseDialog
    | Save
    | CancelBooking
    | Decided Sent (Result Remote.Problem Outcome)
    | ToastMsg Toast.Msg
    | Retry
    | RetryAside


init : Model
init =
    { grid = TimeGrid.init "schedule-grid" |> TimeGrid.setSpan TimeGrid.workWeek
    , span = WorkWeek
    , day = Nothing
    , plan = Remote.NotAsked
    , calendar = Calendar.init "schedule-calendar"
    , dots = Remote.NotAsked
    , backlog = Remote.NotAsked
    , shown = MultiSelect.init "schedule-resources"
    , split = Splitter.init "schedule-split" [ Splitter.percent 25, Splitter.percent 75 ]
    , chosen = Nothing
    , saving = Nothing
    , focusNext = Nothing
    , modal = Modal.init "booking-dialog"
    , form = Nothing
    , busy = False
    , wish = Wish.first
    , toast = Toast.init "schedule-toast"
    }


follow : Context -> String -> Model -> Model
follow ctx query model =
    let
        params =
            Narrowed.hidden query |> Dict.fromList

        day =
            case Dict.get "date" params |> Maybe.andThen Date.fromIso of
                Just named ->
                    Just named

                Nothing ->
                    Settings.today ctx.settings

        span =
            case Dict.get "span" params of
                Just "day" ->
                    Day

                Just "month" ->
                    Month

                _ ->
                    WorkWeek
    in
    { model
        | shown = MultiSelect.setValues (Dict.get "resources" params |> Maybe.withDefault "" |> String.split "," |> List.filter ((/=) "")) model.shown
        , calendar = Maybe.map Calendar.setToday (Settings.today ctx.settings) |> Maybe.withDefault identity |> (\set -> set model.calendar)
    }
        |> showDay day
        |> showSpan span


toQuery : Model -> String
toQuery model =
    [ ( "date", model.day |> Maybe.map Date.toIso |> Maybe.withDefault "" )
    , ( "span"
      , case model.span of
            Day ->
                "day"

            WorkWeek ->
                "week"

            Month ->
                "month"
      )
    , ( "resources", String.join "," (MultiSelect.values model.shown) )
    ]
        |> List.filter (\( _, value ) -> value /= "")
        |> List.map (\( name, value ) -> name ++ "=" ++ value)
        |> String.join "&"


showDay : Maybe Date -> Model -> Model
showDay day model =
    case day of
        Just date ->
            { model
                | day = day
                , grid = TimeGrid.showDate date model.grid
                , calendar = model.calendar |> Calendar.setValue day |> Calendar.showDate date
            }

        Nothing ->
            model


showSpan : Span -> Model -> Model
showSpan span model =
    { model
        | span = span
        , grid =
            TimeGrid.setSpan
                (case span of
                    Day ->
                        TimeGrid.day

                    WorkWeek ->
                        TimeGrid.workWeek

                    Month ->
                        TimeGrid.month Time.Mon
                )
                model.grid
    }


jobs : Model -> List Job
jobs model =
    Remote.toMaybe model.backlog |> Maybe.withDefault []


findBooking : String -> Model -> Maybe Booking
findBooking id model =
    Remote.toMaybe model.plan |> Maybe.andThen (.bookings >> List.filter (\b -> b.id == id) >> List.head)


hoursOf : Booking -> Float
hoursOf booking =
    toFloat (Time.posixToMillis booking.end - Time.posixToMillis booking.start) / 3600000


resources : Model -> List Resource
resources model =
    Remote.toMaybe model.plan |> Maybe.map .resources |> Maybe.withDefault []


{-| The chosen teams and vans; the teams when none is chosen.
-}
shownResources : Model -> List Resource
shownResources model =
    case MultiSelect.values model.shown of
        [] ->
            List.filter (\r -> r.kind == "team") (resources model)

        chosen ->
            List.filter (\r -> List.member r.id chosen) (resources model)


manages : Context -> Bool
manages ctx =
    ctx.can "work-items.book"


action : ScheduleForm.Model -> String
action form =
    case form.target of
        New ->
            "book"

        Move _ ->
            "rebook"


slot : Int
slot =
    30
