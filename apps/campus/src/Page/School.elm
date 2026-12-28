module Page.School exposing (Model, Msg, init, isDirty, overlays, update, view)

{-| Screen 30, the school settings, in an accordion: the terms (dates change only while a term is
planned), the bell schedule (read only: changing it would invalidate the timetable), the grade bands,
the absence rules and the portal switch.
-}

import Api
import Api.Admin exposing (School, Term)
import Context exposing (Context)
import Copy as Common
import Copy.School as Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Accordion as Accordion
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.StateMachine as Machine
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route
import Timetable
import Ui exposing (Effect(..))


type alias Model =
    { school : Remote School
    , accordion : Accordion.State String
    , lock : String
    , limit : String
    , warn : String
    , fromYear : String
    , portal : Bool
    , bands : List ( String, String )
    , dates : Dict Int ( String, String )
    , confirm : ConfirmDialog.State
    , grading : Maybe Term
    , problem : Maybe String
    , fields : Dict String String
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem School)
    | Reload
    | AccordionMsg (Accordion.Msg String)
    | Lock String
    | Limit String
    | Warn String
    | FromYear String
    | Portal Bool
    | Band String String
    | Dates Int Bool String
    | SaveSchool
    | SavedSchool (KlarApi.Reply School)
    | SaveDates Term
    | SavedDates Int (KlarApi.Reply ( Int, String, String ))
    | Step Term String
    | StartGrading
    | KeepTerm
    | ConfirmMsg ConfirmDialog.Msg
    | Stepped Term String (KlarApi.Reply ())
    | Focused


init : Context -> String -> ( Model, Cmd Msg )
init context nonce =
    ( { school = Remote.Loading
      , accordion =
            -- several open at once: a refusal can have fields in more than one section
            Accordion.init "school-accordion" |> Accordion.setMultiple True |> Accordion.expand "rules"
      , lock = ""
      , limit = ""
      , warn = ""
      , fromYear = ""
      , portal = False
      , bands = []
      , dates = Dict.empty
      , confirm = ConfirmDialog.init "school-confirm"
      , grading = Nothing
      , problem = Nothing
      , fields = Dict.empty
      , keys = KlarApi.keys nonce
      }
    , load context
    )


load : Context -> Cmd Msg
load context =
    Ui.get context.settings "/api/school" Api.Admin.schoolDecoder Got


percent : Locale -> Int -> String
percent locale bp =
    Format.decimalUpTo locale 2 (toFloat bp / 100)


{-| The drafts the form fields start from, taken from what the server has.
-}
draft : Locale -> School -> Model -> Model
draft locale school model =
    { model
        | lock = String.fromInt school.registerLockDays
        , limit = percent locale school.absenceLimitBp
        , warn = percent locale school.absenceWarnBp
        , fromYear = String.fromInt school.absenceLimitFromYear
        , portal = school.portalShowsRunningAverage
        , bands = List.map (\b -> ( b.mark, percent locale b.minBp )) school.bands
        , dates = school.terms |> List.map (\t -> ( t.id, ( t.startsOn, t.endsOn ) )) |> Dict.fromList
    }


{-| What the server has now, with what the person has typed and not saved kept: the answer after saving a
term, and after somebody else changed the settings.
-}
adopt : Locale -> School -> Model -> Model
adopt locale school model =
    let
        fresh =
            draft locale school model
    in
    case Remote.toMaybe model.school of
        Just old ->
            let
                base =
                    draft locale old model

                keep get =
                    if get model == get base then
                        get fresh

                    else
                        get model
            in
            { model
                | lock = keep .lock
                , limit = keep .limit
                , warn = keep .warn
                , fromYear = keep .fromYear
                , portal =
                    if model.portal == base.portal then
                        fresh.portal

                    else
                        model.portal
                , bands = List.map2 (\( mark, typed ) ( _, ( old_, new ) ) -> ( mark, keepText typed old_ new )) model.bands (List.map2 (\( m, a ) ( _, b ) -> ( m, ( a, b ) )) base.bands fresh.bands)
                , dates =
                    Dict.map
                        (\id new ->
                            case ( Dict.get id model.dates, Dict.get id base.dates ) of
                                ( Just typed, Just before ) ->
                                    if typed == before then
                                        new

                                    else
                                        typed

                                _ ->
                                    new
                        )
                        fresh.dates
            }

        Nothing ->
            fresh


keepText : String -> String -> String -> String
keepText typed before new =
    if typed == before then
        new

    else
        typed


{-| Something is typed and not saved: the application's `LeaveGuard` asks when this is true.
-}
isDirty : Locale -> Model -> Bool
isDirty locale model =
    case Remote.toMaybe model.school of
        Just school ->
            draft locale school model /= model

        Nothing ->
            False


{-| The section and the input of a field the server refuses.
-}
placeOf : String -> ( String, String )
placeOf field =
    case field of
        "registerLockDays" ->
            ( "rules", "rule-lock" )

        "absenceLimitBp" ->
            ( "rules", "rule-limit" )

        "absenceWarnBp" ->
            ( "rules", "rule-warn" )

        "absenceLimitFromYear" ->
            ( "rules", "rule-year" )

        _ ->
            if String.startsWith "bands." field then
                ( "bands", "band-" ++ String.dropLeft 6 field )

            else
                ( "terms", "term-" ++ field )


toBp : String -> Maybe Int
toBp typed =
    String.toFloat (String.replace "," "." (String.trim typed)) |> Maybe.map (\p -> round (p * 100))


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        send method path body toMsg decoder =
            Api.write
                { language = Context.language context.settings
                , method = method
                , path = path
                , body = Just body
                , decoder = decoder
                , toMsg = toMsg
                }
                model.keys

        -- the refused fields say why themselves: their sections open and the first one gets the focus
        failed keys prefix failure =
            let
                fields =
                    KlarApi.fields failure |> Dict.toList |> List.map (\( name, message ) -> ( prefix ++ name, message )) |> Dict.fromList

                places =
                    Dict.keys fields |> List.map placeOf
            in
            ( { model
                | problem =
                    Just
                        (if isConflict failure then
                            Copy.changedByOther locale

                         else
                            Api.reason locale failure
                        )
                , fields = fields
                , accordion = List.foldl (Tuple.first >> Accordion.expand) model.accordion places
                , keys = keys
              }
            , if isConflict failure then
                -- the version on the page is old: without the new one every save would be refused
                load context

              else
                places |> List.head |> Maybe.map (\( _, id ) -> Klar.focus id Focused) |> Maybe.withDefault Cmd.none
            , Ui.ended (Err failure)
            )

        stepTo term status =
            let
                ( keys, cmd ) =
                    send "POST"
                        ("/api/terms/" ++ String.fromInt term.id ++ "/status")
                        (Encode.object [ ( "status", Encode.string status ), ( "version", Encode.int term.version ) ])
                        (Stepped term status)
                        (Decode.succeed ())
            in
            ( { model | keys = keys, problem = Nothing }, cmd, NoEffect )
    in
    case msg of
        Got result ->
            let
                ( school, effect ) =
                    Ui.settle model.school result
            in
            ( case school of
                Remote.Loaded loaded ->
                    let
                        next =
                            adopt locale loaded model
                    in
                    { next | school = school }

                _ ->
                    { model | school = school }
            , Cmd.none
            , effect
            )

        Reload ->
            ( { model | school = Remote.refresh model.school }, load context, NoEffect )

        AccordionMsg inner ->
            let
                ( accordion, cmd ) =
                    Accordion.update inner model.accordion
            in
            ( { model | accordion = accordion }, Cmd.map AccordionMsg cmd, NoEffect )

        Lock v ->
            ( corrected "registerLockDays" { model | lock = v }, Cmd.none, NoEffect )

        Limit v ->
            ( corrected "absenceLimitBp" { model | limit = v }, Cmd.none, NoEffect )

        Warn v ->
            ( corrected "absenceWarnBp" { model | warn = v }, Cmd.none, NoEffect )

        FromYear v ->
            ( corrected "absenceLimitFromYear" { model | fromYear = v }, Cmd.none, NoEffect )

        Portal v ->
            ( { model | portal = v }, Cmd.none, NoEffect )

        Band mark v ->
            ( corrected ("bands." ++ mark) { model | bands = List.map (\( m, old ) -> ( m, mark_ m mark old v )) model.bands }, Cmd.none, NoEffect )

        Dates id isStart v ->
            ( { model
                | dates =
                    Dict.update id
                        (Maybe.map
                            (\( s, e ) ->
                                if isStart then
                                    ( v, e )

                                else
                                    ( s, v )
                            )
                        )
                        model.dates
                , fields =
                    Dict.remove
                        (String.fromInt id
                            ++ (if isStart then
                                    ".startsOn"

                                else
                                    ".endsOn"
                               )
                        )
                        model.fields
              }
            , Cmd.none
            , NoEffect
            )

        SaveSchool ->
            case model.school of
                Remote.Loaded school ->
                    let
                        body =
                            Encode.object
                                [ ( "version", Encode.int school.version )
                                , ( "registerLockDays", Encode.int (Maybe.withDefault -1 (String.toInt model.lock)) )
                                , ( "absenceLimitBp", Encode.int (Maybe.withDefault -1 (toBp model.limit)) )
                                , ( "absenceWarnBp", Encode.int (Maybe.withDefault -1 (toBp model.warn)) )
                                , ( "absenceLimitFromYear", Encode.int (Maybe.withDefault -1 (String.toInt model.fromYear)) )
                                , ( "portalShowsRunningAverage", Encode.bool model.portal )
                                , ( "bands"
                                  , Encode.list
                                        (\( m, p ) -> Encode.object [ ( "mark", Encode.string m ), ( "minBp", Encode.int (Maybe.withDefault -1 (toBp p)) ) ])
                                        model.bands
                                  )
                                ]

                        ( keys, cmd ) =
                            send "PUT" "/api/school" body SavedSchool Api.Admin.schoolDecoder
                    in
                    ( { model | keys = keys, problem = Nothing }, cmd, NoEffect )

                _ ->
                    ( model, Cmd.none, NoEffect )

        SavedSchool reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok school ) ->
                    let
                        -- the dates of a term have their own save, so what is typed there stays
                        saved =
                            draft locale school model
                    in
                    ( { saved | dates = model.dates, school = Remote.Loaded school, problem = Nothing, fields = Dict.empty, keys = keys }
                    , Cmd.none
                    , Notice (Copy.settingsSaved locale) ""
                    )

                ( keys, Err failure ) ->
                    failed keys "" failure

        SaveDates term ->
            let
                ( start, end ) =
                    Dict.get term.id model.dates |> Maybe.withDefault ( term.startsOn, term.endsOn )

                body =
                    Encode.object [ ( "version", Encode.int term.version ), ( "startsOn", Encode.string start ), ( "endsOn", Encode.string end ) ]

                ( keys, cmd ) =
                    send "PUT" ("/api/terms/" ++ String.fromInt term.id ++ "/dates") body (SavedDates term.id) Api.Admin.termDatesDecoder
            in
            ( { model | keys = keys, problem = Nothing }, cmd, NoEffect )

        SavedDates id reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok _ ) ->
                    ( { model | problem = Nothing, fields = Dict.empty, school = Remote.refresh model.school, keys = keys }
                    , load context
                    , Notice (Copy.datesSaved locale) ""
                    )

                ( keys, Err failure ) ->
                    failed keys (String.fromInt id ++ ".") failure

        Step term event ->
            case event of
                "open" ->
                    stepTo term "open"

                "grading" ->
                    let
                        ( confirm, cmd ) =
                            ConfirmDialog.open (Machine.eventId (machineId term) event (machine locale term)) model.confirm
                    in
                    ( { model | confirm = confirm, grading = Just term }, Cmd.map ConfirmMsg cmd, NoEffect )

                _ ->
                    ( model, Cmd.none, GoTo (Route.href (Route.CloseTerm term.id)) )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, NoEffect )

        KeepTerm ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, NoEffect )

        StartGrading ->
            case model.grading of
                Just term ->
                    let
                        ( confirm, closed ) =
                            ConfirmDialog.close model.confirm

                        ( next, sent, effect ) =
                            stepTo term "grading"
                    in
                    ( { next | confirm = confirm }, Cmd.batch [ Cmd.map ConfirmMsg closed, sent ], effect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Stepped term status reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok () ) ->
                    ( { model | problem = Nothing, school = Remote.refresh model.school, keys = keys }
                    , Cmd.batch [ load context, Klar.focus (machineId term) Focused ]
                    , Notice (Copy.stepped locale status) term.name
                    )

                ( keys, Err failure ) ->
                    failed keys "" failure

        Focused ->
            ( model, Cmd.none, NoEffect )


isConflict : Remote.Problem -> Bool
isConflict failure =
    KlarApi.code failure == "conflict"


{-| The person is correcting a refused field: what was wrong with it no longer holds.
-}
corrected : String -> Model -> Model
corrected field model =
    { model | fields = Dict.remove field model.fields }


mark_ : String -> String -> String -> String -> String
mark_ this wanted old new =
    if this == wanted then
        new

    else
        old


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
            { title = Copy.title locale
            , subtitle = Copy.subtitle locale
            , back = Nothing
            , actions = []
            , badges = []
            }
        , case model.problem of
            Just message ->
                Alert.viewWith [ Alert.id "school-problem", Alert.tone Theme.Danger, Alert.settings settings ] [ Html.text message ]

            Nothing ->
                Html.text ""
        , case model.school of
            Remote.Loaded school ->
                Accordion.view AccordionMsg
                    [ Accordion.settings settings ]
                    model.accordion
                    [ Accordion.section Ids.string "terms" (Copy.sectionTerms locale) [ terms context model school ]
                    , Accordion.section Ids.string "periods" (Copy.sectionBell locale) [ periods locale school ]
                    , Accordion.section Ids.string "bands" (Copy.sectionBands locale) [ bands context model ]
                    , Accordion.section Ids.string "rules" (Copy.sectionRules locale) [ rules context model ]
                    ]

            Remote.Failed _ ->
                Button.view [ Button.onClick Reload, Button.settings settings ] (Common.retry locale)

            _ ->
                Text.secondary (Copy.loading locale)
        , Button.view [ Button.primary, Button.id "school-save", Button.onClick SaveSchool, Button.settings settings ]
            (Copy.saveSettings locale)
        ]


terms : Context -> Model -> School -> Html Msg
terms context model school =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        row term =
            let
                ( start, end ) =
                    Dict.get term.id model.dates |> Maybe.withDefault ( term.startsOn, term.endsOn )

                planned =
                    term.status == "planned"
            in
            Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignCenter ]
                [ Text.strong term.name
                , Badge.view [ Badge.tone (Ui.statusTone term.status), Badge.settings settings ] (Copy.statusName locale term.status)
                , TextInput.view
                    [ TextInput.label (Copy.termStarts locale)
                    , TextInput.id ("term-" ++ String.fromInt term.id ++ ".startsOn")
                    , TextInput.errorMaybe (Dict.get (String.fromInt term.id ++ ".startsOn") model.fields)
                    , TextInput.value start
                    , TextInput.onInput (Dates term.id True)
                    , TextInput.disabled (not planned)
                    , TextInput.settings settings
                    ]
                , TextInput.view
                    [ TextInput.label (Copy.termEnds locale)
                    , TextInput.id ("term-" ++ String.fromInt term.id ++ ".endsOn")
                    , TextInput.errorMaybe (Dict.get (String.fromInt term.id ++ ".endsOn") model.fields)
                    , TextInput.value end
                    , TextInput.onInput (Dates term.id False)
                    , TextInput.disabled (not planned)
                    , TextInput.settings settings
                    ]
                , if planned then
                    Button.view [ Button.secondary, Button.small, Button.id ("term-save-" ++ String.fromInt term.id), Button.onClick (SaveDates term), Button.settings settings ]
                        (Copy.saveDates locale)

                  else
                    Html.text ""
                ]
    in
    Layout.stack [ Layout.gap 3 ]
        (Text.secondary (Copy.datesCaption locale)
            :: List.concatMap (\term -> [ row term, stateMachine settings locale term ]) school.terms
        )


periods : Locale -> School -> Html Msg
periods locale school =
    Layout.stack [ Layout.gap 2 ]
        [ Text.secondary (Copy.bellCaption locale)
        , Html.table [ Html.Attributes.id "periods-table" ]
            (Html.tr []
                [ Html.th [] [ Html.text (Copy.bellPeriod locale) ]
                , Html.th [] [ Html.text (Copy.bellFrom locale) ]
                , Html.th [] [ Html.text (Copy.bellTo locale) ]
                ]
                :: List.map
                    (\( n, a, b ) ->
                        Html.tr []
                            [ Html.td [] [ Html.text (String.fromInt n) ]
                            , Html.td [] [ Html.text (Timetable.clock a) ]
                            , Html.td [] [ Html.text (Timetable.clock b) ]
                            ]
                    )
                    school.periods
            )
        ]


bands : Context -> Model -> Html Msg
bands context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 3 ]
        (Text.secondary (Copy.bandCaption locale)
            :: List.map
                (\( mark, value ) ->
                    TextInput.view
                        [ TextInput.label (Copy.bandLabel locale mark)
                        , TextInput.id ("band-" ++ mark)
                        , TextInput.errorMaybe (Dict.get ("bands." ++ mark) model.fields)
                        , TextInput.value value
                        , TextInput.suffixText "%"
                        , TextInput.onInput (Band mark)
                        , TextInput.settings settings
                        ]
                )
                model.bands
        )


rules : Context -> Model -> Html Msg
rules context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        field id name label value toMsg suffix =
            TextInput.view
                ([ TextInput.label label, TextInput.id id, TextInput.value value, TextInput.onInput toMsg, TextInput.errorMaybe (Dict.get name model.fields), TextInput.settings settings ]
                    ++ (if suffix == "" then
                            []

                        else
                            [ TextInput.suffixText suffix ]
                       )
                )
    in
    Layout.stack [ Layout.gap 3 ]
        [ field "rule-limit" "absenceLimitBp" (Copy.absenceLimit locale) model.limit Limit "%"
        , field "rule-warn" "absenceWarnBp" (Copy.absenceWarn locale) model.warn Warn "%"
        , field "rule-year" "absenceLimitFromYear" (Copy.fromYear locale) model.fromYear FromYear ""
        , field "rule-lock" "registerLockDays" (Copy.lockDays locale) model.lock Lock ""
        , Switch.view
            [ Switch.label (Copy.portalSwitch locale)
            , Switch.id "rule-portal"
            , Switch.checked model.portal
            , Switch.onCheck Portal
            , Switch.settings settings
            ]
        ]


{-| The status of a term as a machine with the one step that is allowed. Grading asks first, since there is
no way back, and waits for the first day of the term. The third step, to closed, is the close-term wizard:
its button goes there.
-}
stateMachine : Settings.Settings -> Locale -> Term -> Html Msg
stateMachine settings locale term =
    let
        started =
            Settings.today settings |> Maybe.map (\today -> Date.toIso today >= term.startsOn) |> Maybe.withDefault True
    in
    Machine.view
        ([ Machine.id (machineId term)
         , Machine.onTransition (Step term)
         , Machine.settings settings
         ]
            ++ (if started then
                    []

                else
                    [ Machine.notAllowed "grading" (Copy.notStarted locale (Ui.date settings term.startsOn)) ]
               )
        )
        (machine locale term)


machineId : Term -> String
machineId term =
    "term-status-" ++ String.fromInt term.id


machine : Locale -> Term -> Machine.Machine String String
machine locale term =
    { states =
        List.map (\st -> { id = st, label = Copy.statusName locale st, terminal = st == "closed" }) [ "planned", "open", "grading", "closed" ]
    , transitions =
        List.map (\( from, to, event ) -> { from = from, to = to, event = event, label = Copy.nextStep locale event })
            [ ( "planned", "open", "open" ), ( "open", "grading", "grading" ), ( "grading", "closed", "close" ) ]
    , current = term.status
    }


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (Copy.gradingConsequence locale)
        , ConfirmDialog.confirmLabel (Copy.nextStep locale "grading")
        , ConfirmDialog.cancelLabel (Copy.keepOpen locale)
        , ConfirmDialog.onConfirm StartGrading
        , ConfirmDialog.onCancel KeepTerm
        , ConfirmDialog.settings context.settings
        ]
        model.confirm
        (Copy.gradingQuestion locale (model.grading |> Maybe.map .name |> Maybe.withDefault ""))
    ]
