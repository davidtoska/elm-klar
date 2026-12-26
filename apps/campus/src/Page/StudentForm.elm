module Page.StudentForm exposing (Model, Msg, init, isDirty, isFor, save, update, view)

{-| Screen 5: the student form, create and edit. The pattern later forms copy: one declaration
(`Page.StudentSpec`), one `Form.State`, one request per save with its own Idempotency-Key, the
server's field messages on their fields (also on a guardian row), the 409 answered by a
`ConflictResolver` that keeps the draft, and `isDirty` for the application's `LeaveGuard`.
-}

import Api
import Api.Json
import Api.People exposing (Group, Student)
import Context exposing (Context)
import Copy
import Copy.People as People
import Html exposing (Html)
import Json.Decode as Decode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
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
import Klar.MaskedInput as MaskedInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.StudentSpec as Spec exposing (Fields, GuardianFields)
import Route
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { id : Maybe Int
    , form : Form.State ()
    , base : Remote Student
    , latest : Remote Student
    , conflict : Conflict.State
    , groups : Remote (List Group)
    , found : Remote (List (Select.Option Int))
    , searched : String
    , keys : Api.Keys
    }


type Msg
    = GotStudent (Result Api.Failure Student)
    | GotGroups (Result Api.Failure (List Group))
    | GotFound String (Result Api.Failure (List (Select.Option Int)))
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Student)
    | GotLatest (Result Api.Failure Student)
    | ConflictMsg Conflict.Msg
    | Merged (List ( String, Maybe String ))
    | Reload
    | RetryGroups
    | RetryGuardians


{-| The page for `Just id` (edit) or `Nothing` (create). `nonce` makes the page's keys its own.
-}
init : Context -> String -> Maybe Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , form = blank context
      , base = Remote.Loading
      , latest = Remote.NotAsked
      , conflict = Conflict.init "student-conflict"
      , groups = Remote.Loading
      , found = Remote.NotAsked
      , searched = ""
      , keys = Api.initKeys nonce
      }
    , Cmd.batch
        [ loadGroups context
        , case id of
            Just n ->
                loadStudent context n GotStudent

            Nothing ->
                Cmd.none
        ]
    )


loadStudent : Context -> Int -> (Result Api.Failure Student -> Msg) -> Cmd Msg
loadStudent context id toMsg =
    Ui.get context.settings ("/api/students/" ++ String.fromInt id) Api.People.studentDecoder toMsg


loadGroups : Context -> Cmd Msg
loadGroups context =
    Ui.get context.settings "/api/groups" Api.People.groupsDecoder GotGroups


blank : Context -> Form.State ()
blank context =
    Form.init Spec.form
        |> Form.set Spec.fields.status (Just "active")
        |> Form.set Spec.fields.enrolledOn (Settings.today context.settings)
        |> Form.markClean


{-| True while the draft differs from what was loaded: the application's `LeaveGuard` asks about it.
-}
isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


{-| Is this the page for that student (`Nothing`: the create page)? A draft survives a session that ended.
-}
isFor : Maybe Int -> Model -> Bool
isFor id model =
    model.id == id


{-| The message of Ctrl+S.
-}
save : Msg
save =
    Save


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotStudent result ->
            let
                ( base, effect ) =
                    Ui.settle model.base result
            in
            case result of
                Ok student ->
                    ( { model | base = base, form = loaded student }, Cmd.none, effect )

                Err _ ->
                    ( { model | base = base }, Cmd.none, effect )

        GotGroups result ->
            let
                ( groups, effect ) =
                    Ui.settle model.groups result
            in
            ( { model | groups = groups }, Cmd.none, effect )

        GotFound typed result ->
            if typed /= model.searched then
                ( model, Cmd.none, NoEffect )

            else
                Ui.settle model.found result |> (\( found, effect ) -> ( { model | found = found }, Cmd.none, effect ))

        RetryGroups ->
            ( { model | groups = Remote.refresh model.groups }, loadGroups context, NoEffect )

        RetryGuardians ->
            ( { model | found = Remote.refresh model.found }, searchGuardians context model.searched, NoEffect )

        Reload ->
            ( { model | base = Remote.refresh model.base, groups = Remote.refresh model.groups }
            , Cmd.batch
                [ loadGroups context
                , model.id |> Maybe.map (\n -> loadStudent context n GotStudent) |> Maybe.withDefault Cmd.none
                ]
            , NoEffect
            )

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
                , searched |> Maybe.map (searchGuardians context) |> Maybe.withDefault Cmd.none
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
                        , path = model.id |> Maybe.map (\n -> "/api/students/" ++ String.fromInt n) |> Maybe.withDefault "/api/students"
                        , key = key
                        , body = Just (Spec.encode (Remote.toMaybe model.base |> Maybe.map .version |> Maybe.withDefault 0) (currency model) r.values)
                        , decoder = Api.People.studentDecoder
                        , toMsg = Saved r.ticket
                        }
            in
            if busy then
                -- a second press while the first is on its way is not a second write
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

                keys =
                    Api.settleKey result model.keys

                settled =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok student ->
                    ( { settled | form = Form.markClean state, base = Remote.Loaded student }
                    , Cmd.map FormMsg cmd
                    , GoToAnnounce (Route.href (Route.StudentDetail student.id)) (Locale.pick (Settings.locale context.settings) { nb = "Eleven er lagret", en = "Student saved" }) (student.firstName ++ " " ++ student.lastName)
                    )

                Err failure ->
                    if failure.status == 409 then
                        ( { settled | latest = Remote.refresh model.latest, conflict = Conflict.reset model.conflict }
                        , Cmd.batch [ Cmd.map FormMsg cmd, model.id |> Maybe.map (\n -> loadStudent context n GotLatest) |> Maybe.withDefault Cmd.none ]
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
                            | form = mergeGuardians (Settings.locale context.settings) theirs choices (List.foldl (merge (Settings.locale context.settings)) model.form choices)
                            , base = Remote.Loaded theirs
                            , latest = Remote.NotAsked
                            , conflict = Conflict.reset model.conflict
                        }

                Nothing ->
                    ( model, Cmd.none, NoEffect )


unauthorized : Api.Failure -> Effect
unauthorized failure =
    if failure.status == 401 then
        Unauthorized

    else
        NoEffect


currency : Model -> String
currency model =
    Remote.toMaybe model.base |> Maybe.andThen .detail |> Maybe.map .billingCurrency |> Maybe.withDefault "NOK"


loaded : Student -> Form.State ()
loaded student =
    case Spec.fromStudent student of
        Just values ->
            Form.init Spec.form
                |> Spec.fill values
                |> withGuardianNames (guardiansOf student)
                |> Form.markClean

        Nothing ->
            Form.init Spec.form


guardiansOf : Student -> List Api.People.GuardianRef
guardiansOf student =
    student.detail |> Maybe.map .guardians |> Maybe.withDefault []


{-| Show the name of each linked guardian in its row (the rows are in the order of the list).
-}
withGuardianNames : List Api.People.GuardianRef -> Form.State () -> Form.State ()
withGuardianNames guardians state =
    List.map2 (\row g -> Form.setOption row.existing (Select.option g.id g.name)) (Spec.guardianRowFields state) guardians
        |> List.foldl identity state


{-| The text of the first guardian row whose search box changed with this edit.
-}
changedQuery : Form.State () -> Form.State () -> Maybe String
changedQuery before after =
    List.map2 (\b a -> ( Form.query b.existing before, Form.query a.existing after )) (Spec.guardianRowFields before) (Spec.guardianRowFields after)
        |> List.filter (\( b, a ) -> a /= b)
        |> List.head
        |> Maybe.map Tuple.second


searchGuardians : Context -> String -> Cmd Msg
searchGuardians context typed =
    Ui.get context.settings
        (Url.Builder.absolute [ "api", "guardians" ] [ Url.Builder.int "pageSize" 8, Url.Builder.string "q" typed ])
        (Api.Json.listDecoder
            (Decode.map4 (\id first last email -> Select.option id (first ++ " " ++ last ++ " (" ++ email ++ ")"))
                (Decode.field "id" Decode.int)
                (Decode.field "firstName" Decode.string)
                (Decode.field "lastName" Decode.string)
                (Decode.field "email" Decode.string)
            )
        )
        (GotFound typed)



-- THE 409: what is compared, and how a choice is put back in the form


compared : Locale -> List ( String, String, Spec.Values -> String )
compared locale =
    let
        say nb en =
            Locale.pick locale { nb = nb, en = en }

        plain pick =
            pick >> Maybe.withDefault ""
    in
    [ ( "number", say "Elevnummer" "Student number", plain .number )
    , ( "firstName", say "Fornavn" "First name", .firstName )
    , ( "lastName", say "Etternavn" "Last name", .lastName )
    , ( "dateOfBirth", say "Fødselsdato" "Date of birth", .dateOfBirth >> Format.date locale )
    , ( "yearLevel", say "Årstrinn" "Year", .yearLevel >> String.fromInt )
    , ( "status", say "Status" "Status", .status >> Copy.statusName locale )
    , ( "enrolledOn", say "Innskrevet" "Enrolled on", .enrolledOn >> Format.date locale )
    , ( "email", say "E-post" "Email", plain .email )
    , ( "phone", say "Telefon" "Phone", plain .phone )
    , ( "address", say "Adresse" "Address", plain .address )
    , ( "postalCode", say "Postnummer" "Postal code", plain .postalCode )
    , ( "city", say "Sted" "City", plain .city )
    , ( "notes", say "Merknader" "Notes", plain .notes )
    , ( "medicalNote", say "Medisinsk merknad" "Medical note", plain .medicalNote )
    ]


merge : Locale -> ( String, Maybe String ) -> Form.State () -> Form.State ()
merge locale ( id, value ) state =
    let
        v =
            Maybe.withDefault "" value

        f =
            Spec.fields
    in
    case id of
        "number" ->
            Form.set f.number v state

        "firstName" ->
            Form.set f.firstName v state

        "lastName" ->
            Form.set f.lastName v state

        "dateOfBirth" ->
            Form.set f.dateOfBirth (Ui.readDate v) state

        "yearLevel" ->
            Form.set f.yearLevel (String.toInt v) state

        "status" ->
            Form.set f.status (Spec.statusesFor (Just "admitted") |> List.filter (\code -> Copy.statusName locale code == v) |> List.head) state

        "enrolledOn" ->
            Form.set f.enrolledOn (Ui.readDate v) state

        "email" ->
            Form.set f.email v state

        "phone" ->
            Form.set f.phone v state

        "address" ->
            Form.set f.address v state

        "postalCode" ->
            Form.set f.postalCode (Just v |> Maybe.andThen nonEmpty) state

        "city" ->
            Form.set f.city v state

        "notes" ->
            Form.set f.notes v state

        "medicalNote" ->
            Form.set f.medicalNote v state

        _ ->
            state


{-| The guardian rows are one field of the conflict: a line per guardian, with the relation and
what the guardian is for. Two versions that give the same text are the same list.
-}
guardianLine : Locale -> String -> String -> Bool -> Bool -> Bool -> Bool -> String
guardianLine locale name relation primary billing messages portal =
    let
        say nb en =
            Locale.pick locale { nb = nb, en = en }

        marks =
            List.filterMap identity
                [ ifTrue primary (say "hovedkontakt" "primary")
                , ifTrue billing (say "faktura" "billing")
                , ifTrue messages (say "meldinger" "messages")
                , ifTrue portal (say "portal" "portal")
                ]
    in
    name ++ " (" ++ String.join ", " (People.relationName locale relation :: marks) ++ ")"


ifTrue : Bool -> a -> Maybe a
ifTrue on value =
    if on then
        Just value

    else
        Nothing


guardianSummary : Locale -> List Api.People.GuardianRef -> String
guardianSummary locale guardians =
    guardians
        |> List.map (\g -> guardianLine locale g.name g.relation g.isPrimary g.isBilling g.receivesMessages g.portalAccess)
        |> String.join "; "


{-| The draft's rows as the same text: a linked guardian by the name either version knows, a new one by its own.
-}
draftGuardianSummary : Locale -> List Api.People.GuardianRef -> List Spec.GuardianValues -> String
draftGuardianSummary locale known rows =
    let
        nameOf row =
            case row.guardianId of
                Just id ->
                    known |> List.filter (\g -> g.id == id) |> List.head |> Maybe.map .name |> Maybe.withDefault ("#" ++ String.fromInt id)

                Nothing ->
                    String.trim (Maybe.withDefault "" row.firstName ++ " " ++ Maybe.withDefault "" row.lastName)
    in
    rows
        |> List.map (\r -> guardianLine locale (nameOf r) r.relation r.isPrimary r.isBilling r.receivesMessages r.portalAccess)
        |> String.join "; "


{-| When the list of guardians was chosen "theirs" the rows are theirs; "yours" (or no change) leaves the draft.
-}
mergeGuardians : Locale -> Student -> List ( String, Maybe String ) -> Form.State () -> Form.State ()
mergeGuardians locale theirs choices state =
    case List.filter (\( id, _ ) -> id == "guardians") choices of
        ( _, Just chosen ) :: _ ->
            if chosen == guardianSummary locale (guardiansOf theirs) then
                case Spec.fromStudent theirs of
                    Just values ->
                        state
                            |> Form.fillRows Spec.fields.guardians (\g row -> Spec.fillGuardian g row) values.guardians
                            |> withGuardianNames (guardiansOf theirs)

                    Nothing ->
                        state

            else
                state

        _ ->
            state


nonEmpty : String -> Maybe String
nonEmpty value =
    if String.isEmpty value then
        Nothing

    else
        Just value


conflictFields : Locale -> Model -> Student -> List (Conflict.Field String)
conflictFields locale model theirs =
    case ( Remote.toMaybe model.base |> Maybe.andThen Spec.fromStudent, Result.toMaybe (Form.toValues locale Spec.form model.form), Spec.fromStudent theirs ) of
        ( Just base, Just yours, Just latest ) ->
            let
                known =
                    guardiansOf theirs ++ (Remote.toMaybe model.base |> Maybe.map guardiansOf |> Maybe.withDefault [])

                guardianLabel =
                    Locale.pick locale { nb = "Foresatte", en = "Guardians" }
            in
            List.map
                (\( id, label, get ) -> Conflict.field id label { base = Just (get base), yours = Just (get yours), theirs = Just (get latest) })
                (compared locale)
                ++ [ Conflict.field "guardians"
                        guardianLabel
                        { base = Remote.toMaybe model.base |> Maybe.map (guardiansOf >> guardianSummary locale)
                        , yours = Just (draftGuardianSummary locale known yours.guardians)
                        , theirs = Just (guardianSummary locale (guardiansOf theirs))
                        }
                   ]

        _ ->
            []



-- VIEW


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        back =
            model.id |> Maybe.map (Route.StudentDetail >> Route.href) |> Maybe.withDefault (Route.href Route.Students)

        title =
            if model.id == Nothing then
                text locale "Ny elev" "New student"

            else
                text locale "Rediger elev" "Edit student"

        frame =
            viewForm context model back
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader { title = title, subtitle = "", back = Just ( back, Copy.student locale ), actions = [], badges = [] }
        , if model.id == Nothing then
            frame

          else
            Layout.stack [ Layout.gap 4 ]
                (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.id "student-form-load", RemoteView.settings settings ]
                    model.base
                    (\_ -> [ frame ])
                )
        , viewConflict context model
        ]


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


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

        year =
            Form.get f.yearLevel model.form

        groups =
            Remote.map (List.filter (\g -> Just g.yearLevel == year) >> List.map (\g -> Select.option g.id g.name)) model.groups

        grid =
            FormLayout.grid 2
    in
    FormLayout.view
        [ FormLayout.id "student-form", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings settings ]
        [ FormLayout.requiredNote [ FormLayout.settings settings ]
        , Form.summary bound
        , FormLayout.section (text locale "Identitet" "Identity")
            ""
            [ grid
                [ Form.textInput bound f.firstName [ TextInput.autofocus, TextInput.settings settings ]
                , Form.textInput bound f.lastName [ TextInput.settings settings ]
                , Form.datePicker bound f.dateOfBirth [ DatePicker.settings settings ]
                , Form.textInput bound f.number [ TextInput.hint (text locale "Tom: neste nummer tildeles." "Leave empty to get the next number."), TextInput.settings settings ]
                ]
            ]
        , FormLayout.section (text locale "Skole" "School")
            ""
            [ grid
                [ Form.select bound f.yearLevel (Remote.Loaded (List.map (\y -> Select.option y (People.yearShort locale y)) (List.range 8 13))) [ Select.settings settings ]
                , Form.select bound f.group groups [ Select.onRetry RetryGroups, Select.settings settings ]
                , Form.select bound f.status (Remote.Loaded (List.map (\s -> Select.option s (Copy.statusName locale s)) (Spec.statusesFor (Form.get f.status model.form)))) [ Select.settings settings ]
                , Form.datePicker bound f.enrolledOn [ DatePicker.settings settings ]
                , Form.datePicker bound f.leftOn [ DatePicker.settings settings ]
                ]
            ]
        , FormLayout.section (text locale "Kontakt" "Contact")
            ""
            [ grid
                [ Form.textInput bound f.email [ TextInput.email, TextInput.settings settings ]
                , Form.textInput bound f.phone [ TextInput.settings settings ]
                , Form.textInput bound f.address [ TextInput.settings settings ]
                , Form.maskedInput bound f.postalCode [ MaskedInput.settings settings ]
                , Form.textInput bound f.city [ TextInput.settings settings ]
                ]
            ]
        , FormLayout.section (text locale "Merknader og helse" "Notes and health")
            ""
            [ Form.textArea bound f.notes [ TextArea.settings settings ]
            , Form.textArea bound f.medicalNote [ TextArea.settings settings ]
            ]
        , FormLayout.section (text locale "Foresatte" "Guardians")
            ""
            (List.indexedMap (guardianRow context model bound) (Spec.guardianRowFields model.form)
                ++ [ Form.addRow bound f.guardians [ Button.secondary ] (text locale "Legg til foresatt" "Add guardian") ]
            )
        , FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.href (Link.internal back), Button.settings settings ] (Copy.cancel locale)
            , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "student-save", Button.settings settings ]
                (text locale "Lagre" "Save")
            ]
        ]


guardianRow : Context -> Model -> Form.View Msg -> Int -> GuardianFields -> Html Msg
guardianRow context model bound i row =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        f : Fields
        f =
            Spec.fields

        relation r name =
            Select.option r name
    in
    Card.view [ Card.title (text locale "Foresatt " "Guardian " ++ String.fromInt (i + 1)), Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ FormLayout.grid 2
                [ Form.select bound row.existing model.found [ Select.serverSearch, Select.onRetry RetryGuardians, Select.settings settings ]
                , Form.select bound
                    row.relation
                    (Remote.Loaded
                        [ relation "mother" (text locale "Mor" "Mother")
                        , relation "father" (text locale "Far" "Father")
                        , relation "guardian" (Copy.guardian locale)
                        , relation "other" (text locale "Annen" "Other")
                        ]
                    )
                    [ Select.settings settings ]
                , Form.textInput bound row.firstName [ TextInput.settings settings ]
                , Form.textInput bound row.lastName [ TextInput.settings settings ]
                , Form.textInput bound row.email [ TextInput.email, TextInput.settings settings ]
                , Form.textInput bound row.phone [ TextInput.settings settings ]
                ]
            , Layout.row [ Layout.gap 4, Layout.wrap ]
                [ Form.switch bound row.primary [ Switch.settings settings ]
                , Form.switch bound row.billing [ Switch.settings settings ]
                , Form.switch bound row.messages [ Switch.settings settings ]
                , Form.switch bound row.portal [ Switch.settings settings ]
                , Form.removeRow bound f.guardians i [ Button.danger, Button.small ]
                ]
            ]
        ]


viewConflict : Context -> Model -> Html Msg
viewConflict context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        title =
            text locale "Eleven er endret av noen andre" "Someone else changed this student"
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
