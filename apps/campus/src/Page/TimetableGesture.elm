module Page.TimetableGesture exposing
    ( Model
    , Msg
    , Outcome
    , alerts
    , begin
    , beginAdd
    , effect
    , init
    , loadPeriods
    , modal
    , pending
    , update
    )

{-| The gesture path of a timetable change (S11, 5.2): a lesson dragged or moved with the keyboard
on the grid. The finished gesture is a `TimeGrid.Change`; this module draws it as a pending draft,
asks in a `Modal` whether it is for "This lesson only" or "Every week from" a date, and saves it
(`PATCH /api/lessons/{id}` or `PATCH /api/meetings/{id}`). A refusal stays in the dialog, with every
clash and the slots the server suggests; Cancel puts the lesson back (the draft goes) and the focus
on the event. Nothing is adjusted silently.
-}

import Api
import Api.Catalogue exposing (Room)
import Api.Json
import Api.Timetable exposing (Lesson, Period, SeriesAnswer, Suggestion, Verdict)
import Context exposing (Context)
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TimeGrid as TimeGrid
import Page.TimetableChange as Change
import Page.TimetableGestureState as State exposing (Asked, Draft, Msg(..), Scope(..))
import Page.TimetableGestureView as View
import Page.TimetableLesson exposing (text)
import Timetable
import Ui
import Url.Builder


type alias Model =
    State.Model


type alias Msg =
    State.Msg


type alias Outcome =
    { model : Model, cmd : Cmd Msg, saved : Maybe Lesson, series : Bool, settled : Maybe Int }


init : String -> Model
init seed =
    { dialog = Modal.init "timetable-gesture"
    , draft = Nothing
    , scope = ThisLesson
    , from = DatePicker.init "timetable-gesture-from"
    , busy = False
    , error = Nothing
    , refusal = Nothing
    , asking = Nothing
    , adding = Nothing
    , sections = Select.init "timetable-gesture-section"
    , found = Remote.Loaded []
    , reason = ""
    , notice = Nothing
    , periods = []
    , periodsAsked = False
    , keys = KlarApi.keys (seed ++ "-gesture")
    , dialogKeys = KlarApi.keys (seed ++ "-dialog")
    }


{-| The bell schedule, once, to turn the end of a gesture into a length.
-}
loadPeriods : Context -> Model -> ( Model, Cmd Msg )
loadPeriods context model =
    if model.periodsAsked then
        ( model, Cmd.none )

    else
        ( { model | periodsAsked = True }
        , Api.get (Context.language context.settings) "/api/periods" Api.Timetable.periodsDecoder GotPeriods
        )


{-| The lesson being moved and its draft event, for the grid to draw in place of the lesson.
-}
pending : Model -> Maybe ( Int, TimeGrid.Event Int )
pending model =
    model.draft |> Maybe.map (\d -> ( d.lesson.id, Timetable.pendingEvent d.lesson d.room d.when ))


{-| A notice when this update brought the answer of a series change: the whole answer stands above the
grid, which may be outside the window.
-}
effect : Context -> Model -> Model -> Ui.Effect
effect context before after =
    let
        locale =
            Settings.locale context.settings
    in
    if before.notice /= after.notice && after.notice /= Nothing then
        Ui.Notice (text locale "Serien er endret" "The series is changed")
            (text locale "Hva som ble endret, står over timeplanen." "What changed is written above the timetable.")

    else
        Ui.NoEffect


{-| A finished gesture on a lesson: draw it as a draft and ask which lessons it is for. A drop
where it was picked up, or one that is not a time on a day, asks nothing.
-}
begin : Context -> String -> Lesson -> TimeGrid.Change Int -> Model -> Outcome
begin context opener lesson change model =
    let
        zone =
            Settings.zone context.settings

        room =
            TimeGrid.changeResource Timetable.roomIds change |> Maybe.withDefault lesson.room
    in
    case ( model.draft, TimeGrid.changeWhen change ) of
        ( Nothing, TimeGrid.Timed span ) ->
            let
                start =
                    Timetable.parts zone span.start

                end =
                    Timetable.parts zone span.end

                draft =
                    { lesson = lesson
                    , when = TimeGrid.Timed span
                    , room = room
                    , date = start.date
                    , startsMin = start.minutes
                    , endsMin = end.minutes
                    , opener = opener
                    }
            in
            if start.date == lesson.date && start.minutes == lesson.startsMin && end.minutes == lesson.endsMin && room == lesson.room then
                Outcome model Cmd.none Nothing False (Just lesson.id)

            else
                let
                    ( dialog, cmd ) =
                        Modal.open opener model.dialog
                in
                Outcome
                    { model
                        | draft = Just draft
                        , dialog = dialog
                        , scope = ThisLesson
                        , from = DatePicker.setValue (Date.fromIso lesson.date) model.from
                        , error = Nothing
                        , refusal = Nothing
                        , notice = Nothing
                        , reason = ""
                        , busy = False
                    }
                    (Cmd.map DialogMsg cmd)
                    Nothing
                    False
                    Nothing

        _ ->
            Outcome model Cmd.none Nothing False (Just lesson.id)


weekdayOf : String -> Int
weekdayOf date =
    Date.fromIso date |> Maybe.map Date.weekday |> Maybe.withDefault 1


fieldsOf : List Room -> List Period -> Scope -> Draft -> List ( String, Encode.Value )
fieldsOf rooms periods scope draft =
    [ ( "startsMin", Encode.int draft.startsMin ), ( "length", Encode.int (State.lengthOf periods draft) ) ]
        ++ roomField rooms draft.lesson.room draft.room
        ++ (case scope of
                ThisLesson ->
                    [ ( "date", Encode.string draft.date ) ]

                Series ->
                    [ ( "weekday", Encode.int (weekdayOf draft.date) ) ]
           )


{-| The room of a gesture as a field, when it is not the room the lesson already has.
-}
roomField : List Room -> String -> String -> List ( String, Encode.Value )
roomField rooms before after =
    if after /= before then
        rooms
            |> List.filter (\r -> r.code == after)
            |> List.head
            |> Maybe.map (\r -> [ ( "roomId", Encode.int r.id ) ])
            |> Maybe.withDefault []

    else
        []


send : Context -> Asked -> String -> Model -> ( Model, Cmd Msg )
send context asked reason model =
    let
        why =
            if String.isEmpty (String.trim reason) then
                []

            else
                [ ( "reason", Encode.string reason ) ]

        next =
            { model | busy = True, error = Nothing, refusal = Nothing, asking = Just asked }

        request toMsg decoder =
            Api.write
                { language = Context.language context.settings
                , method = asked.method
                , path = asked.path
                , body = Just (Encode.object (why ++ asked.fields))
                , decoder = decoder
                , toMsg = toMsg
                }
                model.dialogKeys
                |> Tuple.mapFirst (\keys -> { next | dialogKeys = keys })
    in
    if asked.series then
        request GotSeries Api.Timetable.seriesDecoder

    else
        request GotLesson Api.Timetable.lessonDecoder


{-| The draft goes (the lesson springs back), the dialog closes, the focus returns to the event.
-}
settle : Model -> Cmd Msg -> Int -> Outcome
settle model cmd id =
    let
        ( dialog, close ) =
            Modal.close model.dialog
    in
    Outcome { model | draft = Nothing, adding = Nothing, dialog = dialog, busy = False } (Cmd.batch [ cmd, Cmd.map DialogMsg close ]) Nothing False (Just id)


searchSections : Context -> String -> Cmd Msg
searchSections context typed =
    Ui.get context.settings
        (Url.Builder.absolute [ "api", "sections" ] [ Url.Builder.int "pageSize" 8, Url.Builder.string "q" typed ])
        (Api.Json.listDecoder
            (Decode.map2 (\id name -> Select.option id name)
                (Decode.field "id" Decode.int)
                (Decode.field "name" Decode.string)
            )
        )
        (GotFound typed)


{-| A click on an empty slot: "Add a lesson" for a section chosen by search, as one lesson or
a weekly meeting from the date.
-}
beginAdd : Context -> String -> TimeGrid.Change Int -> Model -> Outcome
beginAdd context opener change model =
    case ( model.draft, model.adding, TimeGrid.changeWhen change ) of
        ( Nothing, Nothing, TimeGrid.Timed span ) ->
            let
                zone =
                    Settings.zone context.settings

                start =
                    Timetable.parts zone span.start

                end =
                    Timetable.parts zone span.end

                ( dialog, cmd ) =
                    Modal.open opener model.dialog

                ( keys, dialogKeys ) =
                    KlarApi.newKeys model.keys
            in
            Outcome
                { model
                    | keys = keys
                    , dialogKeys = dialogKeys
                    , adding =
                        Just
                            { date = start.date
                            , startsMin = start.minutes
                            , endsMin = end.minutes
                            , room = TimeGrid.changeResource Timetable.roomIds change |> Maybe.withDefault ""
                            , opener = opener
                            }
                    , dialog = dialog
                    , scope = ThisLesson
                    , from = DatePicker.setValue (Date.fromIso start.date) model.from
                    , sections = Select.clear model.sections
                    , found = Remote.Loading
                    , error = Nothing
                    , refusal = Nothing
                    , notice = Nothing
                    , reason = ""
                    , busy = False
                }
                (Cmd.batch [ Cmd.map DialogMsg cmd, searchSections context "" ])
                Nothing
                False
                Nothing

        _ ->
            Outcome model Cmd.none Nothing False Nothing


update : Context -> List Room -> Msg -> Model -> Outcome
update context rooms msg model =
    let
        quiet m =
            Outcome m Cmd.none Nothing False Nothing

        fromDate fallback =
            DatePicker.value model.from |> Maybe.map Date.toIso |> Maybe.withDefault fallback

        validFrom =
            DatePicker.isValid model.from && DatePicker.value model.from /= Nothing

        notValid =
            Just (text (Settings.locale context.settings) "Velg en gyldig dato." "Choose a valid date.")
    in
    case msg of
        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            Outcome { model | dialog = dialog } (Cmd.map DialogMsg cmd) Nothing False Nothing

        ChooseScope scope ->
            quiet { model | scope = scope, error = Nothing, refusal = Nothing }

        FromMsg inner ->
            let
                ( from, cmd ) =
                    DatePicker.update inner model.from
            in
            Outcome { model | from = from } (Cmd.map FromMsg cmd) Nothing False Nothing

        SectionMsg inner ->
            let
                ( sections, cmd ) =
                    Select.update inner model.sections
            in
            if Select.query sections /= Select.query model.sections then
                Outcome { model | sections = sections, found = Remote.refresh model.found }
                    (Cmd.batch [ Cmd.map SectionMsg cmd, searchSections context (Select.query sections) ])
                    Nothing
                    False
                    Nothing

            else if Select.value sections /= Select.value model.sections then
                -- what was refused was about the section chosen before
                Outcome { model | sections = sections, error = Nothing, refusal = Nothing } (Cmd.map SectionMsg cmd) Nothing False Nothing

            else
                Outcome { model | sections = sections } (Cmd.map SectionMsg cmd) Nothing False Nothing

        GotFound typed result ->
            if typed /= Select.query model.sections then
                quiet model

            else
                quiet { model | found = Ui.settle model.found result |> Tuple.first }

        RetrySections ->
            Outcome { model | found = Remote.refresh model.found } (searchSections context (Select.query model.sections)) Nothing False Nothing

        Cancel ->
            settle { model | error = Nothing, refusal = Nothing, reason = "" } Cmd.none (model.draft |> Maybe.map (.lesson >> .id) |> Maybe.withDefault 0)

        Save ->
            if model.busy then
                quiet model

            else if model.scope == Series && not validFrom then
                quiet { model | error = notValid }

            else
                case ( model.draft, model.adding ) of
                    ( Just d, _ ) ->
                        let
                            series =
                                model.scope == Series

                            asked =
                                if series then
                                    { method = "PATCH"
                                    , path = "/api/meetings/" ++ String.fromInt (Maybe.withDefault 0 d.lesson.meetingId)
                                    , fields = ( "version", Encode.int d.lesson.meetingVersion ) :: ( "effectiveFrom", Encode.string (fromDate d.lesson.date) ) :: fieldsOf rooms model.periods model.scope d
                                    , series = True
                                    , lessonId = d.lesson.id
                                    }

                                else
                                    { method = "PATCH"
                                    , path = "/api/lessons/" ++ String.fromInt d.lesson.id
                                    , fields = ( "version", Encode.int d.lesson.version ) :: fieldsOf rooms model.periods model.scope d
                                    , series = False
                                    , lessonId = d.lesson.id
                                    }

                            ( next, cmd ) =
                                send context asked "" model
                        in
                        Outcome next cmd Nothing False Nothing

                    ( Nothing, Just a ) ->
                        case Select.value model.sections of
                            Nothing ->
                                quiet { model | error = Just (text (Settings.locale context.settings) "Velg en gruppe." "Choose a section.") }

                            Just section ->
                                let
                                    series =
                                        model.scope == Series

                                    common =
                                        [ ( "sectionId", Encode.int section ), ( "startsMin", Encode.int a.startsMin ), ( "length", Encode.int (State.addLength model.periods a) ) ]
                                            ++ roomField rooms "" a.room

                                    asked =
                                        if series then
                                            { method = "POST"
                                            , path = "/api/meetings"
                                            , fields = ( "effectiveFrom", Encode.string (fromDate a.date) ) :: ( "weekday", Encode.int (weekdayOf a.date) ) :: common
                                            , series = True
                                            , lessonId = 0
                                            }

                                        else
                                            { method = "POST"
                                            , path = "/api/lessons"
                                            , fields = ( "date", Encode.string a.date ) :: common
                                            , series = False
                                            , lessonId = 0
                                            }

                                    ( next, cmd ) =
                                        send context asked "" model
                                in
                                Outcome next cmd Nothing False Nothing

                    _ ->
                        quiet model

        Use s ->
            case model.refusal of
                Just ( asked, _ ) ->
                    let
                        replaced =
                            [ "date", "startsMin", "period", "roomId" ]

                        again =
                            { asked
                                | fields =
                                    List.filter (\( name, _ ) -> not (List.member name replaced)) asked.fields
                                        ++ [ ( "date", Encode.string s.date ), ( "period", Encode.int s.period ), ( "roomId", Encode.int s.roomId ) ]
                            }

                        ( next, cmd ) =
                            send context again "" model
                    in
                    Outcome next cmd Nothing False Nothing

                Nothing ->
                    quiet model

        SetReason reason ->
            quiet { model | reason = reason }

        SaveAnyway ->
            case model.refusal of
                Just ( asked, _ ) ->
                    let
                        ( next, cmd ) =
                            send context asked model.reason model
                    in
                    Outcome next cmd Nothing False Nothing

                Nothing ->
                    quiet model

        Dismiss ->
            quiet { model | error = Nothing, refusal = Nothing, notice = Nothing }

        GotPeriods result ->
            -- a failed read is asked again when the page is entered again
            quiet { model | periods = Result.withDefault model.periods result, periodsAsked = Result.toMaybe result /= Nothing }

        GotLesson reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.dialogKeys

                settled =
                    { model | dialogKeys = keys }
            in
            case result of
                Ok lesson ->
                    let
                        done =
                            settle { settled | refusal = Nothing, reason = "" } Cmd.none lesson.id
                    in
                    { done | saved = Just lesson, series = True }

                Err failure ->
                    refused context settled failure

        GotSeries reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.dialogKeys

                settled =
                    { model | dialogKeys = keys }
            in
            case result of
                Ok answer ->
                    let
                        done =
                            settle { settled | refusal = Nothing, reason = "", notice = Just answer } Cmd.none (askedId model)
                    in
                    { done | series = True }

                Err failure ->
                    refused context settled failure


askedId : Model -> Int
askedId model =
    model.asking |> Maybe.map .lessonId |> Maybe.withDefault 0


{-| The lesson of the draft with what a refused save says it is now, or the next save would be refused too.
-}
rebased : Remote.Problem -> Maybe Asked -> Draft -> Draft
rebased failure asked draft =
    let
        lesson =
            draft.lesson
    in
    if Maybe.map .series asked == Just True then
        Api.current (Decode.field "version" Decode.int) failure
            |> Maybe.map (\version -> { draft | lesson = { lesson | meetingVersion = version } })
            |> Maybe.withDefault draft

    else
        Api.current Api.Timetable.lessonDecoder failure
            |> Maybe.map (\now -> { draft | lesson = now })
            |> Maybe.withDefault draft


{-| The dialog stays open with the reason in it. When the answer is not a clash (somebody else changed the
lesson, say) the lessons are read again too.
-}
refused : Context -> Model -> Remote.Problem -> Outcome
refused context model failure =
    let
        settled =
            { model | busy = False }
    in
    case ( Change.clashOf failure, model.asking ) of
        ( Just verdict, Just asked ) ->
            Outcome { settled | refusal = Just ( asked, verdict ) } Cmd.none Nothing False Nothing

        _ ->
            Outcome
                { settled
                    | draft = Maybe.map (rebased failure model.asking) model.draft
                    , error = Just (Api.reason (Settings.locale context.settings) failure)
                }
                Cmd.none
                Nothing
                True
                Nothing


modal : Context -> Model -> Overlay Msg
modal =
    View.modal


alerts : Context -> Model -> Html Msg
alerts =
    View.alerts
