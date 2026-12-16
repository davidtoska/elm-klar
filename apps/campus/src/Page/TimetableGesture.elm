module Page.TimetableGesture exposing
    ( Model
    , Msg
    , Outcome
    , alerts
    , begin
    , beginAdd
    , init
    , loadPeriods
    , modal
    , pending
    , update
    )

{-| The gesture path of a timetable change (S11, 5.2): a lesson dragged or moved with the keyboard
on the grid. The finished gesture is a `TimeGrid.Change`; this module draws it as a pending draft,
asks in a `Modal` whether it is for "This lesson only" or "Every week from" a date, and saves it
(`PATCH /api/lessons/{id}` or `PATCH /api/meetings/{id}`). A refusal puts the lesson back (the
draft goes), lists every clash above the grid with the slots the server suggests, and the page
puts the focus back on the event. Nothing is adjusted silently.
-}

import Api
import Api.Catalogue exposing (Room)
import Api.Json
import Api.Timetable exposing (Lesson, Period, SeriesAnswer, Suggestion, Verdict)
import Context exposing (Context)
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Page.TimetableChange as Change
import Page.TimetableLesson exposing (text)
import Timetable
import Ui
import Url.Builder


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


{-| `saved` is the lesson a single save changed; `series` says that many lessons did; `settled`
is the lesson whose event gets the focus back (after a save, a refusal or a cancel).
-}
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
    , keys = Api.initKeys ("tg" ++ seed)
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


fieldsOf : List Room -> List Period -> Scope -> Draft -> List ( String, Encode.Value )
fieldsOf rooms periods scope draft =
    [ ( "startsMin", Encode.int draft.startsMin ), ( "length", Encode.int (lengthOf periods draft) ) ]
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
        ( key, keys ) =
            Api.takeKey model.keys

        why =
            if String.isEmpty (String.trim reason) then
                []

            else
                [ ( "reason", Encode.string reason ) ]

        next =
            { model | keys = keys, busy = True, error = Nothing, refusal = Nothing, asking = Just asked }

        request toMsg decoder =
            Api.request
                { language = Context.language context.settings
                , method = asked.method
                , path = asked.path
                , key = key
                , body = Just (Encode.object (why ++ asked.fields))
                , decoder = decoder
                , toMsg = toMsg
                }
    in
    if asked.series then
        ( next, request GotSeries Api.Timetable.seriesDecoder )

    else
        ( next, request GotLesson Api.Timetable.lessonDecoder )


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
            in
            Outcome
                { model
                    | adding =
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
                    , found = Remote.Loaded []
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


{-| One period, or the periods from the slot's start to the end of the period its end falls in.
-}
addLength : List Period -> Adding -> Int
addLength periods adding =
    case ( Timetable.periodFor periods adding.startsMin, List.filter (\p -> p.endsMin == adding.endsMin) periods |> List.head ) of
        ( Just first, Just last ) ->
            max 1 (last.number - first.number + 1)

        _ ->
            1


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
            quiet { model | scope = scope, error = Nothing }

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

            else
                Outcome { model | sections = sections } (Cmd.map SectionMsg cmd) Nothing False Nothing

        GotFound typed result ->
            if typed /= Select.query model.sections then
                quiet model

            else
                quiet { model | found = Result.withDefault [] result |> Remote.Loaded }

        Cancel ->
            settle model Cmd.none (model.draft |> Maybe.map (.lesson >> .id) |> Maybe.withDefault 0)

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
                                        [ ( "sectionId", Encode.int section ), ( "startsMin", Encode.int a.startsMin ), ( "length", Encode.int (addLength model.periods a) ) ]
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
            quiet { model | periods = Result.withDefault [] result }

        GotLesson (Ok lesson) ->
            let
                done =
                    settle { model | keys = Api.settleKey (Ok ()) model.keys, refusal = Nothing, reason = "" } Cmd.none lesson.id
            in
            { done | saved = Just lesson, series = True }

        GotSeries (Ok answer) ->
            let
                done =
                    settle { model | keys = Api.settleKey (Ok ()) model.keys, refusal = Nothing, reason = "", notice = Just answer } Cmd.none (askedId model)
            in
            { done | series = True }

        GotLesson (Err failure) ->
            refused model failure

        GotSeries (Err failure) ->
            refused model failure


askedId : Model -> Int
askedId model =
    model.asking |> Maybe.map .lessonId |> Maybe.withDefault 0


refused : Model -> Api.Failure -> Outcome
refused model failure =
    let
        id =
            askedId model

        keys =
            Api.settleKey (Err failure) model.keys
    in
    case ( Change.clashOf failure, model.asking ) of
        ( Just verdict, Just asked ) ->
            settle { model | keys = keys, refusal = Just ( asked, verdict ) } Cmd.none id

        _ ->
            settle
                { model
                    | keys = keys
                    , error =
                        Just
                            (if String.isEmpty failure.message then
                                "Could not save."

                             else
                                failure.message
                            )
                }
                Cmd.none
                id


modal : Context -> Model -> Overlay Msg
modal context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        title =
            case ( model.draft, model.adding ) of
                ( Just d, _ ) ->
                    tx "Flytt " "Move " ++ d.lesson.section

                ( Nothing, Just _ ) ->
                    tx "Legg til en time" "Add a lesson"

                _ ->
                    tx "Flytt time" "Move lesson"

        slotText date from to room =
            date
                ++ " "
                ++ Timetable.clock from
                ++ "–"
                ++ Timetable.clock to
                ++ (if String.isEmpty room then
                        ""

                    else
                        ", " ++ room
                   )

        summary =
            case ( model.draft, model.adding ) of
                ( Just d, _ ) ->
                    slotText d.date d.startsMin d.endsMin d.room

                ( Nothing, Just a ) ->
                    slotText a.date a.startsMin a.endsMin a.room

                _ ->
                    ""

        adding =
            model.adding /= Nothing

        hasMeeting =
            adding || (model.draft |> Maybe.andThen (.lesson >> .meetingId) |> (/=) Nothing)

        scopeOptions =
            [ Radio.option ThisLesson
                (if adding then
                    tx "Én time" "One lesson"

                 else
                    tx "Bare denne timen" "This lesson only"
                )
            , Radio.option Series (tx "Hver uke fra" "Every week from")
                |> (if hasMeeting then
                        identity

                    else
                        Radio.disabledOption
                   )
            ]
    in
    Modal.view DialogMsg
        [ Modal.small
        , Modal.settings settings
        , Modal.busy model.busy
        , Modal.onRequestClose Cancel
        , Modal.footer
            [ Button.view [ Button.id "gesture-cancel", Button.ghost, Button.onClick Cancel, Button.settings settings ] (tx "Avbryt" "Cancel")
            , Button.view [ Button.id "gesture-save", Button.primary, Button.loading model.busy, Button.onClick Save, Button.settings settings ] (tx "Lagre" "Save")
            ]
        ]
        model.dialog
        title
        [ Layout.stack [ Layout.gap 3 ]
            [ Html.p [] [ Html.text summary ]
            , if adding then
                Select.view SectionMsg
                    [ Select.label (tx "Gruppe" "Section")
                    , Select.serverSearch
                    , Select.remote model.found
                    , Select.settings settings
                    ]
                    model.sections

              else
                Html.text ""
            , Radio.view
                [ Radio.id "gesture-scope"
                , Radio.label (tx "Gjelder for" "Applies to")
                , Radio.options scopeOptions
                , Radio.selected (Just model.scope)
                , Radio.onChange ChooseScope
                ]
            , if model.scope == Series then
                DatePicker.view FromMsg
                    [ DatePicker.settings settings, DatePicker.label (tx "Fra dato" "From date") ]
                    model.from

              else
                Html.text ""
            , case model.error of
                Just message ->
                    Alert.view [ Alert.id "gesture-modal-error", Alert.tone Theme.Danger, Alert.settings settings ] message

                Nothing ->
                    Html.text ""
            ]
        ]


{-| The refusal, the error or the answer of a series change, above the grid.
-}
alerts : Context -> Model -> Html Msg
alerts context model =
    let
        settings =
            context.settings

        tx nb en =
            text (Settings.locale settings) nb en
    in
    Layout.stack [ Layout.gap 2 ]
        [ case model.error of
            Just message ->
                Alert.view [ Alert.id "gesture-error", Alert.tone Theme.Danger, Alert.onDismiss Dismiss, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , case model.refusal of
            Just ( _, verdict ) ->
                refusalView settings model verdict

            Nothing ->
                Html.text ""
        , case model.notice of
            Just answer ->
                Alert.view
                    [ Alert.id "gesture-notice"
                    , Alert.tone Theme.Success
                    , Alert.onDismiss Dismiss
                    , Alert.title (tx "Serien er endret" "The series is changed")
                    , Alert.settings settings
                    ]
                    (String.fromInt answer.generated
                        ++ tx " timer er laget, " " lessons made, "
                        ++ String.fromInt answer.removed
                        ++ tx " fjernet." " removed."
                        ++ (if List.isEmpty answer.kept then
                                ""

                            else
                                tx " Beholdt uendret: " " Kept as they were: "
                                    ++ String.join ", " (List.map (\k -> k.date ++ " (" ++ k.reason ++ ")") answer.kept)
                           )
                    )

            Nothing ->
                Html.text ""
        ]


refusalView : Settings.Settings -> Model -> Verdict -> Html Msg
refusalView settings model verdict =
    let
        tx nb en =
            text (Settings.locale settings) nb en

        softOnly =
            verdict.overridable && List.all .soft verdict.clashes
    in
    Layout.stack [ Layout.gap 2 ]
        [ Alert.view
            [ Alert.id "gesture-clashes"
            , Alert.tone Theme.Danger
            , Alert.onDismiss Dismiss
            , Alert.title (tx "Dette kolliderer med timeplanen" "This clashes with the timetable")
            , Alert.settings settings
            ]
            (verdict.clashes |> List.map .message |> String.join " ")
        , if softOnly then
            Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignEnd ]
                [ TextInput.view
                    [ TextInput.id "gesture-override-reason"
                    , TextInput.label (tx "Begrunnelse for å gå videre" "Reason to go on anyway")
                    , TextInput.value model.reason
                    , TextInput.onInput SetReason
                    , TextInput.settings settings
                    ]
                , Button.view
                    [ Button.id "gesture-override-save"
                    , Button.primary
                    , Button.disabled (String.isEmpty (String.trim model.reason))
                    , Button.onClick SaveAnyway
                    , Button.settings settings
                    ]
                    (tx "Lagre likevel" "Save anyway")
                ]

          else
            Html.text ""
        , if List.isEmpty verdict.suggestions then
            Html.text ""

          else
            Layout.row [ Layout.gap 2, Layout.wrap ]
                (verdict.suggestions
                    |> List.indexedMap
                        (\i s ->
                            Button.view
                                [ Button.id ("gesture-suggestion-" ++ String.fromInt i), Button.secondary, Button.small, Button.onClick (Use s), Button.settings settings ]
                                (s.date ++ " " ++ Timetable.clock s.startsMin ++ ", " ++ s.room)
                        )
                )
        ]
