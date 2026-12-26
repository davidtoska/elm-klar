module Page.TimetableChange exposing (Model, Msg, clashOf, init, show, update, view)

{-| The actions of the lesson drawer (S10): Move, Change room, Substitute, Cancel and Restore.
A change is first checked (`POST /api/timetable/check`); with no clash it is saved
(`PATCH /api/lessons/{id}`). A clash is shown with the slots the server suggests as buttons.
-}

import Api
import Api.Catalogue exposing (Room)
import Api.Timetable exposing (Lesson, Suggestion, Verdict)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.TimetableLesson exposing (text)
import Timetable
import Ui


type Action
    = Menu
    | Move
    | ChangeRoom
    | Substitute
    | Cancel


type alias Model =
    { lesson : Maybe Lesson
    , action : Action
    , date : String
    , period : Select.State Int
    , room : Select.State Int
    , sub : Select.State Int
    , free : Remote (List Free)
    , note : String
    , reason : String
    , verdict : Maybe Verdict
    , error : Maybe String
    , busy : Bool
    , keys : Api.Keys
    }


type alias Free =
    { id : Int, name : String, full : Bool }


type Msg
    = Choose Action
    | SetDate String
    | PeriodMsg (Select.Msg Int)
    | RoomMsg (Select.Msg Int)
    | SubMsg (Select.Msg Int)
    | SetNote String
    | SetReason String
    | Submit
    | Restore
    | Use Suggestion
    | GotCheck (Result Api.Failure Verdict)
    | GotSaved (Result Api.Failure Lesson)
    | GotFree (Result Api.Failure (List Free))
    | RetryFree


init : String -> Model
init seed =
    { lesson = Nothing
    , action = Menu
    , date = ""
    , period = Select.init "lesson-period"
    , room = Select.init "lesson-room"
    , sub = Select.init "lesson-substitute"
    , free = Remote.NotAsked
    , note = ""
    , reason = ""
    , verdict = Nothing
    , error = Nothing
    , busy = False
    , keys = Api.initKeys ("tt" ++ seed)
    }


{-| The drawer opens another lesson (or none): back to the menu.
-}
show : Maybe Lesson -> Model -> Model
show lesson model =
    { model | lesson = lesson, action = Menu, verdict = Nothing, error = Nothing, busy = False, note = "", reason = "" }


encodeFields : Model -> List ( String, Encode.Value )
encodeFields model =
    case model.action of
        Move ->
            [ ( "date", Encode.string model.date ) ]
                ++ (Select.value model.period |> Maybe.map (\p -> [ ( "period", Encode.int p ) ]) |> Maybe.withDefault [])
                ++ (Select.value model.room |> Maybe.map (\r -> [ ( "roomId", Encode.int r ) ]) |> Maybe.withDefault [])

        ChangeRoom ->
            Select.value model.room |> Maybe.map (\r -> [ ( "roomId", Encode.int r ) ]) |> Maybe.withDefault []

        Substitute ->
            [ ( "substituteId", Encode.int (Select.value model.sub |> Maybe.withDefault 0) ) ]

        Cancel ->
            [ ( "status", Encode.string "cancelled" ), ( "cancelReason", Encode.string model.note ) ]

        Menu ->
            []


save : Context -> Model -> Lesson -> List ( String, Encode.Value ) -> ( Model, Cmd Msg )
save context model lesson fields =
    let
        ( key, keys ) =
            Api.takeKey model.keys

        reason =
            if String.isEmpty (String.trim model.reason) then
                []

            else
                [ ( "reason", Encode.string model.reason ) ]
    in
    ( { model | keys = keys, busy = True, error = Nothing }
    , Api.request
        { language = Context.language context.settings
        , method = "PATCH"
        , path = "/api/lessons/" ++ String.fromInt lesson.id
        , key = key
        , body = Just (Encode.object (( "version", Encode.int lesson.version ) :: reason ++ fields))
        , decoder = Api.Timetable.lessonDecoder
        , toMsg = GotSaved
        }
    )


check : Context -> Model -> Lesson -> Cmd Msg
check context model lesson =
    let
        ( key, _ ) =
            Api.takeKey model.keys
    in
    Api.request
        { language = Context.language context.settings
        , method = "POST"
        , path = "/api/timetable/check"
        , key = key
        , body = Just (Encode.object (( "lessonId", Encode.int lesson.id ) :: encodeFields model))
        , decoder = Api.Timetable.verdictDecoder
        , toMsg = GotCheck
        }


loadFree : Context -> Lesson -> Cmd Msg
loadFree context l =
    Ui.get context.settings
        ("/api/timetable/free-teachers?date=" ++ l.date ++ "&period=" ++ String.fromInt l.period ++ "&length=" ++ String.fromInt l.length ++ "&lesson=" ++ String.fromInt l.id)
        (Decode.list (Decode.map3 Free (Decode.field "id" Decode.int) (Decode.field "name" Decode.string) (Decode.field "full" Decode.bool)))
        GotFree


{-| Enough to go on: no clash, or only soft ones, a person who may override and a reason.
-}
allowed : Model -> Verdict -> Bool
allowed model verdict =
    List.isEmpty verdict.clashes
        || (verdict.overridable && List.all .soft verdict.clashes && not (String.isEmpty (String.trim model.reason)))


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Lesson )
update context msg model =
    case ( msg, model.lesson ) of
        ( _, Nothing ) ->
            ( model, Cmd.none, Nothing )

        ( Choose action, Just l ) ->
            let
                opened =
                    { model
                        | action = action
                        , verdict = Nothing
                        , error = Nothing
                        , date = l.date
                        , period = Select.setValue (Just l.period) model.period
                        , room = Select.setValue l.roomId model.room
                        , sub = Select.clear model.sub
                    }
            in
            if action == Substitute then
                ( { opened | free = Remote.Loading }, loadFree context l, Nothing )

            else
                ( opened, Cmd.none, Nothing )

        ( SetDate date, _ ) ->
            ( { model | date = date, verdict = Nothing }, Cmd.none, Nothing )

        ( SetNote note, _ ) ->
            ( { model | note = note }, Cmd.none, Nothing )

        ( SetReason reason, _ ) ->
            ( { model | reason = reason }, Cmd.none, Nothing )

        ( PeriodMsg inner, _ ) ->
            let
                ( state, cmd ) =
                    Select.update inner model.period
            in
            ( { model | period = state, verdict = Nothing }, Cmd.map PeriodMsg cmd, Nothing )

        ( RoomMsg inner, _ ) ->
            let
                ( state, cmd ) =
                    Select.update inner model.room
            in
            ( { model | room = state, verdict = Nothing }, Cmd.map RoomMsg cmd, Nothing )

        ( SubMsg inner, _ ) ->
            let
                ( state, cmd ) =
                    Select.update inner model.sub
            in
            ( { model | sub = state, verdict = Nothing }, Cmd.map SubMsg cmd, Nothing )

        ( GotFree result, _ ) ->
            ( { model | free = Ui.settle model.free result |> Tuple.first }, Cmd.none, Nothing )

        ( RetryFree, Just l ) ->
            ( { model | free = Remote.refresh model.free }, loadFree context l, Nothing )

        ( Submit, Just l ) ->
            if model.busy then
                ( model, Cmd.none, Nothing )

            else if model.action == Cancel then
                if String.isEmpty (String.trim model.note) then
                    ( { model | error = Just (text (Settings.locale context.settings) "Oppgi hvorfor timen avlyses." "Say why the lesson is cancelled.") }, Cmd.none, Nothing )

                else
                    let
                        ( next, cmd ) =
                            save context model l (encodeFields model)
                    in
                    ( next, cmd, Nothing )

            else
                ( { model | busy = True, error = Nothing }, check context model l, Nothing )

        ( GotCheck (Ok verdict), Just l ) ->
            if allowed model verdict then
                let
                    ( next, cmd ) =
                        save context { model | busy = False } l (encodeFields model)
                in
                ( next, cmd, Nothing )

            else
                ( { model | busy = False, verdict = Just verdict }, Cmd.none, Nothing )

        ( GotCheck (Err failure), _ ) ->
            ( { model | busy = False, error = Just (failureText (Settings.locale context.settings) failure), keys = Api.settleKey (Err failure) model.keys }, Cmd.none, Nothing )

        ( Use s, Just l ) ->
            let
                ( next, cmd ) =
                    save context model l [ ( "date", Encode.string s.date ), ( "period", Encode.int s.period ), ( "roomId", Encode.int s.roomId ) ]
            in
            ( next, cmd, Nothing )

        ( Restore, Just l ) ->
            let
                ( next, cmd ) =
                    save context model l [ ( "status", Encode.string "scheduled" ) ]
            in
            ( next, cmd, Nothing )

        ( GotSaved (Ok lesson), _ ) ->
            ( { model | lesson = Just lesson, action = Menu, verdict = Nothing, busy = False, reason = "", note = "", keys = Api.settleKey (Ok ()) model.keys }
            , Cmd.none
            , Just lesson
            )

        ( GotSaved (Err failure), _ ) ->
            -- The 409 of a clash carries the clashes and the suggestions in its body (member "current").
            case clashOf failure of
                Just verdict ->
                    ( { model | busy = False, verdict = Just verdict, keys = Api.settleKey (Err failure) model.keys }, Cmd.none, Nothing )

                Nothing ->
                    let
                        -- somebody else changed the lesson first: the drawer shows it as it is now, and the next save is for that one
                        theirs =
                            Api.current Api.Timetable.lessonDecoder failure
                    in
                    ( { model
                        | busy = False
                        , error = Just (failureText (Settings.locale context.settings) failure)
                        , lesson = Maybe.map Just theirs |> Maybe.withDefault model.lesson
                        , keys = Api.settleKey (Err failure) model.keys
                      }
                    , Cmd.none
                    , theirs
                    )


{-| The clashes and suggestions of a 409 `clash`, read from the member `current` of its body.
-}
clashOf : Api.Failure -> Maybe Verdict
clashOf failure =
    if failure.status == 409 && failure.code == "clash" then
        Api.toProblem failure |> Remote.extension "current" Api.Timetable.verdictDecoder

    else
        Nothing


failureText : Locale -> Api.Failure -> String
failureText locale failure =
    if String.isEmpty failure.message then
        text locale "Kunne ikke lagre." "Could not save."

    else
        Api.reason locale failure


view : Context -> List Room -> Model -> Html Msg
view context rooms model =
    case model.lesson of
        Just l ->
            if Context.can context "timetable.write" then
                Layout.stack [ Layout.gap 3 ]
                    [ Html.div [ Html.Attributes.id "lesson-actions" ] [ body context rooms model l ] ]

            else
                Html.text ""

        Nothing ->
            Html.text ""


body : Context -> List Room -> Model -> Lesson -> Html Msg
body context rooms model l =
    let
        settings =
            context.settings

        tx nb en =
            text (Settings.locale settings) nb en

        button id label attrs =
            Button.view ([ Button.id id, Button.settings settings ] ++ attrs) label

        -- the day, the period and a cancellation are locked by a taken register (the server refuses them)
        locked =
            l.registerStatus == "taken"

        -- a teacher at the weekly maximum can only be put in with a reason, by a person who may override
        freeOption person =
            let
                option =
                    Select.option person.id person.name
            in
            if person.full then
                option
                    |> Select.withDescription (tx "Har allerede maks antall timer denne uken" "Already at the weekly maximum")
                    |> (if Context.can context "timetable.override" then
                            identity

                        else
                            Select.disabledOption
                       )

            else
                option

        lockedNote =
            if locked then
                [ Html.p [ Html.Attributes.id "lesson-locked" ] [ Html.text (tx "Oppmøtet i denne timen er ført, så den kan ikke flyttes eller avlyses." "The register of this lesson is taken, so it cannot move or be cancelled.") ] ]

            else
                []

        actionButtons =
            Layout.row [ Layout.gap 2, Layout.wrap ]
                ([ button "lesson-action-move" (tx "Flytt …" "Move…") [ Button.secondary, Button.disabled locked, Button.onClick (Choose Move) ]
                 , button "lesson-action-room" (tx "Bytt rom" "Change room") [ Button.secondary, Button.onClick (Choose ChangeRoom) ]
                 , button "lesson-action-substitute" (tx "Vikar" "Substitute") [ Button.secondary, Button.onClick (Choose Substitute) ]
                 ]
                    ++ [ if l.status == "cancelled" then
                            button "lesson-action-restore" (tx "Gjenopprett" "Restore") [ Button.secondary, Button.onClick Restore ]

                         else
                            button "lesson-action-cancel" (tx "Avlys" "Cancel lesson") [ Button.danger, Button.disabled locked, Button.onClick (Choose Cancel) ]
                       ]
                )

        footer =
            Layout.row [ Layout.gap 2 ]
                [ button "lesson-save" (tx "Lagre" "Save") [ Button.primary, Button.loading model.busy, Button.onClick Submit ]
                , button "lesson-back" (tx "Tilbake" "Back") [ Button.ghost, Button.onClick (Choose Menu) ]
                ]

        roomSelect =
            Select.view RoomMsg
                [ Select.label (tx "Rom" "Room")
                , Select.options (rooms |> List.filter .active |> List.map (\r -> Select.option r.id (r.code ++ " (" ++ String.fromInt r.capacity ++ ")")))
                , Select.settings settings
                ]
                model.room

        fields =
            case model.action of
                Menu ->
                    lockedNote ++ [ actionButtons ]

                Move ->
                    [ TextInput.view [ TextInput.id "lesson-date", TextInput.label (tx "Dato (år-måned-dag)" "Date (year-month-day)"), TextInput.value model.date, TextInput.onInput SetDate, TextInput.onEnter Submit, TextInput.settings settings ]
                    , Select.view PeriodMsg
                        [ Select.label (tx "Time" "Period")
                        , Select.options (List.range 1 7 |> List.map (\n -> Select.option n (tx "Time " "Period " ++ String.fromInt n)))
                        , Select.settings settings
                        ]
                        model.period
                    , roomSelect
                    , footer
                    ]

                ChangeRoom ->
                    [ roomSelect, footer ]

                Substitute ->
                    [ Select.view SubMsg
                        [ Select.label (tx "Ledig lærer" "Free teacher")
                        , Select.remote (Remote.map (List.map freeOption) model.free)
                        , Select.onRetry RetryFree
                        , Select.clearable
                        , Select.settings settings
                        ]
                        model.sub
                    , footer
                    ]

                Cancel ->
                    [ TextInput.view [ TextInput.id "lesson-cancel-reason", TextInput.label (tx "Hvorfor avlyses timen?" "Why is the lesson cancelled?"), TextInput.value model.note, TextInput.onInput SetNote, TextInput.onEnter Submit, TextInput.settings settings ]
                    , footer
                    ]
    in
    Layout.stack [ Layout.gap 3 ]
        (fields
            ++ [ errorView settings model.error, verdictView settings model ]
        )


errorView : Settings.Settings -> Maybe String -> Html msg
errorView settings error =
    case error of
        Just message ->
            Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] message

        Nothing ->
            Html.text ""


verdictView : Settings.Settings -> Model -> Html Msg
verdictView settings model =
    case model.verdict of
        Nothing ->
            Html.text ""

        Just verdict ->
            let
                tx nb en =
                    text (Settings.locale settings) nb en

                softOnly =
                    verdict.overridable && List.all .soft verdict.clashes
            in
            Layout.stack [ Layout.gap 3 ]
                [ Html.div [ Html.Attributes.id "lesson-clashes" ]
                    [ Alert.view [ Alert.tone Theme.Danger, Alert.title (tx "Dette kolliderer med timeplanen" "This clashes with the timetable"), Alert.settings settings ]
                        (verdict.clashes |> List.map .message |> String.join " ")
                    ]
                , if softOnly then
                    TextInput.view [ TextInput.id "lesson-override-reason", TextInput.label (tx "Begrunnelse for å gå videre" "Reason to go on anyway"), TextInput.value model.reason, TextInput.onInput SetReason, TextInput.onEnter Submit, TextInput.settings settings ]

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
                                        [ Button.id ("lesson-suggestion-" ++ String.fromInt i), Button.secondary, Button.small, Button.onClick (Use s), Button.settings settings ]
                                        (Ui.date settings s.date ++ " " ++ Timetable.clock s.startsMin ++ ", " ++ s.room)
                                )
                        )
                ]
