module Page.AdmissionsDetail exposing (Model, Msg, asksForMove, init, open, overlay, update)

{-| The drawer of one application, the same on the board and in the ranking: its data, the checklist of
documents, its history, and, when the board asked for a move that needs more, the fields of that stage
with a button that makes the move. `update` also says whether the board behind it must be read again.
-}

import Api
import Api.Admissions as Data exposing (Application, Detail)
import Context exposing (Context)
import Copy.Admissions as Copy
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Page.AdmissionsSpec as Spec
import Route
import Time
import Timetable
import Ui exposing (Effect(..))


type alias Model =
    { drawer : Drawer.State
    , title : String
    , id : Int
    , detail : Remote Detail
    , target : Maybe { stage : String, position : Int }
    , form : Form.State ()
    , writing : Bool
    , failure : Maybe String
    , keys : Api.Keys
    }


{-| The drawer is open with the fields of a stage a card was moved to.
-}
asksForMove : Model -> Bool
asksForMove model =
    model.target /= Nothing && Drawer.isOpen model.drawer


type Msg
    = Got Int (Result Api.Failure Detail)
    | Retry
    | DrawerMsg Drawer.Msg
    | Close
    | FormMsg Form.Msg
    | Move
    | Moved Submission.Ticket (Result Api.Failure Detail)
    | SetDocument String Bool
    | Lapse
    | Focused
    | Written (Result Api.Failure Detail)


init : String -> Model
init nonce =
    { drawer = Drawer.init "application-drawer"
    , title = ""
    , id = 0
    , detail = Remote.NotAsked
    , target = Nothing
    , form = Form.init Spec.stage
    , writing = False
    , failure = Nothing
    , keys = Api.initKeys (nonce ++ "-detail")
    }


{-| Open the drawer on an application; with a target it starts with what that stage needs.
-}
open : Context -> String -> Application -> Maybe { stage : String, position : Int } -> Model -> ( Model, Cmd Msg )
open context opener application target model =
    let
        ( drawer, cmd ) =
            Drawer.open opener
                (case target of
                    Just t ->
                        Drawer.setInitialFocus (firstField t.stage) model.drawer

                    Nothing ->
                        Drawer.setInitialFocus [] model.drawer
                )
    in
    ( { model
        | drawer = drawer
        , title = Data.name application
        , id = application.id
        , detail = Remote.Loading
        , target = target
        , form = Spec.fillStage (target |> Maybe.map .stage |> Maybe.withDefault "") application
        , failure = Nothing
        , writing = False
      }
    , Cmd.batch [ Cmd.map DrawerMsg cmd, load context application.id ]
    )


firstField : String -> List String
firstField stage =
    case stage of
        "applied" ->
            [ Form.domId Spec.stageFields.dateOfBirth ]

        "offered" ->
            [ Form.domId Spec.stageFields.score ]

        "interview" ->
            [ Form.domId Spec.stageFields.interviewAt ]

        _ ->
            []


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/applications/" ++ String.fromInt id) Data.detailDecoder (Got id)


moving : Model -> Bool
moving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


effectOf : Api.Failure -> Effect
effectOf failure =
    if failure.status == 401 then
        Unauthorized

    else
        NoEffect


{-| The Bool is true when a write changed the application: the board reads itself again.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, ( Effect, Bool ) )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        quiet next cmd =
            ( next, cmd, ( NoEffect, False ) )

        write next method path body =
            let
                ( key, keys ) =
                    Api.takeKey next.keys
            in
            quiet { next | keys = keys, writing = True, failure = Nothing }
                (Api.request
                    { language = Context.language context.settings
                    , method = method
                    , path = "/api/applications/" ++ String.fromInt model.id ++ path
                    , key = key
                    , body = Just body
                    , decoder = Data.detailDecoder
                    , toMsg = Written
                    }
                )
    in
    case msg of
        Got id result ->
            if id /= model.id then
                quiet model Cmd.none

            else
                let
                    ( detail, effect ) =
                        Ui.settle model.detail result
                in
                ( { model | detail = detail }
                  -- the fields of the stage are drawn first now, after the drawer took the focus
                , case ( Remote.toMaybe model.detail, model.target |> Maybe.andThen (.stage >> firstField >> List.head) ) of
                    ( Nothing, Just field ) ->
                        Klar.focus field Focused

                    _ ->
                        Cmd.none
                , ( effect, False )
                )

        Focused ->
            quiet model Cmd.none

        Retry ->
            quiet { model | detail = Remote.refresh model.detail } (load context model.id)

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            quiet { model | drawer = drawer } (Cmd.map DrawerMsg cmd)

        Close ->
            if moving model then
                quiet model Cmd.none

            else
                let
                    ( drawer, cmd ) =
                        Drawer.close model.drawer
                in
                quiet { model | drawer = drawer } (Cmd.map DrawerMsg cmd)

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update Spec.stage inner model.form
            in
            quiet { model | form = form } (Cmd.map FormMsg cmd)

        Move ->
            case ( model.target, Remote.toMaybe model.detail ) of
                ( Just target, Just detail ) ->
                    let
                        attempt =
                            Form.submit locale Spec.stage model.form

                        ( key, keys ) =
                            Api.takeKey model.keys

                        send r =
                            Api.request
                                { language = Context.language context.settings
                                , method = "POST"
                                , path = "/api/applications/" ++ String.fromInt model.id ++ "/move"
                                , key = key
                                , body = Just (Spec.encodeStage { version = detail.application.version, stage = target.stage, position = target.position } (Just r.values))
                                , decoder = Data.detailDecoder
                                , toMsg = Moved r.ticket
                                }
                    in
                    if moving model then
                        quiet model Cmd.none

                    else
                        quiet { model | form = attempt.state, keys = keys, failure = Nothing }
                            (Cmd.batch [ Cmd.map FormMsg attempt.cmd, attempt.request |> Maybe.map send |> Maybe.withDefault Cmd.none ])

                _ ->
                    quiet model Cmd.none

        Moved ticket result ->
            let
                ( form, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.submissionError) Spec.stage model.form

                settled =
                    { model | form = form, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok detail ->
                    let
                        ( drawer, closeCmd ) =
                            Drawer.close model.drawer
                    in
                    ( { settled | detail = Remote.Loaded detail, drawer = drawer, target = Nothing }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closeCmd ]
                    , ( Ui.Notice (Data.name detail.application) (Copy.stageName locale detail.application.stage), True )
                    )

                Err failure ->
                    ( settled
                    , Cmd.batch
                        [ Cmd.map FormMsg cmd
                        , if failure.code == "conflict" then
                            load context model.id

                          else
                            Cmd.none
                        ]
                    , ( effectOf failure, failure.code == "conflict" )
                    )

        SetDocument kind received ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    write model
                        "PUT"
                        "/documents"
                        (Encode.object
                            [ ( "version", Encode.int detail.application.version )
                            , ( "documents"
                              , Encode.list identity
                                    [ Encode.object
                                        [ ( "kind", Encode.string kind )
                                        , ( "receivedOn"
                                          , case ( received, Settings.today context.settings ) of
                                                ( True, Just today ) ->
                                                    Encode.string (Date.toIso today)

                                                _ ->
                                                    Encode.null
                                          )
                                        ]
                                    ]
                              )
                            ]
                        )

                Nothing ->
                    quiet model Cmd.none

        Lapse ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    write model "POST" "/lapse" (Encode.object [ ( "version", Encode.int detail.application.version ) ])

                Nothing ->
                    quiet model Cmd.none

        Written result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, writing = False }
            in
            case result of
                Ok detail ->
                    ( { settled | detail = Remote.Loaded detail }, Cmd.none, ( NoEffect, True ) )

                Err failure ->
                    ( { settled | failure = Just (Remote.detail locale (Api.toProblem failure) |> Maybe.withDefault (Remote.title locale (Api.toProblem failure))) }
                    , load context model.id
                    , ( effectOf failure, False )
                    )



-- VIEW


overlay : Context -> Model -> Overlay Msg
overlay context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Drawer.view DrawerMsg
        [ Drawer.onRequestClose Close, Drawer.busy (moving model), Drawer.settings settings ]
        model.drawer
        model.title
        (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.id "application-load", RemoteView.settings settings ]
            model.detail
            (\detail ->
                [ Layout.stack [ Layout.gap 5 ]
                    [ case model.failure of
                        Just message ->
                            Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] message

                        Nothing ->
                            Html.text ""
                    , case model.target of
                        Just target ->
                            viewMove context model detail target.stage

                        Nothing ->
                            Html.text ""
                    , facts context detail.application
                    , actions context model detail.application
                    , if model.target |> Maybe.map (\t -> t.stage == "reviewing") |> Maybe.withDefault False then
                        Html.text ""

                      else
                        documents context model detail
                    , Text.headingAt 3 (text locale "Historikk" "History")
                    , Timeline.view [ Timeline.settings settings, Timeline.compact, Timeline.ungrouped, Timeline.ariaLabel (text locale "Historikk" "History") ]
                        (List.map (event locale) detail.events)
                    ]
                ]
            )
        )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


viewMove : Context -> Model -> Detail -> String -> Html Msg
viewMove context model detail stage =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg Spec.stage model.form

        f =
            Spec.stageFields

        label =
            text locale "Flytt til " "Move to " ++ Copy.stageName locale stage
    in
    Layout.stack [ Layout.gap 3 ]
        [ if stage == "reviewing" then
            documents context model detail

          else
            Text.paragraph (text locale "Steget trenger dette før søknaden kan flyttes dit." "The stage needs this before the application can move there.")
        , FormLayout.view
            [ FormLayout.id "stage-form", FormLayout.onSubmit Move, FormLayout.saving (moving model), FormLayout.settings settings ]
            [ Form.summary bound
            , Form.datePicker bound f.dateOfBirth [ DatePicker.settings settings ]
            , Form.textInput bound f.guardianName [ TextInput.settings settings ]
            , Form.textInput bound f.guardianEmail [ TextInput.settings settings ]
            , Form.textInput bound f.guardianPhone [ TextInput.settings settings ]
            , Form.dateTimePicker bound f.interviewAt [ DateTimePicker.settings settings ]
            , Form.numberInput bound f.score [ NumberInput.settings settings ]
            , Form.textArea bound f.decisionNote [ TextArea.settings settings ]
            , Form.datePicker bound f.offerExpires [ DatePicker.hint (text locale "Tom: 14 dager fra i dag." "Leave empty for 14 days from today."), DatePicker.settings settings ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Move, FormLayout.settings settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.id "stage-cancel", Button.onClick Close, Button.settings settings ] (text locale "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.id "stage-move", Button.loading (moving model), Button.disabled model.writing, Button.settings settings ] label
                ]
            ]
        ]


facts : Context -> Application -> Html Msg
facts context a =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        contact =
            [ a.guardianName, a.guardianEmail, a.guardianPhone ] |> List.filter ((/=) "") |> String.join ", "
    in
    DescriptionList.view [ DescriptionList.labelBeside, DescriptionList.settings settings ]
        [ DescriptionList.html (text locale "Steg" "Stage") (Badge.view [ Badge.settings settings ] (Copy.stageName locale a.stage))
        , DescriptionList.text (text locale "Søknad" "Application") a.number
        , DescriptionList.text (text locale "Trinn" "Year level") (String.fromInt a.yearLevel)
        , DescriptionList.maybe (text locale "Fødselsdato" "Date of birth") (Maybe.map (Ui.date settings) a.dateOfBirth)
        , DescriptionList.text (text locale "Nåværende skole" "Current school") a.currentSchool
        , DescriptionList.text (text locale "Kom fra" "Came from") (Copy.sourceName locale a.source)
        , DescriptionList.text (text locale "Søsken på skolen" "Sibling at the school") a.sibling
        , DescriptionList.text (text locale "Foresatt" "Guardian") contact
        , DescriptionList.maybe (text locale "Intervju" "Interview") (Maybe.map (interviewText locale) a.interviewAt)
        , DescriptionList.maybe (text locale "Poengsum" "Score") (Maybe.map String.fromInt a.score)
        , DescriptionList.text (text locale "Begrunnelse" "Reason for the offer") a.decisionNote
        , DescriptionList.maybe (text locale "Svarfrist" "Answer by") (Maybe.map (Ui.date settings) a.offerExpiresOn)
        ]


interviewText : Locale -> String -> String
interviewText locale iso =
    case DateTimePicker.fromIso iso of
        Just at ->
            Format.date locale at.date ++ " " ++ Timetable.clock (at.time.hour * 60 + at.time.minute)

        Nothing ->
            iso


actions : Context -> Model -> Application -> Html Msg
actions context model a =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.row [ Layout.gap 2, Layout.wrap ]
        ((case a.studentId of
            Just id ->
                [ Button.view [ Button.id "application-student", Button.href (Link.internal (Route.href (Route.StudentDetail id))), Button.settings settings ] (text locale "Åpne eleven" "Open the student") ]

            Nothing ->
                if Context.can context "admissions.write" then
                    [ Button.view [ Button.id "application-edit", Button.href (Link.internal (Route.href (Route.ApplicationEdit a.id))), Button.settings settings ] (text locale "Rediger søknaden" "Edit application") ]

                else
                    []
         )
            ++ (if a.lapsed && Context.can context "admissions.decide" then
                    [ Button.view [ Button.danger, Button.id "application-lapse", Button.onClick Lapse, Button.loading model.writing, Button.settings settings ] (text locale "Trekk tilbudet" "Withdraw offer") ]

                else
                    []
               )
        )


documents : Context -> Model -> Detail -> Html Msg
documents context model detail =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        -- the server takes no document back once the application is reviewed
        fixed received =
            received && not (List.member detail.application.stage [ "inquiry", "applied", "declined", "withdrawn" ])

        one d =
            Checkbox.view
                ([ Checkbox.id ("document-" ++ d.kind)
                 , Checkbox.label (Copy.documentName locale d.kind)
                 , Checkbox.checked (d.receivedOn /= Nothing)
                 , Checkbox.onCheck (SetDocument d.kind)
                 , Checkbox.disabled (model.writing || fixed (d.receivedOn /= Nothing) || detail.application.stage == "enrolled")
                 ]
                    ++ (case d.receivedOn of
                            Just day ->
                                [ Checkbox.hint (text locale "Mottatt " "Received " ++ Ui.date settings day) ]

                            Nothing ->
                                []
                       )
                )
    in
    Layout.stack [ Layout.gap 2 ]
        (Text.headingAt 3 (text locale "Dokumenter" "Documents")
            :: Text.muted (String.fromInt detail.application.documents ++ text locale " av " " of " ++ String.fromInt (List.length detail.documents) ++ text locale " mottatt" " received")
            :: List.map one detail.documents
        )


event : Locale -> Data.Event -> Timeline.Event Msg
event locale e =
    let
        title =
            if e.from == "" then
                text locale "Søknaden ble registrert" "Application added"

            else
                Copy.stageName locale e.from ++ " → " ++ Copy.stageName locale e.to
    in
    Timeline.event ("application-event-" ++ String.fromInt e.id) (Time.millisToPosix e.at) title
        |> Timeline.withAuthor e.actor
        |> (if e.note == "" then
                identity

            else
                Timeline.withDescription e.note
           )
