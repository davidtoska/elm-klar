module Page.School exposing (Model, Msg, init, update, view)

{-| Screen 30, the school settings, in an accordion: the terms (dates change only while a term is
planned), the bell schedule (read only: changing it would invalidate the timetable), the grade bands,
the absence rules and the portal switch.
-}

import Api
import Api.Admin exposing (School, Term)
import Context exposing (Context)
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes
import Json.Encode as Encode
import Klar.Accordion as Accordion
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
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
    , problem : Maybe String
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure School)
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
    | SavedSchool (Result Api.Failure School)
    | SaveDates Term
    | SavedDates Int (Result Api.Failure ( Int, String, String ))


init : Context -> String -> ( Model, Cmd Msg )
init context nonce =
    ( { school = Remote.Loading
      , accordion = Accordion.init "school-accordion" |> Accordion.expand "terms" |> Accordion.expand "rules"
      , lock = ""
      , limit = ""
      , warn = ""
      , fromYear = ""
      , portal = False
      , bands = []
      , dates = Dict.empty
      , problem = Nothing
      , keys = Api.initKeys nonce
      }
    , load context
    )


load : Context -> Cmd Msg
load context =
    Ui.get context.settings "/api/school" Api.Admin.schoolDecoder Got


percent : Int -> String
percent bp =
    String.fromFloat (toFloat bp / 100)


{-| The drafts the form fields start from, taken from what the server has.
-}
draft : School -> Model -> Model
draft school model =
    { model
        | lock = String.fromInt school.registerLockDays
        , limit = percent school.absenceLimitBp
        , warn = percent school.absenceWarnBp
        , fromYear = String.fromInt school.absenceLimitFromYear
        , portal = school.portalShowsRunningAverage
        , bands = List.map (\b -> ( b.mark, percent b.minBp )) school.bands
        , dates = school.terms |> List.map (\t -> ( t.id, ( t.startsOn, t.endsOn ) )) |> Dict.fromList
    }


toBp : String -> Maybe Int
toBp typed =
    String.toFloat (String.replace "," "." (String.trim typed)) |> Maybe.map (\p -> round (p * 100))


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        send method path body toMsg decoder =
            let
                ( key, keys ) =
                    Api.takeKey model.keys
            in
            ( keys
            , Api.request
                { language = Context.language context.settings
                , method = method
                , path = path
                , key = key
                , body = Just body
                , decoder = decoder
                , toMsg = toMsg
                }
            )

        failed failure =
            ( { model | problem = Just failure.message, keys = Api.settleKey (Err failure) model.keys }
            , Cmd.none
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )
    in
    case msg of
        Got result ->
            let
                ( school, effect ) =
                    Ui.settle model.school result
            in
            ( case school of
                Remote.Loaded loaded ->
                    draft loaded { model | school = school }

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
            ( { model | lock = v }, Cmd.none, NoEffect )

        Limit v ->
            ( { model | limit = v }, Cmd.none, NoEffect )

        Warn v ->
            ( { model | warn = v }, Cmd.none, NoEffect )

        FromYear v ->
            ( { model | fromYear = v }, Cmd.none, NoEffect )

        Portal v ->
            ( { model | portal = v }, Cmd.none, NoEffect )

        Band mark v ->
            ( { model | bands = List.map (\( m, old ) -> ( m, mark_ m mark old v )) model.bands }, Cmd.none, NoEffect )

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

        SavedSchool (Ok school) ->
            ( draft school { model | school = Remote.Loaded school, problem = Nothing, keys = Api.settleKey (Ok school) model.keys }
            , Cmd.none
            , Notice (text locale "Innstillinger lagret" "Settings saved") ""
            )

        SavedSchool (Err failure) ->
            failed failure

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

        SavedDates _ (Ok _) ->
            ( { model | problem = Nothing, school = Remote.refresh model.school }
            , load context
            , Notice (text locale "Datoer lagret" "Dates saved") ""
            )

        SavedDates _ (Err failure) ->
            failed failure


mark_ : String -> String -> String -> String -> String
mark_ this wanted old new =
    if this == wanted then
        new

    else
        old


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
            { title = text locale "Skoleinnstillinger" "School settings"
            , subtitle = text locale "Terminer, timeplanens tider, karakterbånd og fraværsregler." "Terms, the bell schedule, grade bands and absence rules."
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
                    [ Accordion.section Ids.string "terms" (text locale "Terminer" "Terms") [ terms context model school ]
                    , Accordion.section Ids.string "periods" (text locale "Timeplanens tider" "Bell schedule") [ periods locale school ]
                    , Accordion.section Ids.string "bands" (text locale "Karakterbånd" "Grade bands") [ bands context model ]
                    , Accordion.section Ids.string "rules" (text locale "Fraværsregler og portal" "Absence rules and portal") [ rules context model ]
                    ]

            Remote.Failed _ ->
                Button.view [ Button.onClick Reload, Button.settings settings ] (text locale "Prøv igjen" "Try again")

            _ ->
                Text.secondary (text locale "Laster …" "Loading …")
        , Button.view [ Button.primary, Button.id "school-save", Button.onClick SaveSchool, Button.settings settings ]
            (text locale "Lagre innstillinger" "Save settings")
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
                , Badge.view [ Badge.tone (Ui.statusTone term.status), Badge.settings settings ] (statusName locale term.status)
                , TextInput.view
                    [ TextInput.label (text locale "Starter" "Starts")
                    , TextInput.id ("term-start-" ++ String.fromInt term.id)
                    , TextInput.value start
                    , TextInput.onInput (Dates term.id True)
                    , TextInput.disabled (not planned)
                    , TextInput.settings settings
                    ]
                , TextInput.view
                    [ TextInput.label (text locale "Slutter" "Ends")
                    , TextInput.id ("term-end-" ++ String.fromInt term.id)
                    , TextInput.value end
                    , TextInput.onInput (Dates term.id False)
                    , TextInput.disabled (not planned)
                    , TextInput.settings settings
                    ]
                , if planned then
                    Button.view [ Button.secondary, Button.small, Button.id ("term-save-" ++ String.fromInt term.id), Button.onClick (SaveDates term), Button.settings settings ]
                        (text locale "Lagre datoer" "Save dates")

                  else
                    Html.text ""
                ]
    in
    Layout.stack [ Layout.gap 3 ]
        (Text.secondary (text locale "Datoene kan bare endres mens terminen er planlagt." "The dates can only change while a term is planned.")
            :: List.map row school.terms
        )


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "planned" ->
            text locale "Planlagt" "Planned"

        "open" ->
            text locale "Åpen" "Open"

        "grading" ->
            text locale "Vurdering" "Grading"

        _ ->
            text locale "Avsluttet" "Closed"


periods : Locale -> School -> Html Msg
periods locale school =
    Layout.stack [ Layout.gap 2 ]
        [ Text.secondary (text locale "Bare lesing: å endre tidene ville ugyldiggjort timeplanen." "Read only: changing the times would invalidate the timetable.")
        , Html.table [ Html.Attributes.id "periods-table" ]
            (Html.tr []
                [ Html.th [] [ Html.text (text locale "Time" "Period") ]
                , Html.th [] [ Html.text (text locale "Fra" "From") ]
                , Html.th [] [ Html.text (text locale "Til" "To") ]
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
        (Text.secondary (text locale "Laveste prosent for hver karakter. Endringer flytter karakterer i vurderingsboken." "The lowest percent for each mark. A change moves marks in the gradebook.")
            :: List.map
                (\( mark, value ) ->
                    TextInput.view
                        [ TextInput.label (text locale "Karakter " "Mark " ++ mark)
                        , TextInput.id ("band-" ++ mark)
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

        field id label value toMsg suffix =
            TextInput.view
                ([ TextInput.label label, TextInput.id id, TextInput.value value, TextInput.onInput toMsg, TextInput.settings settings ]
                    ++ (if suffix == "" then
                            []

                        else
                            [ TextInput.suffixText suffix ]
                       )
                )
    in
    Layout.stack [ Layout.gap 3 ]
        [ field "rule-limit" (text locale "Fraværsgrense" "Absence limit") model.limit Limit "%"
        , field "rule-warn" (text locale "Varselnivå" "Warning level") model.warn Warn "%"
        , field "rule-year" (text locale "Grensen gjelder fra årstrinn" "The limit applies from year") model.fromYear FromYear ""
        , field "rule-lock" (text locale "Dager før fraværslisten låses" "Days before a register locks") model.lock Lock ""
        , Switch.view
            [ Switch.label (text locale "Foresattportalen viser løpende snitt" "The portal shows the running average")
            , Switch.id "rule-portal"
            , Switch.checked model.portal
            , Switch.onCheck Portal
            , Switch.settings settings
            ]
        ]
