module Page.Roster exposing (Model, Msg, init, isDirty, update, view)

{-| Screen 11, the roster editor of one section: a `Transfer` between the students who could be added and
the students in the section, "Add group…", Check (the server's verdict per added student, with a reason
field where an administrator may override), Apply. Leaving with unapplied moves asks (the guard in Main).
-}

import Api
import Api.Sections exposing (Candidate, Roster, RosterRow, Section)
import Context exposing (Context)
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Transfer as Transfer
import Plural
import Route
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , section : Remote Section
    , roster : Remote Roster
    , candidates : Remote (List Candidate)
    , ready : Bool
    , original : List Int
    , transfer : Transfer.State Int
    , group : Select.State Int
    , verdicts : Maybe (List Candidate)
    , reasons : Dict Int String
    , fieldErrors : Dict String String
    , table : Table.State Int
    , busy : Bool
    , failure : Maybe String
    , stale : Bool
    , keys : Api.Keys
    }


type Msg
    = GotSection (Result Api.Failure Section)
    | GotRoster (Result Api.Failure Roster)
    | GotCandidates (Result Api.Failure (List Candidate))
    | TransferMsg (Transfer.Msg Int)
    | GroupMsg (Select.Msg Int)
    | TableMsg Table.Msg
    | Reason Int String
    | Check
    | Checked (Result Api.Failure (List Candidate))
    | Apply
    | Applied (Result Api.Failure Roster)
    | Reload


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , section = Remote.Loading
      , roster = Remote.Loading
      , candidates = Remote.Loading
      , ready = False
      , original = []
      , transfer = Transfer.init "roster-transfer"
      , group = Select.init "roster-group"
      , verdicts = Nothing
      , reasons = Dict.empty
      , fieldErrors = Dict.empty
      , table = Table.init "roster-verdicts"
      , busy = False
      , failure = Nothing
      , stale = False
      , keys = Api.initKeys nonce
      }
    , load context id
    )


load : Context -> Int -> Cmd Msg
load context id =
    let
        path =
            "/api/sections/" ++ String.fromInt id
    in
    Cmd.batch
        [ Ui.get context.settings path Api.Sections.sectionDecoder GotSection
        , Ui.get context.settings (path ++ "/roster") Api.Sections.rosterDecoder GotRoster
        , Ui.get context.settings (path ++ "/eligible") Api.Sections.candidatesDecoder GotCandidates
        ]


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


{-| Unapplied moves: the chosen set differs from what the section holds.
-}
isDirty : Model -> Bool
isDirty model =
    model.ready && List.sort (Transfer.values model.transfer) /= List.sort model.original


chosen : Model -> List Int
chosen model =
    Transfer.values model.transfer


toAdd : Model -> List Int
toAdd model =
    List.filter (\i -> not (List.member i model.original)) (chosen model)


toRemove : Model -> List Int
toRemove model =
    List.filter (\i -> not (List.member i (chosen model))) model.original


{-| A student who needs an override reason that the person may give.
-}
needsReason : Context -> Candidate -> Bool
needsReason context c =
    c.outcome == "blocked" && c.overridable && Context.can context "enrolment.override"


reasonOf : Model -> Int -> String
reasonOf model id =
    Dict.get id model.reasons |> Maybe.withDefault "" |> String.trim


{-| The name of a student of either list, with the student number when another student has the same name.
-}
nameOf : Model -> Int -> String -> String
nameOf model id name =
    let
        people =
            (model.candidates |> Remote.withDefault [] |> List.map (\c -> ( c.studentId, ( c.name, c.number ) )))
                ++ (model.roster |> Remote.toMaybe |> Maybe.map (\r -> r.enrolled ++ r.waiting) |> Maybe.withDefault [] |> List.map (\r -> ( r.studentId, ( r.name, r.number ) )))
                |> Dict.fromList
    in
    if Dict.values people |> List.filter (\( other, _ ) -> other == name) |> List.length |> (<) 1 then
        case Dict.get id people of
            Just ( _, number ) ->
                name ++ " (" ++ number ++ ")"

            Nothing ->
                name

    else
        name


{-| Once the three loads are in, the transfer holds the students of the section (and those who wait).
-}
settleReady : Model -> Model
settleReady model =
    case ( model.ready, ( model.roster, model.candidates ) ) of
        ( False, ( Remote.Loaded roster, Remote.Loaded _ ) ) ->
            let
                inside =
                    List.map .studentId (roster.enrolled ++ roster.waiting)
            in
            { model | ready = True, original = inside, transfer = Transfer.setValues Ids.int inside model.transfer }

        _ ->
            model


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotSection result ->
            let
                ( section, effect ) =
                    Ui.settle model.section result
            in
            ( { model | section = section }, Cmd.none, effect )

        GotRoster result ->
            let
                ( roster, effect ) =
                    Ui.settle model.roster result
            in
            ( settleReady { model | roster = roster }, Cmd.none, effect )

        GotCandidates result ->
            let
                ( candidates, effect ) =
                    Ui.settle model.candidates result
            in
            ( settleReady { model | candidates = candidates }, Cmd.none, effect )

        Reload ->
            ( { model
                | section = Remote.refresh model.section
                , roster = Remote.refresh model.roster
                , candidates = Remote.refresh model.candidates
                , ready = False
                , verdicts = Nothing
                , failure = Nothing
                , stale = False
                , fieldErrors = Dict.empty
              }
            , load context model.id
            , NoEffect
            )

        TransferMsg inner ->
            let
                ( transfer, cmd ) =
                    Transfer.update inner model.transfer

                changed =
                    Transfer.values transfer /= Transfer.values model.transfer
            in
            ( { model
                | transfer = transfer
                , verdicts =
                    if changed then
                        Nothing

                    else
                        model.verdicts
                , failure =
                    if changed then
                        Nothing

                    else
                        model.failure
              }
            , Cmd.map TransferMsg cmd
            , NoEffect
            )

        GroupMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.group
            in
            case Select.value select of
                Just groupId ->
                    let
                        added =
                            model.candidates
                                |> Remote.toMaybe
                                |> Maybe.withDefault []
                                |> List.filter (\c -> c.groupId == groupId && not (blockedFor context c))
                                |> List.map .studentId

                        values =
                            chosen model ++ List.filter (\i -> not (List.member i (chosen model))) added
                    in
                    ( { model | group = Select.clear select, transfer = Transfer.setValues Ids.int values model.transfer, verdicts = Nothing }
                    , Cmd.map GroupMsg cmd
                    , NoEffect
                    )

                Nothing ->
                    ( { model | group = select }, Cmd.map GroupMsg cmd, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        Reason id text ->
            ( { model | reasons = Dict.insert id text model.reasons, fieldErrors = Dict.remove ("add." ++ String.fromInt id) model.fieldErrors }, Cmd.none, NoEffect )

        Check ->
            if model.busy || not (isDirty model) then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( key, keys ) =
                        Api.takeKey model.keys
                in
                ( { model | busy = True, keys = keys, failure = Nothing, fieldErrors = Dict.empty }
                , post context key model "/roster/check" Checked
                , NoEffect
                )

        Checked result ->
            case result of
                Ok verdicts ->
                    ( { model | busy = False, verdicts = Just verdicts, keys = Api.settleKey result model.keys }, Cmd.none, NoEffect )

                Err failure ->
                    failed context failure { model | busy = False, keys = Api.settleKey result model.keys }

        Apply ->
            case ( model.busy || model.verdicts == Nothing || not (isDirty model), model.roster ) of
                ( False, Remote.Loaded _ ) ->
                    let
                        ( key, keys ) =
                            Api.takeKey model.keys
                    in
                    ( { model | busy = True, keys = keys, failure = Nothing, fieldErrors = Dict.empty }
                    , put context key model
                    , NoEffect
                    )

                _ ->
                    ( model, Cmd.none, NoEffect )

        Applied result ->
            case result of
                Ok _ ->
                    ( { model | busy = False, original = chosen model, verdicts = Nothing, keys = Api.settleKey result model.keys }
                    , Cmd.none
                    , GoToAnnounce (Route.href (Route.SectionDetail model.id)) (say "Elevlisten er lagret" "Roster saved" (Settings.locale context.settings)) (Plural.count (Settings.locale context.settings) (List.length (chosen model)) { nb = ( "elev på listen", "elever på listen" ), en = ( "student on the roster", "students on the roster" ) })
                    )

                Err failure ->
                    failed context failure { model | busy = False, keys = Api.settleKey result model.keys }


blockedFor : Context -> Candidate -> Bool
blockedFor context c =
    c.outcome == "blocked" && not (c.overridable && Context.can context "enrolment.override")


failed : Context -> Api.Failure -> Model -> ( Model, Cmd Msg, Effect )
failed context failure model =
    ( { model
        | failure =
            if failure.status == 422 && not (Dict.isEmpty failure.fields) then
                Nothing

            else
                Just (Api.reason (Settings.locale context.settings) failure)
        , stale = failure.status == 409 && failure.code == "conflict"
        , fieldErrors = failure.fields
      }
    , Cmd.none
    , if failure.status == 401 then
        Unauthorized

      else
        NoEffect
    )


body : Model -> List ( String, Encode.Value )
body model =
    [ ( "add", Encode.list Encode.int (toAdd model) )
    , ( "remove", Encode.list Encode.int (toRemove model) )
    ]


post : Context -> String -> Model -> String -> (Result Api.Failure (List Candidate) -> Msg) -> Cmd Msg
post context key model suffix toMsg =
    Api.request
        { language = Context.language context.settings
        , method = "POST"
        , path = "/api/sections/" ++ String.fromInt model.id ++ suffix
        , key = key
        , body = Just (Encode.object (body model))
        , decoder = Api.Sections.candidatesDecoder
        , toMsg = toMsg
        }


put : Context -> String -> Model -> Cmd Msg
put context key model =
    let
        version =
            model.roster |> Remote.toMaybe |> Maybe.map .version |> Maybe.withDefault 0

        overrides =
            toAdd model
                |> List.filter (\i -> reasonOf model i /= "")
                |> List.map (\i -> ( String.fromInt i, Encode.string (reasonOf model i) ))
    in
    Api.request
        { language = Context.language context.settings
        , method = "PUT"
        , path = "/api/sections/" ++ String.fromInt model.id ++ "/roster"
        , key = key
        , body = Just (Encode.object (( "version", Encode.int version ) :: body model ++ [ ( "overrides", Encode.object overrides ) ]))
        , decoder = Api.Sections.rosterDecoder
        , toMsg = Applied
        }



-- VIEW


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        loaded =
            Remote.toMaybe model.section
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.pageHeader
            { title = say "Elevliste" "Roster editor" locale
            , subtitle = loaded |> Maybe.map (\s -> s.name ++ " · " ++ s.term) |> Maybe.withDefault ""
            , back = Just ( Route.href (Route.SectionDetail model.id), loaded |> Maybe.map .name |> Maybe.withDefault (say "Undervisningsgruppe" "Section" locale) )
            , actions = []
            , badges = []
            }
            :: RemoteView.view [ RemoteView.onRetry Reload, RemoteView.id "roster-editor", RemoteView.settings settings ]
                (Remote.map2 (\_ _ -> ()) model.roster model.candidates)
                (\_ -> editor context model)
        )


editor : Context -> Model -> List (Html Msg)
editor context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        candidates =
            model.candidates |> Remote.toMaybe |> Maybe.withDefault []

        roster =
            model.roster |> Remote.toMaybe

        open =
            roster |> Maybe.map .acceptsChanges |> Maybe.withDefault False

        inside =
            case roster of
                Just r ->
                    List.map (\row -> ( row.studentId, insideOption locale (nameOf model row.studentId row.name) row )) (r.enrolled ++ r.waiting)

                Nothing ->
                    []

        options =
            List.map (\c -> ( c.studentId, candidateOption context (nameOf model c.studentId c.name) c )) candidates ++ inside

        groups =
            candidates
                |> List.filter (\c -> c.groupId > 0)
                |> List.foldl (\c acc -> Dict.insert c.groupId c.group acc) Dict.empty
                |> Dict.toList

        changed =
            isDirty model

        verdictsReady =
            case model.verdicts of
                Just verdicts ->
                    changed && List.all (\v -> v.outcome /= "blocked" || (needsReason context v && reasonOf model v.studentId /= "")) verdicts

                Nothing ->
                    changed && List.isEmpty (toAdd model)
    in
    [ if open then
        Html.text ""

      else
        Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ]
            (say "Terminen eller gruppen tar ikke imot endringer." "The term or the section takes no changes." locale)
    , case model.failure of
        Just message ->
            Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] message

        Nothing ->
            Html.text ""
    , if model.stale then
        Ui.loadAgain settings { name = "roster", onLoad = Reload }

      else
        Html.text ""
    , Card.view [ Card.title (say "Elever" "Students" locale), Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Select.view GroupMsg
                [ Select.label (say "Legg til klasse …" "Add group…" locale)
                , Select.options (List.map (\( id, name ) -> Select.option id name) groups)
                , Select.placeholder (say "Velg en klasse" "Choose a group" locale)
                , Select.disabled (not open)
                , Select.settings settings
                ]
                model.group
            , Transfer.view TransferMsg
                [ Transfer.label (say "Elever i gruppen" "Students in the section" locale)
                , Transfer.options Ids.int (List.map (\( _, o ) -> o) options)
                , Transfer.titles { available = say "Aktuelle elever" "Eligible students" locale, chosen = say "I gruppen" "In the section" locale }
                , Transfer.readOnly (not open)
                , Transfer.visibleRows 10
                , Transfer.settings settings
                ]
                model.transfer
            ]
        ]
    , Layout.row [ Layout.gap 2 ]
        [ Button.view
            [ Button.secondary
            , Button.id "roster-check"
            , Button.loading model.busy
            , Button.onClick Check
            , Button.ariaDisabled (not changed)
            , Button.settings settings
            ]
            (say "Kontroller" "Check" locale)
        , Button.view
            [ Button.primary
            , Button.id "roster-apply"
            , Button.onClick Apply
            , Button.ariaDisabled (not verdictsReady)
            , Button.title
                (if verdictsReady then
                    ""

                 else
                    say "Kontroller endringene først." "Check the changes first." locale
                )
            , Button.settings settings
            ]
            (say "Bruk endringene" "Apply" locale)
        ]
    , verdictTable context model
    ]


insideOption : Locale -> String -> RosterRow -> Select.Option Int
insideOption locale name row =
    Select.option row.studentId name
        |> Select.withDescription
            (case row.position of
                Just n ->
                    row.group ++ " · " ++ say "venter" "waiting" locale ++ " " ++ String.fromInt n

                Nothing ->
                    row.group
            )


candidateOption : Context -> String -> Candidate -> Select.Option Int
candidateOption context name c =
    let
        locale =
            Settings.locale context.settings

        base =
            Select.option c.studentId name

        carries =
            String.fromInt c.load ++ " " ++ say "grupper" "sections" locale
    in
    if blockedFor context c then
        base |> Select.withDescription (String.join " " c.messages) |> Select.disabledOption

    else if c.outcome == "blocked" then
        base |> Select.withDescription (c.group ++ " · " ++ carries ++ " · " ++ String.join " " c.messages)

    else
        base |> Select.withDescription (c.group ++ " · " ++ carries)


verdictTable : Context -> Model -> Html Msg
verdictTable context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        removed =
            toRemove model
    in
    case model.verdicts of
        Nothing ->
            Html.text ""

        Just verdicts ->
            Card.view [ Card.title (say "Kontroll" "Check" locale), Card.headingLevel 2 ]
                [ Layout.stack [ Layout.gap 2 ]
                    [ Table.view TableMsg
                        [ Table.ariaLabel (say "Resultat av kontrollen" "Check result" locale)
                        , Table.settings settings
                        , Table.columns (verdictColumns context model)
                        , Table.rowId Ids.int .studentId
                        , Table.remote (Remote.Loaded verdicts)
                        ]
                        model.table
                    , if List.isEmpty removed then
                        Html.text ""

                      else
                        Html.text (say "Tas ut: " "Removed: " locale ++ String.fromInt (List.length removed))
                    ]
                ]


verdictText : Locale -> Candidate -> String
verdictText locale c =
    case c.outcome of
        "enrol" ->
            say "Meldes på" "Enrol" locale

        "wait" ->
            say "Venteliste, plass " "Wait at " locale ++ String.fromInt (Maybe.withDefault 0 c.position)

        _ ->
            say "Blokkert: " "Blocked: " locale ++ String.join " " c.messages


verdictColumns : Context -> Model -> List (Table.Column Candidate Msg)
verdictColumns context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.text (Table.columnId "name") (say "Navn" "Name" locale) (\c -> nameOf model c.studentId c.name) [ Table.minWidth 180 ]
    , Table.text (Table.columnId "verdict") (say "Resultat" "Result" locale) (verdictText locale) [ Table.minWidth 260, Table.unsortable ]
    , Table.text (Table.columnId "reason")
        (say "Grunn for overstyring" "Override reason" locale)
        (\c -> Dict.get c.studentId model.reasons |> Maybe.withDefault "")
        [ Table.minWidth 240
        , Table.unsortable
        , Table.cell
            (\c ->
                if needsReason context c then
                    TextInput.view
                        [ TextInput.id ("roster-reason-" ++ String.fromInt c.studentId)
                        , TextInput.label (say "Grunn for " "Reason for " locale ++ nameOf model c.studentId c.name)
                        , TextInput.labelHidden
                        , TextInput.value (Dict.get c.studentId model.reasons |> Maybe.withDefault "")
                        , TextInput.onInput (Reason c.studentId)
                        , TextInput.errorMaybe (Dict.get ("add." ++ String.fromInt c.studentId) model.fieldErrors)
                        , TextInput.settings context.settings
                        ]

                else
                    Html.text (Dict.get ("add." ++ String.fromInt c.studentId) model.fieldErrors |> Maybe.withDefault "")
            )
        ]
    ]
