module Page.AlertRuleForm.Declaration exposing (Fields, Values, compared, fields, fill, form, fromDetail, previewQuery, setFrom)

{-| The rule editor's form (screen 13) as one `Spec`: both rule builders are `Spec.conditions`, so
their problems, dirty state and the server's refusals (`fields.scope`, `fields.condition`) are the
form's. Also the question the preview asks, and the fields a conflict compares.
-}

import Api.Alerts exposing (PreviewQuery, RuleDetail)
import Context exposing (Context)
import Copy.Alerts as Copy
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule exposing (Rule)
import Klar.Validate as Validate
import Ui.Rules as Rules


type alias Fields =
    { name : Form.Field String
    , team : Form.Field (Maybe String)
    , level : Form.Field (Maybe String)
    , description : Form.Field String
    , scope : Form.Field Rule
    , condition : Form.Field Rule
    , agg : Form.Field (Maybe String)
    , window : Form.Field (Maybe Int)
    , forMinutes : Form.Field (Maybe Float)
    , recoverMinutes : Form.Field (Maybe Float)
    , action : Form.Field (Maybe String)
    , severity : Form.Field (Maybe String)
    , runbook : Form.Field String
    }


type alias Values =
    { name : String
    , team : String
    , level : String
    , description : Maybe String
    , scope : Rule
    , condition : Rule
    , agg : String
    , window : Int
    , forMinutes : Float
    , recoverMinutes : Float
    , action : String
    , severity : Maybe String
    , runbook : Maybe String
    }


{-| The builders' fields are declared without the team options (they arrive with the session) and
in English: the view gives the same fields in the person's language, with the options.
-}
form : Form.Form () Fields Values
form =
    Spec.define "alert-rule" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label (named "Name" "Navn") |> Spec.required |> Spec.rules [ Validate.maxLength 200 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.choice Ids.string "Team" |> Spec.label (named "Team" "Team") |> Spec.required |> Spec.serverKey "teamKey")
        |> Spec.with (Spec.choice Ids.string "Level" |> Spec.label (named "Level" "Nivå") |> Spec.required |> Spec.initial (Just "warning") |> Spec.serverKey "level")
        |> Spec.with (Spec.text "Description" |> Spec.label (named "Description" "Beskrivelse") |> Spec.rules [ Validate.maxLength 2000 ] |> Spec.serverKey "description")
        |> Spec.with
            (Spec.conditions "Scope" (Rules.scopeFields Locale.en [])
                |> Spec.label (named "Services" "Tjenester")
                |> Spec.required
                |> Spec.withMessage (named "Choose which services the rule covers." "Velg hvilke tjenester regelen gjelder.")
                |> Spec.serverKey "scope"
            )
        |> Spec.with
            (Spec.conditions "Condition" (Rules.conditionFields Locale.en)
                |> Spec.label (named "Condition" "Vilkår")
                |> Spec.required
                |> Spec.withMessage (named "Add a condition." "Legg til et vilkår.")
                |> Spec.serverKey "condition"
            )
        |> Spec.with (Spec.choice Ids.string "Aggregation" |> Spec.label (named "Aggregation" "Aggregering") |> Spec.required |> Spec.initial (Just "avg") |> Spec.serverKey "agg")
        |> Spec.with (Spec.choice Ids.int "Window" |> Spec.label (named "Window" "Vindu") |> Spec.required |> Spec.initial (Just 5) |> Spec.serverKey "windowMinutes")
        |> Spec.with (Spec.number "For" |> Spec.label (named "For" "I minst") |> Spec.required |> Spec.whole |> Spec.range 0 60 |> Spec.initial (Just 5) |> Spec.serverKey "forMinutes")
        |> Spec.with (Spec.number "Recovers after" |> Spec.label (named "Recovers after" "Friskmeldes etter") |> Spec.required |> Spec.whole |> Spec.range 0 30 |> Spec.initial (Just 5) |> Spec.serverKey "recoverMinutes")
        |> Spec.with (Spec.choice Ids.string "Action" |> Spec.label (named "Action" "Handling") |> Spec.required |> Spec.initial (Just "notify") |> Spec.serverKey "action")
        |> Spec.with (Spec.choice Ids.string "Incident severity" |> Spec.label (named "Incident severity" "Alvorlighet for hendelsen") |> Spec.serverKey "incidentSeverity")
        |> Spec.with (Spec.text "Runbook" |> Spec.label (named "Runbook" "Driftshåndbok") |> Spec.rules [ Validate.maxLength 20000 ] |> Spec.serverKey "runbookMd")
        |> Spec.shownWhen pages .severity
        |> Spec.requiredWhen pages .severity
        |> Spec.build


pages : Fields -> Form.State () -> Bool
pages handles state =
    Form.get handles.action state == Just "page"


named : String -> String -> Locale -> String
named en nb locale =
    Locale.pick locale { en = en, nb = nb }


fields : Fields
fields =
    Form.fields form


{-| Loads a rule into the form; `Form.Check.roundTrip` proves it against `form`.
-}
fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.name v.name
        |> Form.set fields.team (Just v.team)
        |> Form.set fields.level (Just v.level)
        |> Form.set fields.description (Maybe.withDefault "" v.description)
        |> Form.set fields.scope v.scope
        |> Form.set fields.condition v.condition
        |> Form.set fields.agg (Just v.agg)
        |> Form.set fields.window (Just v.window)
        |> Form.set fields.forMinutes (Just v.forMinutes)
        |> Form.set fields.recoverMinutes (Just v.recoverMinutes)
        |> Form.set fields.action (Just v.action)
        |> Form.set fields.severity v.severity
        |> Form.set fields.runbook (Maybe.withDefault "" v.runbook)


fromDetail : RuleDetail -> Values
fromDetail d =
    let
        text s =
            if String.isEmpty s then
                Nothing

            else
                Just s
    in
    { name = d.row.name
    , team = d.row.team.key
    , level = d.row.level
    , description = text d.row.description
    , scope = d.row.scope
    , condition = d.row.condition
    , agg = d.row.agg
    , window = d.row.windowMinutes
    , forMinutes = toFloat d.row.forMinutes
    , recoverMinutes = toFloat d.row.recoverMinutes
    , action = d.row.action
    , severity = d.row.incidentSeverity
    , runbook = text d.row.runbookMd
    }


{-| The preview's question for the form as it stands, or `Nothing` while either builder has no
complete condition (the server would only answer that the rule is unfinished).
-}
previewQuery : Form.State () -> Maybe PreviewQuery
previewQuery state =
    let
        scope =
            Form.get fields.scope state

        condition =
            Form.get fields.condition state

        minutes field =
            Form.get field state |> Maybe.map round
    in
    if complete (Rules.scopeFields Locale.en []) scope && complete (Rules.conditionFields Locale.en) condition then
        Maybe.map4
            (\agg window for recover -> { scope = scope, condition = condition, agg = agg, windowMinutes = window, forMinutes = for, recoverMinutes = recover })
            (Form.get fields.agg state)
            (Form.get fields.window state)
            (minutes fields.forMinutes)
            (minutes fields.recoverMinutes)

    else
        Nothing


complete : List (Rule.Field ()) -> Rule -> Bool
complete known rule =
    case rule of
        Rule.ConditionRule c ->
            Rule.fieldById known c.field |> Maybe.map (\f -> Rule.isComplete f c) |> Maybe.withDefault False

        Rule.GroupRule g ->
            List.any (complete known) g.children


compared : Locale -> Context -> List ( String, String, Values -> String )
compared l ctx =
    let
        teams =
            List.map (\t -> { key = t.key, name = t.name }) ctx.teams

        mins n =
            String.fromInt (round n)
    in
    [ ( "name", pick l "Name" "Navn", .name )
    , ( "team", pick l "Team" "Team", .team )
    , ( "level", pick l "Level" "Nivå", .level >> Copy.levelName l )
    , ( "description", pick l "Description" "Beskrivelse", .description >> Maybe.withDefault "" )
    , ( "scope", pick l "Services" "Tjenester", .scope >> Rules.describeScope l teams )
    , ( "condition", pick l "Condition" "Vilkår", .condition >> Rule.describe l (Rules.conditionFields l) )
    , ( "agg", pick l "Aggregation" "Aggregering", .agg >> Copy.aggName l )
    , ( "window", pick l "Window" "Vindu", .window >> String.fromInt )
    , ( "for", pick l "For (minutes)" "I minst (minutter)", .forMinutes >> mins )
    , ( "recover", pick l "Recovers after (minutes)" "Friskmeldes etter (minutter)", .recoverMinutes >> mins )
    , ( "action", pick l "Action" "Handling", .action >> Copy.actionName l )
    , ( "severity", pick l "Incident severity" "Alvorlighet", .severity >> Maybe.withDefault "" )
    , ( "runbook", pick l "Runbook" "Driftshåndbok", .runbook >> Maybe.withDefault "" )
    ]


setFrom : String -> Values -> Form.State () -> Form.State ()
setFrom id v state =
    case id of
        "name" ->
            Form.set fields.name v.name state

        "team" ->
            Form.set fields.team (Just v.team) state

        "level" ->
            Form.set fields.level (Just v.level) state

        "description" ->
            Form.set fields.description (Maybe.withDefault "" v.description) state

        "scope" ->
            Form.set fields.scope v.scope state

        "condition" ->
            Form.set fields.condition v.condition state

        "agg" ->
            Form.set fields.agg (Just v.agg) state

        "window" ->
            Form.set fields.window (Just v.window) state

        "for" ->
            Form.set fields.forMinutes (Just v.forMinutes) state

        "recover" ->
            Form.set fields.recoverMinutes (Just v.recoverMinutes) state

        "action" ->
            Form.set fields.action (Just v.action) state

        "severity" ->
            Form.set fields.severity v.severity state

        "runbook" ->
            Form.set fields.runbook (Maybe.withDefault "" v.runbook) state

        _ ->
            state


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }
