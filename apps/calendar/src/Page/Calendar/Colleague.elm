module Page.Calendar.Colleague exposing (Model, Msg, Wanted, events, follow, init, update, view)

{-| "Show a colleague" (E4): the hours of one person laid over the calendar, from `api/freebusy`, so
it needs no share. A title is there only when the server says it may be.
-}

import Api exposing (Failure)
import Api.EventEdit as EventEdit
import Api.Schedule as Schedule exposing (Answer, Status(..))
import Context exposing (Context)
import Copy.Schedule as ScheduleCopy
import Copy.Team as Copy
import Html exposing (Html)
import Klar.Date as Date exposing (Date)
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Time


type alias Model =
    { select : Select.State String
    , found : Remote (List (Select.Option String))
    , asked : Maybe Wanted
    , hours : Remote Answer
    , held : Maybe Wanted
    }


{-| Whose hours, for which days (the last one not included), and which reading of the calendar it
goes with, so the hours are read again when the events are.
-}
type alias Wanted =
    { person : String, from : Date, to : Date, reading : Int }


type Msg
    = SelectMsg (Select.Msg String)
    | GotFound String (Result Failure (List (Select.Option String)))
    | Got Wanted (Result Failure Answer)
    | Retry


init : Model
init =
    { select = Select.init "show-colleague", found = Remote.NotAsked, asked = Nothing, hours = Remote.NotAsked, held = Nothing }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        SelectMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.select

                text =
                    Select.query select
            in
            if text == Select.query model.select then
                ( { model | select = select }, Cmd.map SelectMsg cmd )

            else if String.length text < 2 then
                ( { model | select = select, found = Remote.NotAsked }, Cmd.map SelectMsg cmd )

            else
                ( { model | select = select, found = Remote.refresh model.found }
                , Cmd.batch [ Cmd.map SelectMsg cmd, EventEdit.colleagues text (GotFound text) ]
                )

        GotFound text result ->
            if text == Select.query model.select then
                ( { model | found = Remote.settle model.found (Result.mapError Api.toProblem result) }, Cmd.none )

            else
                ( model, Cmd.none )

        Got wanted result ->
            if model.asked == Just wanted then
                ( { model | hours = Remote.settle model.hours (Result.mapError Api.toProblem result), held = Just wanted }, Cmd.none )

            else
                ( model, Cmd.none )

        Retry ->
            ( { model | asked = Nothing }, Cmd.none )


{-| Asks when the person, the days or the reading of the calendar is another one.
-}
follow : Context -> { from : Date, to : Date, reading : Int } -> Model -> ( Model, Cmd Msg )
follow ctx shown model =
    case Select.value model.select of
        Nothing ->
            ( { model | asked = Nothing, held = Nothing, hours = Remote.NotAsked }, Cmd.none )

        Just person ->
            let
                wanted =
                    { person = person, from = shown.from, to = shown.to, reading = shown.reading }
            in
            if model.asked == Just wanted then
                ( model, Cmd.none )

            else
                ( { model
                    | asked = Just wanted
                    , hours =
                        if Maybe.map .person model.held == Just person then
                            model.hours

                        else
                            Remote.Loading
                  }
                , Schedule.overlay { person = person, from = shown.from, to = shown.to, zone = ctx.zoneName } (Got wanted)
                )


{-| The hours as events of the grid: to look at, not to move.
-}
events : Locale -> Model -> List (TimeGrid.Event String)
events l model =
    case Remote.toMaybe model.hours |> Maybe.andThen (.people >> List.head) of
        Nothing ->
            []

        Just person ->
            List.indexedMap
                (\index block ->
                    TimeGrid.event ("colleague-" ++ String.fromInt index)
                        { title = firstName person.name ++ ": " ++ (block.title |> Maybe.withDefault (ScheduleCopy.statusName l block.kind))
                        , when =
                            if block.allDay then
                                -- The days of the person, who may live by another clock: noon of the first and the last.
                                TimeGrid.AllDay { from = Date.fromPosix Time.utc (Time.millisToPosix (block.startMs + noon)), to = Date.fromPosix Time.utc (Time.millisToPosix (block.endMs - noon)) }

                            else
                                TimeGrid.Timed { start = Time.millisToPosix block.startMs, end = Time.millisToPosix block.endMs }
                        }
                        [ TimeGrid.tone Theme.Neutral
                        , TimeGrid.locked
                        ]
                )
                person.busy


noon : Int
noon =
    12 * 3600 * 1000


firstName : String -> String
firstName name =
    String.words name |> List.head |> Maybe.withDefault name


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx

        name =
            Remote.toMaybe model.hours |> Maybe.andThen (.people >> List.head)
    in
    Layout.stack [ Layout.gap 1 ]
        [ Select.view SelectMsg
            [ Select.label (Copy.colleague l)
            , Select.hint (Copy.colleagueHelp l)
            , Select.placeholder (Copy.chooseColleague l)
            , Select.searchPlaceholder (Copy.chooseColleague l)
            , Select.serverSearch
            , Select.remote model.found
            , Select.clearable
            , Select.valueText (\id -> Maybe.map .name name |> Maybe.withDefault id)
            , Select.settings ctx.settings
            , Select.errorMaybe
                (case model.hours of
                    Remote.Failed problem ->
                        Just (Copy.colleagueFailed l (Select.value model.select |> Maybe.withDefault "") (Api.message l problem))

                    _ ->
                        Nothing
                )
            ]
            model.select
        , case name of
            Just person ->
                if person.status == NoCalendar then
                    Text.muted (Copy.colleagueNoCalendar l person.name)

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        ]
