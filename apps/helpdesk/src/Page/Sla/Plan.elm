module Page.Sla.Plan exposing (Msg, State, fill, init, isDirty, update, view)

{-| The editor of one SLA plan (`/sla/plan/:id`): name, which tickets it applies to, the
calendar, and the twelve targets in a `DataGrid` (rows are the priorities, columns the three
clocks). The form and the grid are saved together with the plan's version. After a 409 the
person takes the other version, or keeps their own changes on top of it.
-}

import Api
import Api.Sla as Sla exposing (Calendar, Plan, Target)
import Api.Tickets exposing (QueueInfo)
import Context exposing (Context, Out(..))
import Copy
import Copy.Customers
import Copy.SlaAdmin as Copy
import Dict
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.DataGrid as Grid
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate


type alias Fields =
    { name : Form.Field String
    , calendar : Form.Field (Maybe Int)
    , matchPlan : Form.Field (Maybe String)
    , matchQueue : Form.Field (Maybe Int)
    , active : Form.Field Bool
    }


type alias Values =
    { name : String, calendar : Int, matchPlan : Maybe String, matchQueue : Maybe Int, active : Bool }


form : Form.Form () Fields Values
form =
    Spec.define "sla-plan" Fields Values
        |> Spec.with (Spec.text "name" |> Spec.label (\at -> Copy.p at "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 60 ])
        |> Spec.with (Spec.choice Ids.int "calendar" |> Spec.label (\at -> Copy.p at "Åpningstider" "Business hours") |> Spec.required |> Spec.serverKey "calendarId")
        |> Spec.with (Spec.choice Ids.string "match-plan" |> Spec.label (\at -> Copy.p at "Organisasjoner på planen" "Organisations on the plan") |> Spec.serverKey "matchPlan")
        |> Spec.with (Spec.choice Ids.int "match-queue" |> Spec.label (\at -> Copy.p at "Køen" "The queue") |> Spec.serverKey "matchQueueId")
        |> Spec.with (Spec.toggle "active" |> Spec.label (\at -> Copy.p at "Aktiv" "Active") |> Spec.serverKey "active")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias State =
    { base : Maybe Plan
    , form : Form.State ()
    , grid : Grid.State String
    , conflict : Maybe Plan
    , key : Maybe String
    , writes : Int
    }


type Msg
    = Focused
    | FormMsg Form.Msg
    | GridMsg Grid.Msg
    | Save
    | Saved Submission.Ticket (List Target) (Result Api.Failure Plan)
    | TakeTheirs Plan
    | KeepMine Plan


init : State
init =
    { base = Nothing
    , form = Form.init form
    , grid = Grid.init "sla-targets"
    , conflict = Nothing
    , key = Nothing
    , writes = 0
    }


{-| Show a plan the server sent. Unsaved work on the same plan is kept.
-}
fill : Plan -> State -> State
fill plan state =
    if Maybe.map .id state.base == Just plan.id && isDirty state then
        state

    else
        { init | base = Just plan, form = fillForm plan state.form |> Form.markClean, writes = state.writes }


fillForm : Plan -> Form.State () -> Form.State ()
fillForm plan state =
    let
        f =
            fields
    in
    state
        |> Form.set f.name plan.name
        |> Form.set f.calendar (Just plan.calendarId)
        |> Form.set f.matchPlan (planChoice plan)
        |> Form.set f.matchQueue plan.matchQueue
        |> Form.set f.active plan.active


planChoice : Plan -> Maybe String
planChoice plan =
    if plan.matchPlan == "" then
        Nothing

    else
        Just plan.matchPlan


isDirty : State -> Bool
isDirty state =
    let
        attributes =
            gridAttributes Settings.default state
    in
    Form.isDirty state.form || not (List.isEmpty (Grid.changes attributes state.grid)) || not (List.isEmpty (Grid.problems attributes state.grid))


targets : State -> List Target
targets state =
    state.base |> Maybe.map .targets |> Maybe.withDefault []


{-| The targets with what is typed in the grid written in.
-}
typedTargets : State -> List Target
typedTargets state =
    let
        changed =
            Grid.changes (gridAttributes Settings.default state) state.grid |> List.map (\c -> ( c.id, c.after )) |> Dict.fromList
    in
    List.map (\t -> Dict.get t.priority changed |> Maybe.withDefault t) (targets state)


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    let
        l =
            Context.locale context

        attributes =
            gridAttributes context.settings state
    in
    case msg of
        Focused ->
            ( state, Cmd.none, Nothing )

        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update form inner state.form
            in
            ( { state | form = next, key = Nothing }, Cmd.map FormMsg cmd, Nothing )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner state.grid
            in
            ( { state | grid = grid, key = Nothing }, Cmd.map GridMsg cmd, Nothing )

        Save ->
            case Grid.problems attributes state.grid of
                problem :: _ ->
                    let
                        ( grid, cmd ) =
                            Grid.focusCell attributes problem.id problem.column state.grid
                    in
                    ( { state | grid = grid }, Cmd.map GridMsg cmd, Nothing )

                [] ->
                    save context state

        Saved ticket sent result ->
            let
                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Copy.saved l) |> Result.mapError Api.toSubmission) form state.form
            in
            case result of
                Ok plan ->
                    let
                        based =
                            { state | base = Just plan, form = Form.markClean next, conflict = Nothing, key = Nothing }
                    in
                    ( { based | grid = Grid.accept (gridAttributes context.settings based) state.grid }, Cmd.map FormMsg cmd, Nothing )

                Err error ->
                    ( { state
                        | form = next
                        , grid = Grid.rejected attributes (refused sent error) state.grid
                        , conflict =
                            if error.status == 409 then
                                Remote.extension "current" Sla.plan error.problem

                            else
                                state.conflict
                      }
                    , Cmd.map FormMsg cmd
                    , if Api.expired error then
                        Just SessionEnded

                      else
                        Nothing
                    )

        TakeTheirs plan ->
            ( { init | base = Just plan, form = fillForm plan (Form.init form) |> Form.markClean, writes = state.writes }, Klar.focus "sla-plan-save" Focused, Nothing )

        KeepMine plan ->
            let
                ( next, cmd, out ) =
                    save context (onTopOf plan state)
            in
            ( next, Cmd.batch [ cmd, Klar.focus "sla-plan-save" Focused ], out )


{-| My changes on top of the version someone else saved: a field I left alone takes theirs.
The grid does it by itself, since it holds only what was typed.
-}
onTopOf : Plan -> State -> State
onTopOf theirs state =
    let
        f =
            fields

        keep field ofBase ofTheirs draft =
            if Just (Form.get field state.form) == Maybe.map ofBase state.base then
                Form.set field (ofTheirs theirs) draft

            else
                draft
    in
    { state
        | base = Just theirs
        , conflict = Nothing
        , key = Nothing
        , form =
            state.form
                |> keep f.name .name .name
                |> keep f.calendar (.calendarId >> Just) (.calendarId >> Just)
                |> keep f.matchPlan planChoice planChoice
                |> keep f.matchQueue .matchQueue .matchQueue
                |> keep f.active .active .active
    }


save : Context -> State -> ( State, Cmd Msg, Maybe Out )
save context state =
    let
        attempt =
            Form.submit (Context.locale context) form state.form
    in
    case ( attempt.request, state.base ) of
        ( Just request, Just base ) ->
            let
                ( key, writes ) =
                    case state.key of
                        Just existing ->
                            ( existing, state.writes )

                        Nothing ->
                            ( context.keySeed ++ "-slaplan-" ++ String.fromInt (state.writes + 1), state.writes + 1 )

                v =
                    request.values

                sent =
                    typedTargets state

                body =
                    Sla.encodePlan { base | name = v.name, calendarId = v.calendar, matchPlan = Maybe.withDefault "" v.matchPlan, matchQueue = v.matchQueue, active = v.active, targets = sent }
            in
            ( { state | form = attempt.state, key = Just key, writes = writes }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Api.write (Context.locale context) "PUT" key ("/api/sla/plans/" ++ String.fromInt base.id) body Sla.plan (Saved request.ticket sent)
                ]
            , Nothing
            )

        _ ->
            ( { state | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )


{-| The server's `targets.<priority>.<field>` problems as cells of the grid.
-}
refused : List Target -> Api.Failure -> List { row : Target, column : Grid.ColumnId, problem : String }
refused sent error =
    List.concatMap
        (\row ->
            List.filterMap
                (\( column, field ) -> Dict.get ("targets." ++ row.priority ++ "." ++ field) error.fields |> Maybe.map (\text -> { row = row, column = column, problem = text }))
                [ ( firstColumn, "firstResponseMinutes" ), ( nextColumn, "nextResponseMinutes" ), ( resolutionColumn, "resolutionMinutes" ) ]
        )
        sent


firstColumn : Grid.ColumnId
firstColumn =
    Grid.columnId "first"


nextColumn : Grid.ColumnId
nextColumn =
    Grid.columnId "next"


resolutionColumn : Grid.ColumnId
resolutionColumn =
    Grid.columnId "resolution"


gridAttributes : Settings -> State -> List (Grid.Attribute String Target Msg)
gridAttributes settings state =
    let
        l =
            Settings.locale settings

        minutes column header get set =
            Grid.number column { header = header, get = get >> toFloat >> Just, set = \value row -> set (value |> Maybe.map round |> Maybe.withDefault 0) row }
                |> Grid.required
                |> Grid.whole
                |> Grid.range 1 100000
    in
    [ Grid.ariaLabel (Copy.p l "Mål i minutter åpningstid" "Targets in business minutes")
    , Grid.settings settings
    , Grid.rowId Ids.string .priority
    , Grid.remote (Remote.Loaded (targets state))
    , Grid.columns
        [ Grid.computed (Grid.columnId "priority") { header = Copy.p l "Prioritet" "Priority", get = .priority >> Copy.priorityName l } |> Grid.pinned
        , minutes firstColumn (Copy.p l "Første svar" "First response") .first (\v row -> { row | first = v })
        , minutes nextColumn (Copy.p l "Neste svar" "Next response") .next (\v row -> { row | next = v })
        , minutes resolutionColumn (Copy.p l "Løsning" "Resolution") .resolution (\v row -> { row | resolution = v })
        , Grid.computed (Grid.columnId "words")
            { header = Copy.p l "Med ord" "In words"
            , get = \t -> String.join " / " (List.map (Copy.duration l) [ t.first, t.next, t.resolution ])
            }
        ]
    ]



-- VIEW


{-| `isLast` is true for the plan that catches the tickets no other plan matches.
-}
view : Settings -> { calendars : Remote (List Calendar), queues : Remote (List QueueInfo), isLast : Bool, onRetry : msg, toMsg : Msg -> msg } -> State -> List (Html msg)
view settings config state =
    let
        l =
            Settings.locale settings

        f =
            fields

        bound =
            Form.bind l (config.toMsg << FormMsg) form state.form

        busy =
            Submission.status (Form.submission state.form) == FormLayout.Submitting

        -- The queue the plan has is among the choices also when this person may not see it.
        hidden queues =
            state.base
                |> Maybe.andThen .matchQueue
                |> Maybe.map (\id -> List.filter (\_ -> not (List.any (\q -> q.id == id) queues)) [ Select.option id (Copy.restrictedQueue l) ])
                |> Maybe.withDefault []
    in
    [ case state.conflict of
        Just theirs ->
            Html.map config.toMsg (conflictView settings theirs)

        Nothing ->
            Html.text ""
    , Card.view [ Card.title (Copy.p l "Hvilke saker" "Which tickets"), Card.headingLevel 2 ]
        [ FormLayout.view [ FormLayout.id "sla-plan-form", FormLayout.onSubmit (config.toMsg Save), FormLayout.settings settings, FormLayout.ariaLabel (Copy.p l "SLA-avtale" "SLA plan") ]
            [ Form.summary bound
            , Form.textInput bound f.name [ TextInput.settings settings ]
            , if config.isLast then
                Alert.view [ Alert.tone Theme.Info, Alert.settings settings ]
                    (Copy.p l "Dette er den siste avtalen: den gjelder alle saker som ingen avtale over passer for, og må være aktiv." "This is the last plan: it applies to every ticket that no plan above it matches, and it must stay active.")

              else
                Text.paragraph (Copy.p l "Den første aktive avtalen som passer, gjelder. La et valg stå tomt når det ikke skal ha noe å si." "The first active plan that matches applies. Leave a choice empty when it should not matter.")
            , Form.select bound
                f.matchPlan
                (Remote.Loaded (List.map (\p -> Select.option p (Copy.Customers.planName l p)) [ "standard", "business", "enterprise" ]))
                [ Select.clearable, Select.placeholder (Copy.p l "Alle planer" "Any plan"), Select.disabled config.isLast, Select.settings settings ]
            , Form.select bound
                f.matchQueue
                (Remote.map (\queues -> List.map (\q -> Select.option q.id q.name) queues ++ hidden queues) config.queues)
                [ Select.clearable, Select.placeholder (Copy.p l "Alle køer" "Any queue"), Select.disabled config.isLast, Select.onRetry config.onRetry, Select.settings settings ]
            , Form.switch bound f.active [ Switch.disabled config.isLast, Switch.settings settings ]
            , Form.select bound
                f.calendar
                (Remote.map (List.map (\c -> Select.option c.id c.name |> Select.withDescription (Copy.hours l c.hours))) config.calendars)
                [ Select.onRetry config.onRetry, Select.settings settings ]
            ]
        ]
    , Card.view
        [ Card.title (Copy.p l "Mål" "Targets")
        , Card.subtitle (Copy.p l "Minutter i åpningstiden, 1 til 100 000. Dobbeltklikk eller Enter for å endre en celle." "Minutes of business hours, 1 to 100 000. Double-click or press Enter to change a cell.")
        , Card.headingLevel 2
        , Card.footer
            [ Submission.view [ FormLayout.onRetry (config.toMsg Save), FormLayout.settings settings ] (Form.submission state.form)
            , Layout.spacer
            , Button.view [ Button.primary, Button.id "sla-plan-save", Button.onClick (config.toMsg Save), Button.loading busy, Button.settings settings ] (Copy.p l "Lagre avtalen" "Save plan")
            ]
        ]
        [ Html.map config.toMsg (Grid.view GridMsg (gridAttributes settings state) state.grid) ]
    ]


conflictView : Settings -> Plan -> Html Msg
conflictView settings theirs =
    let
        l =
            Settings.locale settings
    in
    Alert.view
        [ Alert.tone Theme.Warning
        , Alert.id "sla-plan-conflict"
        , Alert.title (Copy.changedMeanwhile l)
        , Alert.actions
            [ Button.view [ Button.primary, Button.small, Button.id "sla-plan-keep", Button.onClick (KeepMine theirs), Button.settings settings ] (Copy.p l "Lagre mine endringer oppå" "Save my changes on top")
            , Button.view [ Button.secondary, Button.small, Button.id "sla-plan-theirs", Button.onClick (TakeTheirs theirs), Button.settings settings ] (Copy.p l "Bruk deres versjon" "Use their version")
            ]
        , Alert.settings settings
        ]
        (Copy.p l "Feltene du ikke har rørt, får deres verdier." "The fields you did not touch take their values.")
