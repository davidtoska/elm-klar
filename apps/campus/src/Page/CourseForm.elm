module Page.CourseForm exposing (Model, Msg, init, update, view)

{-| Screen 8, the course form, create and edit: the fields, and the prerequisite rows with a
server-searched course on each. A 422 puts the server's message on its row
(`prerequisites.0.courseId`, for instance the cycle check).
-}

import Api
import Api.Catalogue exposing (Course, Department)
import Api.Json
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Json.Decode as Decode
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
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
import Page.CourseSpec as Spec exposing (PrerequisiteFields)
import Route
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { id : Maybe Int
    , form : Form.State ()
    , base : Maybe Course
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
    | Reload


init : Context -> String -> Maybe Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , form = blank
      , base = Nothing
      , departments = Remote.Loading
      , found = Remote.Loaded []
      , searched = ""
      , keys = Api.initKeys nonce
      }
    , Cmd.batch
        [ Ui.get context.settings "/api/departments" Api.Catalogue.departmentsDecoder GotDepartments
        , searchCourses context ""
        , case id of
            Just n ->
                loadCourse context n

            Nothing ->
                Cmd.none
        ]
    )


loadCourse : Context -> Int -> Cmd Msg
loadCourse context id =
    Ui.get context.settings ("/api/courses/" ++ String.fromInt id) Api.Catalogue.courseDecoder GotCourse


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
            case result of
                Ok course ->
                    ( { model | base = Just course, form = loaded course }, Cmd.none, NoEffect )

                Err failure ->
                    ( model, Cmd.none, unauthorized failure )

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
                ( { model | found = Result.withDefault [] result |> Remote.Loaded }, Cmd.none, NoEffect )

        Reload ->
            ( model, model.id |> Maybe.map (loadCourse context) |> Maybe.withDefault Cmd.none, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update Spec.form inner model.form

                searched =
                    changedQuery model.form state
            in
            ( { model | form = state, searched = Maybe.withDefault model.searched searched }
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
                        , body = Just (Spec.encode (model.base |> Maybe.map .version |> Maybe.withDefault 0) r.values)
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
                    ( { settled | form = Form.markClean state, base = Just course }
                    , Cmd.map FormMsg cmd
                    , GoToAnnounce (Route.href (Route.CourseDetail course.id)) (text (Settings.locale context.settings) "Fag lagret" "Course saved") (course.code ++ " " ++ course.title)
                    )

                Err failure ->
                    ( settled, Cmd.map FormMsg cmd, unauthorized failure )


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
                    (case model.base of
                        Just course ->
                            Remote.Loaded course

                        Nothing ->
                            Remote.Loading
                    )
                    (\_ -> [ frame ])
                )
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
                , Form.select bound f.department departments [ Select.settings settings ]
                , Form.select bound f.yearLevel (Remote.Loaded (numbers 8 13)) [ Select.settings settings ]
                , Form.select bound f.kind (Remote.Loaded [ Select.option "core" (text locale "Kjerne" "Core"), Select.option "elective" (text locale "Valgfag" "Elective") ]) [ Select.settings settings ]
                , Form.select bound f.credits (Remote.Loaded (numbers 1 10)) [ Select.settings settings ]
                , Form.select bound f.weeklyLessons (Remote.Loaded (numbers 1 12)) [ Select.settings settings ]
                , Form.select bound f.roomType (Remote.Loaded (List.map (\t -> Select.option t t) Spec.roomTypes)) [ Select.clearable, Select.settings settings ]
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
                [ Form.select bound row.course model.found [ Select.serverSearch, Select.settings settings ]
                , Form.select bound row.minMark (Remote.Loaded (List.map (\n -> Select.option n (String.fromInt n)) (List.range 1 6))) [ Select.settings settings ]
                ]
            , Layout.row [ Layout.gap 4, Layout.wrap ]
                [ Form.switch bound row.concurrent [ Switch.settings settings ]
                , Form.removeRow bound Spec.fields.prerequisites i [ Button.danger, Button.small ]
                ]
            ]
        ]
