module Page.ApplicationForm exposing (Model, Msg, init, isDirty, save, update, view)

{-| `/admissions/new` and `/admissions/:id/edit`: the application itself. Only the name, the level and
where it came from are needed for an inquiry; the board asks for the rest when a stage needs it. A 409
shows both versions in a `ConflictResolver` and keeps the draft; `isDirty` is for the `LeaveGuard`.
-}

import Api
import Api.Admissions as Data exposing (Application, Detail, Intakes)
import Api.Json
import Context exposing (Context)
import Copy
import Copy.Admissions as Words
import Html exposing (Html)
import Json.Decode as Decode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConflictResolver as Conflict
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.AdmissionsSpec as Spec
import Route
import RouteTitle
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { id : Maybe Int
    , form : Form.State ()
    , base : Remote Application
    , intakes : Remote Intakes
    , found : Remote (List (Select.Option Int))
    , searched : String
    , latest : Remote Application
    , conflict : Conflict.State
    , keys : Api.Keys
    }


type Msg
    = GotIntakes (Result Api.Failure Intakes)
    | GotBase (Result Api.Failure Detail)
    | GotFound String (Result Api.Failure (List (Select.Option Int)))
    | Reload
    | RetryLists
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Detail)
    | GotLatest (Result Api.Failure Detail)
    | ConflictMsg Conflict.Msg
    | Merged (List ( String, Maybe String ))


init : Context -> String -> Maybe Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , form = Form.init Spec.application |> Form.set Spec.applicationFields.source (Just "web") |> Form.markClean
      , base = Remote.Loading
      , intakes = Remote.Loading
      , found = Remote.Loading
      , searched = ""
      , latest = Remote.NotAsked
      , conflict = Conflict.init "application-conflict"
      , keys = Api.initKeys nonce
      }
    , Cmd.batch
        [ loadIntakes context
        , id |> Maybe.map (\n -> load context n GotBase) |> Maybe.withDefault Cmd.none
        , search context ""
        ]
    )


loadIntakes : Context -> Cmd Msg
loadIntakes context =
    Ui.get context.settings "/api/intakes" Data.intakesDecoder GotIntakes


{-| The lists of the form again; what is typed stays.
-}
readLists : Context -> Model -> ( Model, Cmd Msg )
readLists context model =
    ( { model | intakes = Remote.refresh model.intakes, found = Remote.refresh model.found }
    , Cmd.batch [ loadIntakes context, search context model.searched ]
    )


load : Context -> Int -> (Result Api.Failure Detail -> Msg) -> Cmd Msg
load context id toMsg =
    Ui.get context.settings ("/api/applications/" ++ String.fromInt id) Data.detailDecoder toMsg


search : Context -> String -> Cmd Msg
search context typed =
    Ui.get context.settings
        (Url.Builder.absolute [ "api", "students" ] [ Url.Builder.int "pageSize" 8, Url.Builder.string "status" "active", Url.Builder.string "q" typed ])
        (Api.Json.listDecoder
            (Decode.map4 (\id first last group -> Select.option id (first ++ " " ++ last) |> Select.withMeta group)
                (Decode.field "id" Decode.int)
                (Decode.field "firstName" Decode.string)
                (Decode.field "lastName" Decode.string)
                (Decode.field "group" Decode.string)
            )
        )
        (GotFound typed)


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


{-| The message of Ctrl+S.
-}
save : Msg
save =
    Save


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


unauthorized : Api.Failure -> Effect
unauthorized failure =
    if failure.status == 401 then
        Unauthorized

    else
        NoEffect


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotIntakes result ->
            let
                ( intakes, effect ) =
                    Ui.settle model.intakes result

                -- a new application starts in the newest intake
                newest =
                    Remote.toMaybe intakes |> Maybe.andThen (.years >> List.head) |> Maybe.map .id
            in
            ( { model
                | intakes = intakes
                , form =
                    if model.id == Nothing && not (Form.isDirty model.form) then
                        Form.set Spec.applicationFields.intake newest model.form |> Form.markClean

                    else
                        model.form
              }
            , Cmd.none
            , effect
            )

        GotBase result ->
            let
                ( base, effect ) =
                    Ui.settle model.base (Result.map .application result)
            in
            ( { model
                | base = base
                , form =
                    case result of
                        Ok detail ->
                            Form.init Spec.application |> Spec.fillApplication detail.application |> Form.markClean

                        Err _ ->
                            model.form
              }
            , Cmd.none
            , effect
            )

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
            , Cmd.batch [ lists, model.id |> Maybe.map (\n -> load context n GotBase) |> Maybe.withDefault Cmd.none ]
            , NoEffect
            )

        RetryLists ->
            readLists context model |> (\( next, cmd ) -> ( next, cmd, NoEffect ))

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update Spec.application inner model.form

                typed =
                    Form.query Spec.applicationFields.siblingOf form
            in
            ( { model
                | form = form
                , searched = typed
                , found =
                    if typed /= model.searched then
                        Remote.refresh model.found

                    else
                        model.found
              }
            , Cmd.batch
                [ Cmd.map FormMsg cmd
                , if typed /= model.searched then
                    search context typed

                  else
                    Cmd.none
                ]
            , NoEffect
            )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale context.settings) Spec.application model.form

                ( key, keys ) =
                    Api.takeKey model.keys

                ( method, path ) =
                    case model.id of
                        Just n ->
                            ( "PUT", "/api/applications/" ++ String.fromInt n )

                        Nothing ->
                            ( "POST", "/api/applications" )

                send r =
                    Api.request
                        { language = Context.language context.settings
                        , method = method
                        , path = path
                        , key = key
                        , body = Just (Spec.encodeApplication (Remote.toMaybe model.base |> Maybe.map .version |> Maybe.withDefault 0) r.values)
                        , decoder = Data.detailDecoder
                        , toMsg = Saved r.ticket
                        }
            in
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, attempt.request |> Maybe.map send |> Maybe.withDefault Cmd.none ]
                , NoEffect
                )

        Saved ticket result ->
            let
                ( form, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.submissionError) Spec.application model.form

                settled =
                    { model | form = form, keys = Api.settleKey result model.keys }
            in
            case ( result, model.id ) of
                ( Ok detail, _ ) ->
                    ( { settled | form = Form.markClean form, base = Remote.Loaded detail.application }
                    , Cmd.map FormMsg cmd
                    , GoToAnnounce (boardOf (Just detail.application))
                        (text (Settings.locale context.settings) "Søknaden er lagret" "Application saved")
                        (detail.application.number ++ " " ++ Data.name detail.application)
                    )

                ( Err failure, Just id ) ->
                    if failure.code == "conflict" then
                        ( { settled | latest = Remote.Loading, conflict = Conflict.reset model.conflict }, Cmd.batch [ Cmd.map FormMsg cmd, load context id GotLatest ], NoEffect )

                    else
                        ( settled, Cmd.map FormMsg cmd, unauthorized failure )

                ( Err failure, Nothing ) ->
                    ( settled, Cmd.map FormMsg cmd, unauthorized failure )

        GotLatest result ->
            let
                ( latest, effect ) =
                    Ui.settle model.latest (Result.map .application result)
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
                            | form = List.foldl (merge (Spec.fromApplication theirs)) model.form choices
                            , base = Remote.Loaded theirs
                            , latest = Remote.NotAsked
                            , conflict = Conflict.reset model.conflict
                        }

                Nothing ->
                    ( model, Cmd.none, NoEffect )


boardOf : Maybe Application -> String
boardOf application =
    Route.href Route.Admissions
        ++ (application |> Maybe.map (\a -> "?intake=" ++ String.fromInt a.intakeYearId ++ "&yearLevel=" ++ String.fromInt a.yearLevel) |> Maybe.withDefault "")



-- THE 409


{-| The fields two people may both have changed, as text to compare. The intake year, the source and the
sibling have a text of their own so the choice can be put back.
-}
compared : Context -> List ( String, String, Spec.ApplicationValues -> String )
compared context =
    let
        t =
            text (Settings.locale context.settings)

        optional get =
            get >> Maybe.withDefault ""
    in
    [ ( "yearLevel", t "Trinn" "Year level", .yearLevel >> String.fromInt )
    , ( "firstName", t "Fornavn" "First name", .firstName )
    , ( "lastName", t "Etternavn" "Last name", .lastName )
    , ( "dateOfBirth", t "Fødselsdato" "Date of birth", .dateOfBirth >> Maybe.map (Format.date (Settings.locale context.settings)) >> Maybe.withDefault "" )
    , ( "currentSchool", t "Nåværende skole" "Current school", optional .currentSchool )
    , ( "source", t "Kom fra" "Came from", .source >> Words.sourceName (Settings.locale context.settings) )
    , ( "guardianName", t "Foresattes navn" "Guardian's name", optional .guardianName )
    , ( "guardianEmail", t "Foresattes e-post" "Guardian's email", optional .guardianEmail )
    , ( "guardianPhone", t "Foresattes telefon" "Guardian's phone", optional .guardianPhone )
    ]


merge : Spec.ApplicationValues -> ( String, Maybe String ) -> Form.State () -> Form.State ()
merge theirs ( id, value ) state =
    let
        f =
            Spec.applicationFields

        v =
            Maybe.withDefault "" value
    in
    case id of
        "yearLevel" ->
            Form.set f.yearLevel (String.toInt v) state

        "firstName" ->
            Form.set f.firstName v state

        "lastName" ->
            Form.set f.lastName v state

        "dateOfBirth" ->
            Form.set f.dateOfBirth (Ui.readDate v) state

        "currentSchool" ->
            Form.set f.currentSchool v state

        "source" ->
            let
                name source =
                    [ Words.sourceName (Locale.fromCode "en" |> Maybe.withDefault Locale.default) source, Words.sourceName (Locale.fromCode "nb" |> Maybe.withDefault Locale.default) source ]
            in
            if List.member v (name theirs.source) then
                Form.set f.source (Just theirs.source) state |> Form.set f.siblingOf theirs.siblingOf

            else
                state

        "guardianName" ->
            Form.set f.guardianName v state

        "guardianEmail" ->
            Form.set f.guardianEmail v state

        "guardianPhone" ->
            Form.set f.guardianPhone v state

        _ ->
            state


conflictFields : Context -> Model -> Application -> List (Conflict.Field String)
conflictFields context model theirs =
    case ( Remote.toMaybe model.base, Form.toValues (Settings.locale context.settings) Spec.application model.form ) of
        ( Just base, Ok yours ) ->
            List.map
                (\( id, label, get ) ->
                    Conflict.field id
                        label
                        { base = Just (get (Spec.fromApplication base)), yours = Just (get yours), theirs = Just (get (Spec.fromApplication theirs)) }
                )
                (compared context)

        _ ->
            []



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
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title =
                if model.id == Nothing then
                    text locale "Ny søknad" "New application"

                else
                    text locale "Rediger søknaden" "Edit application"
            , subtitle = Remote.toMaybe model.base |> Maybe.map (\a -> a.number ++ " " ++ Data.name a) |> Maybe.withDefault ""
            , back = Just ( boardOf (Remote.toMaybe model.base), RouteTitle.title locale Route.Admissions )
            , actions = []
            , badges = []
            }
        , if model.id == Nothing then
            viewForm context model

          else
            Layout.stack [ Layout.gap 4 ]
                (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.id "application-form-load", RemoteView.settings settings ] model.base (\_ -> [ viewForm context model ]))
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
            text locale "Søknaden er endret av noen andre" "Someone else changed this application"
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
                    { label = title, ids = Ids.string, fields = Remote.map (conflictFields context model) model.latest }
                    model.conflict
                ]


viewForm : Context -> Model -> Html Msg
viewForm context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg Spec.application model.form

        f =
            Spec.applicationFields

        levels intakes =
            intakes.items
                |> List.filter (\i -> Just i.yearId == Form.get f.intake model.form)
                |> List.map (\i -> Select.option i.yearLevel (String.fromInt i.yearLevel))
    in
    FormLayout.view
        [ FormLayout.id "application-form", FormLayout.onSubmit Save, FormLayout.saving (saving model), FormLayout.settings settings ]
        [ FormLayout.requiredNote [ FormLayout.settings settings ]
        , Form.summary bound
        , FormLayout.section (text locale "Søker" "Applicant")
            ""
            [ FormLayout.grid 2
                [ Form.textInput bound f.firstName [ TextInput.autofocus, TextInput.settings settings ]
                , Form.textInput bound f.lastName [ TextInput.settings settings ]
                , Form.select bound f.intake (Remote.map (.years >> List.map (\y -> Select.option y.id y.name)) model.intakes) [ Select.onRetry RetryLists, Select.settings settings ]
                , Form.select bound f.yearLevel (Remote.map levels model.intakes) [ Select.onRetry RetryLists, Select.settings settings ]
                , Form.datePicker bound f.dateOfBirth [ DatePicker.settings settings ]
                , Form.textInput bound f.currentSchool [ TextInput.settings settings ]
                , Form.select bound f.source (Remote.Loaded (List.map (\s -> Select.option s (Words.sourceName locale s)) Spec.sources)) [ Select.settings settings ]
                , Form.select bound f.siblingOf model.found [ Select.serverSearch, Select.onRetry RetryLists, Select.clearable, Select.settings settings ]
                ]
            ]
        , FormLayout.section (text locale "Foresatt" "Guardian")
            (text locale "Trengs når søknaden går fra forespørsel til søkt." "Needed when the application goes from inquiry to applied.")
            [ FormLayout.grid 2
                [ Form.textInput bound f.guardianName [ TextInput.settings settings ]
                , Form.textInput bound f.guardianEmail [ TextInput.settings settings ]
                , Form.textInput bound f.guardianPhone [ TextInput.settings settings ]
                ]
            ]
        , FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.href (Link.internal (boardOf (Remote.toMaybe model.base))), Button.settings settings ] (Copy.cancel locale)
            , Button.view [ Button.primary, Button.submit, Button.loading (saving model), Button.id "application-save", Button.settings settings ] (text locale "Lagre" "Save")
            ]
        ]
