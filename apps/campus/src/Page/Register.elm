module Page.Register exposing (Model, Msg, init, isDirty, save, update, view)

{-| The register of one lesson (S12, 5.1): the students in name order on a `DataGrid` with a choice
column of one-letter codes, so the teacher types `A`, Enter, `L`, Tab, `10`, Enter and saves with
Ctrl+S. Everything starts present except students a notice covers. The page owns the rows; the
grid's typed cells are merged over them when saving.
-}

import Api
import Api.Attendance as Attendance exposing (Register, RegisterRow, Status(..))
import Context exposing (Context)
import Dict
import Html exposing (Html)
import Html.Attributes
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConflictResolver as ConflictResolver
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Kbd as Kbd
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Page.NoAccess as NoAccess
import Page.RegisterConflict as Conflict
import Page.TimetableLesson exposing (longDate, text)
import Register
import Route
import Timetable
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , register : Remote Register
    , rows : List RegisterRow
    , base : List RegisterRow
    , conflict : Maybe Register
    , resolver : ConflictResolver.State
    , grid : Grid.State Int
    , dirty : Bool
    , unsaved : Bool
    , taken : Bool
    , version : Int
    , busy : Bool
    , sent : List RegisterRow
    , failure : Maybe String
    , keys : Api.Keys
    }


type Msg
    = GotRegister (Result Api.Failure Register)
    | GridMsg Grid.Msg
    | Retry
    | AllPresent
    | Save
    | Saved (Result Api.Failure Attendance.Saved)
    | Dismiss
    | GotTheirs (Result Api.Failure Register)
    | ResolverMsg ConflictResolver.Msg
    | ApplyConflict (List ( Int, Maybe String ))
    | TakeTheirs


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , register = Remote.Loading
      , rows = []
      , base = []
      , conflict = Nothing
      , resolver = ConflictResolver.init "register-conflict"
      , grid = Grid.init "register-grid"
      , dirty = False
      , unsaved = False
      , taken = False
      , version = 0
      , busy = False
      , sent = []
      , failure = Nothing
      , keys = Api.initKeys nonce
      }
    , load context id GotRegister
    )


load : Context -> Int -> (Result Api.Failure Register -> Msg) -> Cmd Msg
load context id toMsg =
    Ui.get context.settings ("/api/lessons/" ++ String.fromInt id ++ "/register") Attendance.registerDecoder toMsg


{-| The application's `LeaveGuard` asks when this is true.
-}
isDirty : Model -> Bool
isDirty model =
    model.unsaved


save : Msg
save =
    Save



-- GRID


statusIds : Ids.Ids Status
statusIds =
    Ids.list Attendance.statusToString [ Present, Absent, Late, Excused, Activity ]


statusColumn : Grid.ColumnId
statusColumn =
    Grid.columnId "status"


minutesColumn : Grid.ColumnId
minutesColumn =
    Grid.columnId "minutes"


attributes : Settings.Settings -> Model -> List (Grid.Attribute Int RegisterRow Msg)
attributes settings model =
    let
        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        locked =
            not (Remote.toMaybe model.register |> Maybe.map .canTake |> Maybe.withDefault False)
    in
    [ Grid.ariaLabel (tx "Fravær i timen" "Register of the lesson")
    , Grid.settings settings
    , Grid.rowId Ids.int .studentId
    , Grid.remote (Remote.map (\_ -> model.rows) model.register)
    , Grid.onRetry Retry
    , Grid.columns
        [ Grid.computed (Grid.columnId "name")
            { header = tx "Navn" "Name"
            , get =
                \r ->
                    r.name
                        ++ (if r.medical then
                                tx " (medisinsk merknad)" " (medical note)"

                            else
                                ""
                           )
            }
            |> Grid.pinned
        , Grid.choice statusIds
            statusColumn
            { header = tx "Status" "Status"
            , options =
                List.map (\s -> Select.option s (Attendance.statusCode s)) [ Present, Absent, Late, Excused, Activity ]
            , get = \r -> Just r.status
            , set = \v r -> { r | status = Maybe.withDefault r.status v }
            }
            |> Grid.required
            |> Grid.readOnlyWhen (\_ -> locked)
        , Grid.number minutesColumn
            { header = tx "Minutter for sent" "Minutes late"
            , get = \r -> Maybe.map toFloat r.minutes
            , set = \v r -> { r | minutes = Maybe.map round v }
            }
            |> Grid.whole
            |> Grid.range 0 45
            |> Grid.readOnlyWhen (\_ -> locked)
        , Grid.text (Grid.columnId "note")
            { header = tx "Merknad" "Note"
            , get = .note
            , set = \v r -> { r | note = v }
            }
            |> Grid.readOnlyWhen (\_ -> locked)
        ]
    ]


{-| The rows with the grid's typed values written in.
-}
merged : Settings.Settings -> Model -> List RegisterRow
merged settings model =
    let
        edited =
            Grid.changes (attributes settings model) model.grid
                |> List.map (\c -> ( c.id, c.after ))
                |> Dict.fromList
    in
    Register.mergeEdits edited model.rows


minutesProblem : List RegisterRow -> Bool
minutesProblem =
    Register.minutesProblem


canSave : Settings.Settings -> Model -> Bool
canSave settings model =
    let
        attrs =
            attributes settings model

        allowed =
            Remote.toMaybe model.register |> Maybe.map .canTake |> Maybe.withDefault False
    in
    allowed
        && not model.busy
        && (model.conflict == Nothing)
        && (not model.taken || model.dirty || not (List.isEmpty (Grid.changes attrs model.grid)))
        && Grid.canSave attrs model.grid
        && not (minutesProblem (merged settings model))


refresh : Context -> Model -> Model
refresh context model =
    let
        attrs =
            attributes context.settings model
    in
    -- typed text that is no status is not among the changes, and would be lost all the same
    { model | unsaved = model.dirty || not (List.isEmpty (Grid.changes attrs model.grid)) || not (Grid.canSave attrs model.grid) }


{-| The Status of the first student, so the first key typed is a status code.
-}
focusFirst : Settings.Settings -> Model -> ( Model, Cmd Msg )
focusFirst settings model =
    case ( model.register, model.rows ) of
        ( Remote.Loaded _, first :: _ ) ->
            let
                ( grid, cmd ) =
                    Grid.focusCell (attributes settings model) first.studentId statusColumn model.grid
            in
            ( { model | grid = grid }, Cmd.map GridMsg cmd )

        _ ->
            ( model, Cmd.none )



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        ( next, cmd, effect ) =
            step context msg model
    in
    ( refresh context next, cmd, effect )


step : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
step context msg model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    case msg of
        GotRegister result ->
            let
                ( remote, effect ) =
                    Ui.settle model.register result

                loaded =
                    Remote.toMaybe remote
            in
            { model
                | register = remote
                , rows = loaded |> Maybe.map .rows |> Maybe.withDefault model.rows
                , base = loaded |> Maybe.map .rows |> Maybe.withDefault model.base
                , taken = loaded |> Maybe.map .taken |> Maybe.withDefault model.taken
                , version = loaded |> Maybe.map .version |> Maybe.withDefault model.version
            }
                |> focusFirst settings
                |> (\( next, cmd ) -> ( next, cmd, effect ))

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.grid
            in
            ( { model | grid = grid }, Cmd.map GridMsg cmd, NoEffect )

        Retry ->
            ( { model | register = Remote.refresh model.register }, load context model.id GotRegister, NoEffect )

        Dismiss ->
            ( { model | failure = Nothing }, Cmd.none, NoEffect )

        AllPresent ->
            ( { model | rows = Register.allPresent (merged settings model), grid = Grid.revertAll model.grid, dirty = True }
            , Cmd.none
            , NoEffect
            )

        Save ->
            startSave context model

        GotTheirs (Ok theirs) ->
            let
                open =
                    { model | busy = False, conflict = Just theirs, resolver = ConflictResolver.reset model.resolver }
            in
            if not theirs.canTake then
                -- the list was closed to this person meanwhile: nothing to choose between
                ( { model | busy = False, register = Remote.Loaded theirs, failure = Just theirs.lockReason }, Cmd.none, NoEffect )

            else if List.isEmpty (conflictEntries settings open theirs) then
                -- both saved the same marks
                ( takeTheirs theirs model, Cmd.none, NoEffect )

            else
                ( open, Cmd.none, NoEffect )

        GotTheirs (Err failure) ->
            ( { model | busy = False, failure = Just (failureText locale failure) }, Cmd.none, unauthorized failure )

        ResolverMsg inner ->
            let
                ( resolver, cmd ) =
                    ConflictResolver.update inner model.resolver
            in
            ( { model | resolver = resolver }, Cmd.map ResolverMsg cmd, NoEffect )

        ApplyConflict applied ->
            case model.conflict of
                Just theirs ->
                    let
                        chosen =
                            Conflict.choose (conflictEntries settings model theirs) applied (merged settings model)

                        next =
                            takeTheirs theirs model
                    in
                    startSave context { next | rows = chosen, dirty = True }

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        TakeTheirs ->
            ( model.conflict |> Maybe.map (\theirs -> takeTheirs theirs model) |> Maybe.withDefault model, Cmd.none, NoEffect )

        Saved (Ok saved) ->
            let
                done =
                    { model | rows = model.sent, base = model.sent, busy = False, dirty = False, taken = True, version = saved.version, keys = Api.settleKey (Ok saved) model.keys }
            in
            ( { done | grid = Grid.accept (attributes settings done) done.grid }
            , Cmd.none
            , Notice (text locale "Fravær lagret" "Register saved")
                (String.fromInt saved.present
                    ++ text locale " til stede, " " present, "
                    ++ String.fromInt saved.absent
                    ++ text locale " borte, " " absent, "
                    ++ String.fromInt saved.late
                    ++ text locale " for sent, " " late, "
                    ++ String.fromInt saved.excused
                    ++ text locale " med dokumentert fravær" " excused"
                )
            )

        Saved (Err failure) ->
            let
                settled =
                    { model | busy = False, keys = Api.settleKey (Err failure) model.keys }
            in
            if failure.status == 409 && failure.code == "conflict" then
                -- someone else saved the list first: read theirs, and let the person choose
                ( { settled | busy = True }, load context model.id GotTheirs, NoEffect )

            else
                ( { settled | failure = Just (failureText locale failure) }, Cmd.none, unauthorized failure )


startSave : Context -> Model -> ( Model, Cmd Msg, Effect )
startSave context model =
    if canSave context.settings model then
        let
            rows =
                merged context.settings model

            ( key, keys ) =
                Api.takeKey model.keys
        in
        ( { model | busy = True, sent = rows, failure = Nothing, keys = keys }
        , Api.request
            { language = Context.language context.settings
            , method = "PUT"
            , path = "/api/lessons/" ++ String.fromInt model.id ++ "/register"
            , key = key
            , body = Just (Encode.object [ ( "version", Encode.int model.version ), ( "marks", Encode.list Register.encodeRow rows ) ])
            , decoder = Attendance.savedDecoder
            , toMsg = Saved
            }
        , NoEffect
        )

    else
        ( model, Cmd.none, NoEffect )


{-| The list as the other person saved it, with nothing typed left.
-}
takeTheirs : Register -> Model -> Model
takeTheirs theirs model =
    { model
        | register = Remote.Loaded theirs
        , rows = theirs.rows
        , base = theirs.rows
        , grid = Grid.revertAll model.grid
        , version = theirs.version
        , taken = theirs.taken
        , dirty = False
        , conflict = Nothing
        , resolver = ConflictResolver.reset model.resolver
    }


conflictEntries : Settings.Settings -> Model -> Register -> List Conflict.Entry
conflictEntries settings model theirs =
    Conflict.entries (Settings.locale settings) { base = model.base, yours = merged settings model, theirs = theirs.rows }


failureText : Locale -> Api.Failure -> String
failureText locale failure =
    if String.isEmpty failure.message then
        text locale "Kunne ikke lagre." "Could not save."

    else
        failure.message


unauthorized : Api.Failure -> Effect
unauthorized failure =
    if failure.status == 401 then
        Unauthorized

    else
        NoEffect



-- VIEW


view : Context -> Model -> Html Msg
view context model =
    case model.register of
        Remote.Failed problem ->
            if Remote.kind problem == Remote.forbidden then
                NoAccess.viewReason context (Remote.detail (Settings.locale context.settings) problem |> Maybe.withDefault "")

            else
                viewRegister context model

        _ ->
            viewRegister context model


viewRegister : Context -> Model -> Html Msg
viewRegister context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        lesson =
            Remote.toMaybe model.register

        canTake =
            lesson |> Maybe.map .canTake |> Maybe.withDefault False

        kbd label =
            Kbd.key [ Kbd.settings settings, Kbd.inline ] label
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = tx "Fravær: " "Register: " ++ (lesson |> Maybe.map .section |> Maybe.withDefault "")
            , subtitle =
                lesson
                    |> Maybe.map (\l -> longDate locale l.date ++ ", " ++ Timetable.clock l.startsMin ++ "–" ++ Timetable.clock l.endsMin ++ ", " ++ l.room)
                    |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Registers, tx "Fraværslister" "Registers" )
            , actions =
                if canTake then
                    [ Button.view
                        [ Button.id "register-all-present", Button.secondary, Button.onClick AllPresent, Button.settings settings ]
                        (tx "Alle til stede" "All present")
                    , Button.view
                        [ Button.id "register-save"
                        , Button.primary
                        , Button.disabled (not (canSave settings model))
                        , Button.loading model.busy
                        , Button.onClick Save
                        , Button.settings settings
                        ]
                        (tx "Lagre" "Save")
                    ]

                else
                    []
            , badges = []
            }
        , case lesson of
            Just l ->
                if not canTake then
                    Alert.view [ Alert.id "register-readonly", Alert.tone Theme.Info, Alert.settings settings ]
                        (if String.isEmpty l.lockReason then
                            tx "Du kan se, men ikke endre, denne listen." "You can read this register but not change it."

                         else
                            l.lockReason
                        )

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , case model.failure of
            Just message ->
                Alert.view [ Alert.id "register-error", Alert.tone Theme.Danger, Alert.onDismiss Dismiss, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , case model.conflict of
            Just theirs ->
                Conflict.view settings
                    { toMsg = ResolverMsg, onApply = ApplyConflict, onDiscard = TakeTheirs, saving = model.busy, takenBy = theirs.takenBy }
                    (conflictEntries settings model theirs)
                    model.resolver

            Nothing ->
                Html.text ""
        , if minutesProblem (merged settings model) then
            Alert.view [ Alert.id "register-minutes", Alert.tone Theme.Warning, Alert.settings settings ]
                (tx "Minutter kan bare føres for elever som kom for sent (L). Fjern minuttene eller sett status til L." "Minutes can only be entered for a late student (L). Clear the minutes or set the status to L.")

          else
            Html.text ""
        , Html.p [ Html.Attributes.id "register-legend" ]
            [ Html.text (tx "Koder: " "Codes: ")
            , kbd "P"
            , Html.text (tx " til stede, " " present, ")
            , kbd "A"
            , Html.text (tx " borte, " " absent, ")
            , kbd "L"
            , Html.text (tx " for sent, " " late, ")
            , kbd "E"
            , Html.text (tx " dokumentert fravær, " " excused, ")
            , kbd "S"
            , Html.text (tx " skoleaktivitet. " " school activity. ")
            , Text.secondary
                (if model.taken then
                    lesson
                        |> Maybe.map
                            (\l ->
                                if String.isEmpty l.takenBy then
                                    ""

                                else
                                    tx "Ført av " "Taken by " ++ l.takenBy
                            )
                        |> Maybe.withDefault ""

                 else
                    tx "Ikke ført ennå: alle står som til stede." "Not taken yet: everyone starts as present."
                )
            ]
        , Grid.view GridMsg (attributes settings model) model.grid
        ]
