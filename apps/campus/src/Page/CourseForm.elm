module Page.CourseForm exposing (Model, Msg, init, isDirty, save, update, view)

{-| Screen 8, the course form, create and edit: the fields, and the prerequisite rows with a
server-searched course on each. A 422 puts the server's message on its row
(`prerequisites.0.courseId`, for instance the cycle check). A 409 is answered by a
`ConflictResolver` that keeps the draft, and `isDirty` is for the application's `LeaveGuard`.
-}

import Api
import Api.Catalogue exposing (Course, Department, Prerequisite)
import Api.Json
import Context exposing (Context)
import Copy
import Copy.School as School
import Html exposing (Html)
import Json.Decode as Decode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as Conflict
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.CourseSpec as Spec exposing (PrerequisiteFields)
import Route
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { id : Maybe Int
    , form : Form.State ()
    , base : Remote Course
    , latest : Remote Course
    , conflict : Conflict.State
    , departments : Remote (List Department)
    , found : Remote (List (Select.Option Int))
    , searched : String
    , keys : Api.Keys
    }


type Msg
    = GotCourse (Result Api.Failure Course)
    | GotDepartments (Result Api.Failure (List Department))
    | GotFound String (Result Api.Failure (List (Select.Option Int)))
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Course)
    | GotLatest (Result Api.Failure Course)
    | ConflictMsg Conflict.Msg
    | Merged (List ( String, Maybe String ))
    | Reload
    | RetryLists


init : Context -> String -> Maybe Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , form = blank
      , base = Remote.Loading
      , latest = Remote.NotAsked
      , conflict = Conflict.init "course-conflict"
      , departments = Remote.Loading
      , found = Remote.Loading
      , searched = ""
      , keys = Api.initKeys nonce
      }
    , Cmd.batch
        [ loadDepartments context
        , searchCourses context ""
        , case id of
            Just n ->
                loadCourse context n

            Nothing ->
                Cmd.none
        ]
    )


{-| The lists of the form again; what is typed stays.
-}
readLists : Context -> Model -> ( Model, Cmd Msg )
readLists context model =
    ( { model | departments = Remote.refresh model.departments, found = Remote.refresh model.found }
    , Cmd.batch [ loadDepartments context, searchCourses context model.searched ]
    )


loadDepartments : Context -> Cmd Msg
loadDepartments context =
    Ui.get context.settings "/api/departments" Api.Catalogue.departmentsDecoder GotDepartments


loadCourse : Context -> Int -> Cmd Msg
loadCourse context id =
    loadWith context id GotCourse


loadWith : Context -> Int -> (Result Api.Failure Course -> Msg) -> Cmd Msg
loadWith context id toMsg =
    Ui.get context.settings ("/api/courses/" ++ String.fromInt id) Api.Catalogue.courseDecoder toMsg


{-| True while the draft differs from what was loaded: the application's `LeaveGuard` asks about it.
-}
isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


{-| The message of Ctrl+S.
-}
save : Msg
save =
    Save


blank : Form.State ()
blank =
    Form.init Spec.form
        |> Form.set Spec.fields.kind (Just "core")
        |> Form.set Spec.fields.credits (Just 3)
        |> Form.set Spec.fields.weeklyLessons (Just 3)
        |> Form.set Spec.fields.active True
        |> Form.markClean


loaded : Course -> Form.State ()
loaded course =
    Form.init Spec.form
        |> Spec.fill (Spec.fromCourse course)
        |> withNames course
        |> Form.markClean


{-| Show the code and title of each required course in its row (the rows are in the order of the list).
-}
withNames : Course -> Form.State () -> Form.State ()
withNames course state =
    List.map2 (\row p -> Form.setOption row.course (Select.option p.courseId (p.code ++ " " ++ p.title))) (Spec.prerequisiteRowFields state) course.prerequisites
        |> List.foldl identity state


unauthorized : Api.Failure -> Effect
unauthorized failure =
    if failure.status == 401 then
        Unauthorized

    else
        NoEffect


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotCourse result ->
            let
                ( base, effect ) =
                    Ui.settle model.base result
            in
            case result of
                Ok course ->
                    ( { model | base = base, form = loaded course }, Cmd.none, effect )

                Err _ ->
                    ( { model | base = base }, Cmd.none, effect )

        GotDepartments result ->
            let
                ( departments, effect ) =
                    Ui.settle model.departments result
            in
            ( { model | departments = departments }, Cmd.none, effect )

        GotFound typed result ->
            if typed /= model.searched then
                ( model, Cmd.none, NoEffect )

            else
                Ui.settle model.found result |> (\( found, effect ) -> ( { model | found = found }, Cmd.none, effect ))

        Reload ->
            let
                ( next, lists ) =
                    readLists context model
            in
            ( { next | base = Remote.refresh model.base }
            , Cmd.batch
                [ lists
                , model.id |> Maybe.map (loadCourse context) |> Maybe.withDefault Cmd.none
                ]
            , NoEffect
            )

        RetryLists ->
            readLists context model |> (\( next, cmd ) -> ( next, cmd, NoEffect ))

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update Spec.form inner model.form

                searched =
                    changedQuery model.form state
            in
            ( { model
                | form = state
                , searched = Maybe.withDefault model.searched searched
                , found = searched |> Maybe.map (\_ -> Remote.refresh model.found) |> Maybe.withDefault model.found
              }
            , Cmd.batch
                [ Cmd.map FormMsg cmd
                , searched |> Maybe.map (searchCourses context) |> Maybe.withDefault Cmd.none
                ]
            , NoEffect
            )

        Save ->
            let
                busy =
                    Submission.status (Form.submission model.form) == FormLayout.Submitting

                attempt =
                    Form.submit (Settings.locale context.settings) Spec.form model.form

                ( key, keys ) =
                    Api.takeKey model.keys

                send r =
                    Api.request
                        { language = Context.language context.settings
                        , method =
                            if model.id == Nothing then
                                "POST"

                            else
                                "PUT"
                        , path = model.id |> Maybe.map (\n -> "/api/courses/" ++ String.fromInt n) |> Maybe.withDefault "/api/courses"
                        , key = key
                        , body = Just (Spec.encode (Remote.toMaybe model.base |> Maybe.map .version |> Maybe.withDefault 0) r.values)
                        , decoder = Api.Catalogue.courseDecoder
                        , toMsg = Saved r.ticket
                        }
            in
            if busy then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
                , NoEffect
                )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.submissionError) Spec.form model.form

                settled =
                    { model | form = state, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok course ->
                    ( { settled | form = Form.markClean state, base = Remote.Loaded course }
                    , Cmd.map FormMsg cmd
                    , GoToAnnounce (Route.href (Route.CourseDetail course.id)) (text (Settings.locale context.settings) "Fag lagret" "Course saved") (course.code ++ " " ++ course.title)
                    )

                Err failure ->
                    if failure.status == 409 then
                        ( { settled | latest = Remote.refresh model.latest, conflict = Conflict.reset model.conflict }
                        , Cmd.batch [ Cmd.map FormMsg cmd, model.id |> Maybe.map (\n -> loadWith context n GotLatest) |> Maybe.withDefault Cmd.none ]
                        , NoEffect
                        )

                    else
                        ( settled, Cmd.map FormMsg cmd, unauthorized failure )

        GotLatest result ->
            let
                ( latest, effect ) =
                    Ui.settle model.latest result
            in
            ( { model | latest = latest }, Cmd.none, effect )

        ConflictMsg inner ->
            let
                ( conflict, cmd ) =
                    Conflict.update inner model.conflict
            in
            ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, NoEffect )

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    -- the merged draft is saved at once, against the version that was just read
                    update context
                        Save
                        { model
                            | form = mergePrerequisites (Settings.locale context.settings) theirs choices (List.foldl (merge (Settings.locale context.settings) (Remote.withDefault [] model.departments)) model.form choices)
                            , base = Remote.Loaded theirs
                            , latest = Remote.NotAsked
                            , conflict = Conflict.reset model.conflict
                        }

                Nothing ->
                    ( model, Cmd.none, NoEffect )



-- THE 409: what is compared, and how a choice is put back in the form


yesNo : Locale -> Bool -> String
yesNo locale on =
    if on then
        text locale "Ja" "Yes"

    else
        text locale "Nei" "No"


kindName : Locale -> String -> String
kindName locale kind =
    if kind == "elective" then
        text locale "Valgfag" "Elective"

    else
        text locale "Kjerne" "Core"


compared : Locale -> List Department -> List ( String, String, Spec.Values -> String )
compared locale departments =
    let
        department id =
            departments |> List.filter (\d -> d.id == id) |> List.head |> Maybe.map .name |> Maybe.withDefault ("#" ++ String.fromInt id)
    in
    [ ( "code", text locale "Kode" "Code", .code )
    , ( "title", text locale "Tittel" "Title", .title )
    , ( "department", text locale "Avdeling" "Department", .departmentId >> department )
    , ( "yearLevel", text locale "Årstrinn" "Year", .yearLevel >> String.fromInt )
    , ( "kind", text locale "Type" "Kind", .kind >> kindName locale )
    , ( "credits", text locale "Poeng" "Credits", .credits >> String.fromInt )
    , ( "weeklyLessons", text locale "Timer per uke" "Lessons per week", .weeklyLessons >> String.fromInt )
    , ( "doubleLesson", text locale "Dobbelttime" "Double lesson", .doubleLesson >> yesNo locale )
    , ( "roomType", text locale "Krever romtype" "Needs room type", .requiresRoomType >> Maybe.map (School.roomType locale) >> Maybe.withDefault "" )
    , ( "description", text locale "Beskrivelse" "Description", .description >> Maybe.withDefault "" )
    , ( "active", text locale "Aktiv" "Active", .active >> yesNo locale )
    ]


merge : Locale -> List Department -> ( String, Maybe String ) -> Form.State () -> Form.State ()
merge locale departments ( id, value ) state =
    let
        v =
            Maybe.withDefault "" value

        f =
            Spec.fields
    in
    case id of
        "code" ->
            Form.set f.code v state

        "title" ->
            Form.set f.title v state

        "department" ->
            Form.set f.department (departments |> List.filter (\d -> d.name == v) |> List.head |> Maybe.map .id) state

        "yearLevel" ->
            Form.set f.yearLevel (String.toInt v) state

        "kind" ->
            Form.set f.kind
                (Just
                    (if v == kindName locale "elective" then
                        "elective"

                     else
                        "core"
                    )
                )
                state

        "credits" ->
            Form.set f.credits (String.toInt v) state

        "weeklyLessons" ->
            Form.set f.weeklyLessons (String.toInt v) state

        "doubleLesson" ->
            Form.set f.doubleLesson (v == yesNo locale True) state

        "roomType" ->
            Form.set f.roomType
                (Spec.roomTypes |> List.filter (\t -> School.roomType locale t == v) |> List.head)
                state

        "description" ->
            Form.set f.description v state

        "active" ->
            Form.set f.active (v == yesNo locale True) state

        _ ->
            state


prerequisiteLine : Locale -> String -> Int -> Bool -> String
prerequisiteLine locale name minMark concurrent =
    name
        ++ " ("
        ++ text locale "minst " "min "
        ++ String.fromInt minMark
        ++ (if concurrent then
                ", " ++ text locale "samtidig" "concurrent"

            else
                ""
           )
        ++ ")"


prerequisiteSummary : Locale -> List Prerequisite -> String
prerequisiteSummary locale rows =
    rows
        |> List.map (\p -> prerequisiteLine locale (p.code ++ " " ++ p.title) p.minMark p.allowConcurrent)
        |> String.join "; "


{-| The draft's rows as the same text: a course by the name either version or the search box knows.
-}
draftPrerequisiteSummary : Locale -> List ( Int, String ) -> List Spec.PrerequisiteValues -> String
draftPrerequisiteSummary locale known rows =
    let
        nameOf id =
            known |> List.filter (\( n, _ ) -> n == id) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ("#" ++ String.fromInt id)
    in
    rows
        |> List.map (\r -> prerequisiteLine locale (nameOf r.courseId) r.minMark r.allowConcurrent)
        |> String.join "; "


{-| When the list of prerequisites was chosen "theirs" the rows are theirs; "yours" (or no change) leaves the draft.
-}
mergePrerequisites : Locale -> Course -> List ( String, Maybe String ) -> Form.State () -> Form.State ()
mergePrerequisites locale theirs choices state =
    case List.filter (\( id, _ ) -> id == "prerequisites") choices of
        ( _, Just chosen ) :: _ ->
            if chosen == prerequisiteSummary locale theirs.prerequisites then
                state
                    |> Form.fillRows Spec.fields.prerequisites Spec.fillPrerequisite (Spec.fromCourse theirs).prerequisites
                    |> withNames theirs

            else
                state

        _ ->
            state


conflictFields : Locale -> Model -> Course -> List (Conflict.Field String)
conflictFields locale model theirs =
    case ( Remote.toMaybe model.base, Result.toMaybe (Form.toValues locale Spec.form model.form) ) of
        ( Just base, Just yours ) ->
            let
                departments =
                    Remote.withDefault [] model.departments

                known =
                    List.map (\p -> ( p.courseId, p.code ++ " " ++ p.title )) (theirs.prerequisites ++ base.prerequisites)
                        ++ (Remote.withDefault [] model.found
                                |> List.map (\o -> ( Select.optionValue o, Select.optionLabel o ))
                           )
            in
            List.map
                (\( id, label, get ) ->
                    Conflict.field id
                        label
                        { base = Just (get (Spec.fromCourse base))
                        , yours = Just (get yours)
                        , theirs = Just (get (Spec.fromCourse theirs))
                        }
                )
                (compared locale departments)
                ++ [ Conflict.field "prerequisites"
                        (text locale "Forkunnskaper" "Prerequisites")
                        { base = Just (prerequisiteSummary locale base.prerequisites)
                        , yours = Just (draftPrerequisiteSummary locale known yours.prerequisites)
                        , theirs = Just (prerequisiteSummary locale theirs.prerequisites)
                        }
                   ]

        _ ->
            []


{-| The text of the first prerequisite row whose search box changed with this edit.
-}
changedQuery : Form.State () -> Form.State () -> Maybe String
changedQuery before after =
    List.map2 (\b a -> ( Form.query b.course before, Form.query a.course after )) (Spec.prerequisiteRowFields before) (Spec.prerequisiteRowFields after)
        |> List.filter (\( b, a ) -> a /= b)
        |> List.head
        |> Maybe.map Tuple.second


searchCourses : Context -> String -> Cmd Msg
searchCourses context typed =
    Ui.get context.settings
        (Url.Builder.absolute [ "api", "courses" ] [ Url.Builder.int "pageSize" 8, Url.Builder.string "q" typed ])
        (Api.Json.listDecoder
            (Decode.map3 (\id code title -> Select.option id (code ++ " " ++ title))
                (Decode.field "id" Decode.int)
                (Decode.field "code" Decode.string)
                (Decode.field "title" Decode.string)
            )
        )
        (GotFound typed)



-- VIEW


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        back =
            model.id |> Maybe.map (Route.CourseDetail >> Route.href) |> Maybe.withDefault (Route.href Route.Courses)

        frame =
            viewForm context model back
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title =
                if model.id == Nothing then
                    text locale "Nytt fag" "New course"

                else
                    text locale "Rediger fag" "Edit course"
            , subtitle = ""
            , back = Just ( back, text locale "Fag" "Courses" )
            , actions = []
            , badges = []
            }
        , if model.id == Nothing then
            frame

          else
            Layout.stack [ Layout.gap 4 ]
                (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.id "course-form-load", RemoteView.settings settings ]
                    model.base
                    (\_ -> [ frame ])
                )
        , viewConflict context model
        ]


viewConflict : Context -> Model -> Html Msg
viewConflict context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        title =
            text locale "Faget er endret av noen andre" "Someone else changed this course"
    in
    case model.latest of
        Remote.NotAsked ->
            Html.text ""

        _ ->
            Layout.stack [ Layout.gap 3 ]
                [ Alert.view [ Alert.tone Theme.Warning, Alert.title title, Alert.settings settings ]
                    (text locale "Utkastet ditt er beholdt. Velg verdi for hvert felt dere begge har endret, og bruk valget." "Your draft is kept. Choose a value for each field you both changed, then apply.")
                , Conflict.view ConflictMsg
                    [ Conflict.onApply Merged, Conflict.settings settings ]
                    { label = title
                    , ids = Ids.string
                    , fields = Remote.map (conflictFields locale model) model.latest
                    }
                    model.conflict
                ]


viewForm : Context -> Model -> String -> Html Msg
viewForm context model back =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg Spec.form model.form

        f =
            Spec.fields

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        numbers from to =
            List.map (\n -> Select.option n (String.fromInt n)) (List.range from to)

        departments =
            Remote.map (List.map (\d -> Select.option d.id d.name)) model.departments
    in
    FormLayout.view
        [ FormLayout.id "course-form", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings settings ]
        [ FormLayout.requiredNote [ FormLayout.settings settings ]
        , Form.summary bound
        , FormLayout.section (text locale "Fag" "Course")
            ""
            [ FormLayout.grid 2
                [ Form.textInput bound f.code [ TextInput.autofocus, TextInput.settings settings ]
                , Form.textInput bound f.title [ TextInput.settings settings ]
                , Form.select bound f.department departments [ Select.onRetry RetryLists, Select.settings settings ]
                , Form.select bound f.yearLevel (Remote.Loaded (numbers 8 13)) [ Select.settings settings ]
                , Form.select bound f.kind (Remote.Loaded [ Select.option "core" (text locale "Kjerne" "Core"), Select.option "elective" (text locale "Valgfag" "Elective") ]) [ Select.settings settings ]
                , Form.select bound f.credits (Remote.Loaded (numbers 1 10)) [ Select.settings settings ]
                , Form.select bound f.weeklyLessons (Remote.Loaded (numbers 1 12)) [ Select.settings settings ]
                , Form.select bound f.roomType (Remote.Loaded (List.map (\t -> Select.option t (School.roomType locale t)) Spec.roomTypes)) [ Select.clearable, Select.settings settings ]
                ]
            , Layout.row [ Layout.gap 4, Layout.wrap ]
                [ Form.switch bound f.doubleLesson [ Switch.settings settings ]
                , Form.switch bound f.active [ Switch.settings settings ]
                ]
            , Form.textArea bound f.description [ TextArea.settings settings ]
            ]
        , FormLayout.section (text locale "Forkunnskaper" "Prerequisites")
            ""
            (List.indexedMap (prerequisiteRow context model bound) (Spec.prerequisiteRowFields model.form)
                ++ [ Form.addRow bound f.prerequisites [ Button.secondary ] (text locale "Legg til forkunnskap" "Add prerequisite") ]
            )
        , FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.href (Link.internal back), Button.settings settings ] (Copy.cancel locale)
            , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "course-save", Button.settings settings ]
                (text locale "Lagre" "Save")
            ]
        ]


prerequisiteRow : Context -> Model -> Form.View Msg -> Int -> PrerequisiteFields -> Html Msg
prerequisiteRow context model bound i row =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (text locale "Forkunnskap " "Prerequisite " ++ String.fromInt (i + 1)), Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ FormLayout.grid 2
                [ Form.select bound row.course model.found [ Select.serverSearch, Select.onRetry RetryLists, Select.settings settings ]
                , Form.select bound row.minMark (Remote.Loaded (List.map (\n -> Select.option n (String.fromInt n)) (List.range 1 6))) [ Select.settings settings ]
                ]
            , Layout.row [ Layout.gap 4, Layout.wrap ]
                [ Form.switch bound row.concurrent [ Switch.settings settings ]
                , Form.removeRow bound Spec.fields.prerequisites i [ Button.danger, Button.small ]
                ]
            ]
        ]
