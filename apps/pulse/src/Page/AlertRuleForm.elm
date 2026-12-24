module Page.AlertRuleForm exposing (Model, Msg, init, isDirty, update, view)

{-| Screen 13: the rule editor (`/alert-rules/new`, `/alert-rules/new?from=12` to duplicate,
`/alert-rules/:id/edit`), plan 5.3. One `Spec` holds both rule builders (`Spec.conditions`), so
their problems, dirty state and the server's refusals (`fields.scope`, `fields.condition`) are the
form's. Beside the form a panel answers "what would this rule have done": it asks
`POST /alert-rules/preview` once the rule has been still for 600 ms, and its numbers feed the
builders' `matchCount`.
-}

import Api
import Api.Alerts as Alerts exposing (Preview, PreviewQuery, RuleDetail)
import Context exposing (Context, Out(..))
import Copy.Alerts as Copy
import Html exposing (Html)
import Json.Decode as D
import Klar.Button as Button
import Klar.ConflictResolver as Conflict
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.MarkdownEditor as MarkdownEditor
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule exposing (Rule)
import Klar.RuleBuilder as RuleBuilder
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.Validate as Validate
import Page.AlertRuleForm.Declaration exposing (Values, compared, fields, fill, form, fromDetail, previewQuery, setFrom)
import Page.AlertRuleForm.Panel as Panel
import Process
import Route
import Task
import Ui.Rules as Rules
import Url



-- THE MODEL


type Mode
    = New
    | Duplicate Int
    | Edit Int


type alias Model =
    { mode : Mode
    , form : Form.State ()
    , loaded : Remote ()
    , version : Int
    , counter : Int
    , base : Maybe Values
    , conflict : Maybe RuleDetail
    , resolver : Conflict.State
    , preview : Remote Preview
    , asked : Maybe PreviewQuery
    , token : Int
    , total : Remote Int
    }


type Msg
    = FormMsg Form.Msg
    | GotRule (Result Api.Failure RuleDetail)
    | GotTotal (Result Api.Failure Int)
    | Retry
    | PreviewDue Int
    | GotPreview Int (Result Api.Failure Preview)
    | RetryPreview
    | Save
    | Replied Submission.Ticket (Result Api.Failure RuleDetail)
    | Cancel
    | ConflictMsg Conflict.Msg
    | Merged (List ( String, Maybe String ))


{-| `Just id` edits rule `id`; `Nothing` is a new rule, a copy of another one when the query has `from=`.
-}
init : Context -> Maybe Int -> String -> ( Model, Cmd Msg, List Out )
init ctx editing query =
    let
        mode =
            case ( editing, duplicateOf query ) of
                ( Just id, _ ) ->
                    Edit id

                ( Nothing, Just id ) ->
                    Duplicate id

                ( Nothing, Nothing ) ->
                    New

        blank =
            Form.init form

        source =
            case mode of
                Edit id ->
                    Just id

                Duplicate id ->
                    Just id

                New ->
                    Nothing
    in
    ( { mode = mode
      , form =
            case ( source, ctx.user.teams ) of
                ( Nothing, first :: _ ) ->
                    Form.set fields.team (Just first.key) blank
                        |> burnPrefill (Settings.locale ctx.settings) query
                        |> Form.markClean

                _ ->
                    blank
      , loaded =
            if source == Nothing then
                Remote.Loaded ()

            else
                Remote.Loading
      , version = 0
      , counter = 0
      , base = Nothing
      , conflict = Nothing
      , resolver = Conflict.init "rule-conflict"
      , preview = Remote.NotAsked
      , asked = Nothing
      , token = 0
      , total = Remote.Loading
      }
    , Cmd.batch
        [ Api.get (Settings.locale ctx.settings) "/services?pageSize=1" (D.field "total" D.int) GotTotal
        , Maybe.map (load ctx) source |> Maybe.withDefault Cmd.none
        ]
    , []
    )


{-| `?service=payments&burn=1h` (the SLO page's "Create burn-rate alert"): the scope is that service and the
condition is the burn rate of that span over its usual threshold (14.4 for 1 h, 6 for 6 h).
-}
burnPrefill : Locale -> String -> Form.State () -> Form.State ()
burnPrefill l query state =
    case ( queryParam "service" query, queryParam "burn" query ) of
        ( Just service, Just span ) ->
            let
                ( field, threshold, label ) =
                    if span == "6h" then
                        ( "burn_rate_6h", "6", pick l "slow burn" "langsom forbrenning" )

                    else
                        ( "burn_rate_1h", "14.4", pick l "fast burn" "rask forbrenning" )
            in
            state
                |> Form.set fields.name (service ++ " " ++ label)
                |> Form.set fields.scope (Rule.allOf [ Rule.is "service" service ])
                |> Form.set fields.condition (Rule.allOf [ Rule.when field Rule.GreaterThan [ threshold ] ])

        _ ->
            state


queryParam : String -> String -> Maybe String
queryParam name query =
    String.split "&" query
        |> List.filterMap
            (\part ->
                case String.split "=" part of
                    [ key, value ] ->
                        if key == name then
                            Url.percentDecode value

                        else
                            Nothing

                    _ ->
                        Nothing
            )
        |> List.head


duplicateOf : String -> Maybe Int
duplicateOf query =
    String.split "&" query
        |> List.filterMap
            (\part ->
                case String.split "=" part of
                    [ "from", n ] ->
                        String.toInt n

                    _ ->
                        Nothing
            )
        |> List.head


load : Context -> Int -> Cmd Msg
load ctx id =
    Api.get (Settings.locale ctx.settings) ("/alert-rules/" ++ String.fromInt id) Alerts.ruleDetailDecoder GotRule


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


{-| After every change: when the preview's question changed, a new token and a timer of 600 ms; an
older timer that rings finds its token outdated and asks nothing.
-}
schedule : ( Model, Cmd Msg, List Out ) -> ( Model, Cmd Msg, List Out )
schedule ( model, cmd, outs ) =
    let
        wanted =
            previewQuery model.form
    in
    if wanted == model.asked then
        ( model, cmd, outs )

    else
        case wanted of
            Nothing ->
                ( { model | asked = Nothing, token = model.token + 1, preview = Remote.NotAsked }, cmd, outs )

            Just _ ->
                ( { model | asked = wanted, token = model.token + 1 }
                , Cmd.batch [ cmd, Task.perform (\_ -> PreviewDue (model.token + 1)) (Process.sleep 600) ]
                , outs
                )


askPreview : Context -> Model -> ( Model, Cmd Msg, List Out )
askPreview ctx model =
    case model.asked of
        Just q ->
            ( { model | preview = Remote.refresh model.preview, counter = model.counter + 1 }
            , Alerts.preview (Settings.locale ctx.settings) (ctx.keySeed ++ "-preview-" ++ String.fromInt model.counter) q (GotPreview model.token)
            , []
            )

        Nothing ->
            ( model, Cmd.none, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            schedule ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        GotRule result ->
            case result of
                Ok d ->
                    let
                        values =
                            case model.mode of
                                Duplicate _ ->
                                    let
                                        v =
                                            fromDetail d
                                    in
                                    { v | name = pick l ("Copy of " ++ v.name) ("Kopi av " ++ v.name) }

                                _ ->
                                    fromDetail d
                    in
                    -- a loaded rule asks its preview at once: nobody is typing
                    schedule
                        ( { model
                            | loaded = Remote.Loaded ()
                            , form = Form.init form |> fill values |> Form.markClean
                            , version = d.row.version
                            , base = Just values
                          }
                        , Cmd.none
                        , []
                        )
                        |> (\( m, _, outs ) -> askPreview ctx m |> (\( m2, c2, o2 ) -> ( m2, c2, outs ++ o2 )))

                Err failure ->
                    failed failure ( { model | loaded = Remote.Failed (Api.toProblem failure) }, Cmd.none, [] )

        GotTotal result ->
            case result of
                Ok n ->
                    ( { model | total = Remote.Loaded n }, Cmd.none, [] )

                Err failure ->
                    failed failure ( { model | total = Remote.Failed (Api.toProblem failure) }, Cmd.none, [] )

        Retry ->
            case model.mode of
                Edit id ->
                    ( { model | loaded = Remote.Loading }, load ctx id, [] )

                Duplicate id ->
                    ( { model | loaded = Remote.Loading }, load ctx id, [] )

                New ->
                    ( model, Cmd.none, [] )

        PreviewDue token ->
            if token == model.token then
                askPreview ctx model

            else
                ( model, Cmd.none, [] )

        GotPreview token result ->
            if token /= model.token then
                -- the answer to a rule that has changed since
                ( model, Cmd.none, [] )

            else
                let
                    ( preview, ended ) =
                        Api.settle model.preview result
                in
                ( { model | preview = preview }
                , Cmd.none
                , if ended then
                    [ SessionEnded ]

                  else
                    []
                )

        RetryPreview ->
            askPreview ctx model

        Save ->
            let
                attempt =
                    Form.submit l form model.form

                key =
                    ctx.keySeed ++ "-rule-" ++ String.fromInt model.counter
            in
            ( { model | form = attempt.state, counter = model.counter + 1 }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Maybe.map (\request -> send ctx model key request.ticket request.values) attempt.request |> Maybe.withDefault Cmd.none
                ]
            , []
            )

        Replied ticket result ->
            case result of
                Ok saved ->
                    let
                        ( state, cmd ) =
                            Form.finish ticket (Ok (pick l "Saved." "Lagret.")) form model.form
                    in
                    ( { model | form = Form.markClean state, version = saved.row.version }
                    , Cmd.map FormMsg cmd
                    , [ Notify Theme.Success (pick l ("Saved " ++ saved.row.name ++ ".") ("Lagret " ++ saved.row.name ++ ".")), Go (Route.AlertRule saved.row.id) ]
                    )

                Err failure ->
                    let
                        ( state, cmd ) =
                            Form.finish ticket (Err (Api.toSubmission failure)) form model.form
                    in
                    case ( failure.code, Maybe.andThen (D.decodeValue Alerts.ruleDetailDecoder >> Result.toMaybe) failure.current ) of
                        ( "conflict", Just theirs ) ->
                            ( { model | form = state, conflict = Just theirs, resolver = Conflict.reset model.resolver }, Cmd.map FormMsg cmd, [] )

                        _ ->
                            failed failure ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        ConflictMsg inner ->
            let
                ( resolver, cmd ) =
                    Conflict.update inner model.resolver
            in
            ( { model | resolver = resolver }, Cmd.map ConflictMsg cmd, [] )

        Merged choices ->
            case model.conflict of
                Just theirs ->
                    let
                        their =
                            fromDetail theirs

                        take ( id, chosen ) state =
                            case List.filter (\( fid, _, _ ) -> fid == id) (compared l ctx) of
                                ( _, _, shown ) :: _ ->
                                    if chosen == Just (shown their) then
                                        setFrom id their state

                                    else
                                        state

                                [] ->
                                    state
                    in
                    update ctx Save { model | form = List.foldl take model.form choices, version = theirs.row.version, base = Just their, conflict = Nothing }

                Nothing ->
                    ( model, Cmd.none, [] )

        Cancel ->
            ( model
            , Cmd.none
            , [ Go
                    (case model.mode of
                        Edit id ->
                            Route.AlertRule id

                        _ ->
                            Route.AlertRules
                    )
              ]
            )


{-| The fields a conflict compares, as the person reads them.
-}
conflictFields : Locale -> Context -> Model -> List (Conflict.Field String)
conflictFields l ctx model =
    case ( model.base, model.conflict, Result.toMaybe (Form.toValues l form model.form) ) of
        ( Just base, Just theirs, Just yours ) ->
            List.map (\( id, label, get ) -> Conflict.field id label { base = Just (get base), yours = Just (get yours), theirs = Just (get (fromDetail theirs)) }) (compared l ctx)

        _ ->
            []


failed : Api.Failure -> ( Model, Cmd Msg, List Out ) -> ( Model, Cmd Msg, List Out )
failed failure ( model, cmd, outs ) =
    if Api.endsSession failure then
        ( model, cmd, outs ++ [ SessionEnded ] )

    else
        ( model, cmd, outs )


send : Context -> Model -> String -> Submission.Ticket -> Values -> Cmd Msg
send ctx model idempotency ticket v =
    Alerts.saveRule (Settings.locale ctx.settings)
        idempotency
        (case model.mode of
            Edit id ->
                Just ( id, model.version )

            _ ->
                Nothing
        )
        { name = v.name
        , description = Maybe.withDefault "" v.description
        , teamKey = v.team
        , level = v.level
        , scope = v.scope
        , condition = v.condition
        , agg = v.agg
        , windowMinutes = v.window
        , forMinutes = round v.forMinutes
        , recoverMinutes = round v.recoverMinutes
        , action = v.action
        , incidentSeverity = v.severity
        , runbookMd = Maybe.withDefault "" v.runbook
        }
        (Replied ticket)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }



-- THE VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        ( title, back ) =
            case model.mode of
                Edit id ->
                    ( pick l "Edit alert rule" "Endre varselregel", { href = Route.href (Route.AlertRule id), label = Maybe.withDefault (Copy.navRules l) (Maybe.map .name model.base) } )

                Duplicate _ ->
                    ( pick l "Duplicate alert rule" "Dupliser varselregel", { href = Route.href Route.AlertRules, label = Copy.backToRules l } )

                New ->
                    ( pick l "New alert rule" "Ny varselregel", { href = Route.href Route.AlertRules, label = Copy.backToRules l } )
    in
    { header =
        PageHeader.view
            [ PageHeader.title title
            , PageHeader.subtitle (pick l "The preview shows what the rule would have done over the last 24 hours before you save it." "Forhåndsvisningen viser hva regelen ville ha gjort de siste 24 timene før du lagrer den.")
            , PageHeader.backLink back
            ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "rule-form-load", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.loaded
                (\() ->
                    (case model.conflict of
                        Just _ ->
                            [ Conflict.view ConflictMsg
                                [ Conflict.onApply Merged, Conflict.settings ctx.settings ]
                                { label = pick l "Someone else saved this rule first. Choose what to keep." "Noen andre lagret denne regelen først. Velg hva som skal beholdes."
                                , ids = Ids.string
                                , fields = Remote.Loaded (conflictFields l ctx model)
                                }
                                model.resolver
                            ]

                        Nothing ->
                            []
                    )
                        ++ [ Layout.row [ Layout.gap 4, Layout.alignStart, Layout.wrap ]
                                [ -- KLAR GAP: RuleBuilder squeezes a text value to 0 px in a column of about 400 px, so the form keeps
                                  -- 640 px and the preview wraps below it when both do not fit
                                  Layout.stack [ Layout.width 640 ] [ formView ctx model ]
                                , Layout.stack [ Layout.width 340 ]
                                    [ Panel.view ctx.settings { preview = model.preview, asked = model.asked /= Nothing, total = model.total, onRetry = RetryPreview } ]
                                ]
                           ]
                )
            )
    , overlays = []
    }


formView : Context -> Model -> Html Msg
formView ctx model =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        teams =
            List.map (\t -> { key = t.key, name = t.name }) ctx.teams

        options =
            List.map (\( value, label ) -> Select.option value label)

        inScope =
            Remote.map .services model.preview

        matchingNow =
            Remote.map (.matchingNow >> List.length) model.preview

        counted =
            if model.asked == Nothing then
                []

            else
                [ RuleBuilder.onRetry RetryPreview ]
    in
    FormLayout.view [ FormLayout.id "rule-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
        [ Form.summary v
        , FormLayout.section (pick l "What" "Hva")
            (pick l "The name people see when it fires, the team that owns it and how loud it is." "Navnet folk ser når den utløses, teamet som eier den og hvor høyt den roper.")
            [ FormLayout.grid 2
                [ FormLayout.fullRow (Form.textInput v fields.name [])
                , Form.select v fields.team (Remote.Loaded (List.map (\t -> Select.option t.key t.name) ctx.teams)) []
                , FormLayout.fullRow (Form.segmented v fields.level (options (List.map (\k -> ( k, Copy.levelName l k )) [ "critical", "warning", "info" ])) [])
                , FormLayout.fullRow (Form.textArea v fields.description [ TextArea.rows 2 ])
                ]
            ]
        , FormLayout.section (pick l "Scope" "Omfang")
            (pick l "The services the rule watches. Each one is judged on its own." "Tjenestene regelen følger med på. Hver av dem vurderes for seg.")
            [ Form.ruleBuilder v
                fields.scope
                (Rules.scopeFields l teams)
                ([ RuleBuilder.maxDepth 3
                 , RuleBuilder.matchCount
                    (if model.asked == Nothing then
                        Remote.NotAsked

                     else
                        inScope
                    )
                 ]
                    ++ (Remote.toMaybe model.total |> Maybe.map (\n -> [ RuleBuilder.totalCount n ]) |> Maybe.withDefault [])
                    ++ counted
                )
            ]
        , FormLayout.section (pick l "Condition" "Vilkår")
            (pick l "When a service in scope is in trouble. The count is the services that meet it now." "Når en tjeneste i omfanget har problemer. Tallet er tjenestene som oppfyller det nå.")
            [ Form.ruleBuilder v
                fields.condition
                (Rules.conditionFields l)
                ([ RuleBuilder.maxDepth 3
                 , RuleBuilder.matchCount
                    (if model.asked == Nothing then
                        Remote.NotAsked

                     else
                        matchingNow
                    )
                 ]
                    ++ (Remote.toMaybe inScope |> Maybe.map (\n -> [ RuleBuilder.totalCount n ]) |> Maybe.withDefault [])
                    ++ counted
                )
            , FormLayout.grid 2
                [ Form.select v fields.agg (Remote.Loaded (options (List.map (\k -> ( k, Copy.aggName l k )) [ "avg", "max", "min", "last" ]))) []
                , Form.select v fields.window (Remote.Loaded (List.map (\n -> Select.option n (minutesText l n)) [ 1, 5, 15, 60 ])) []
                , Form.numberInput v fields.forMinutes [ NumberInput.step 1, NumberInput.suffixText (pick l "minutes" "minutter") ]
                , Form.numberInput v fields.recoverMinutes [ NumberInput.step 1, NumberInput.suffixText (pick l "minutes" "minutter") ]
                ]
            ]
        , FormLayout.section (pick l "Action" "Handling")
            (pick l "What happens when it fires. Paging opens an incident with this severity." "Hva som skjer når den utløses. Varsling på vakt åpner en hendelse med denne alvorligheten.")
            [ FormLayout.grid 2
                [ FormLayout.fullRow (Form.segmented v fields.action (options (List.map (\k -> ( k, Copy.actionName l k )) [ "none", "notify", "page" ])) [])
                , Form.select v fields.severity (Remote.Loaded (options (List.map (\k -> ( k, String.toUpper k )) [ "sev1", "sev2", "sev3", "sev4" ]))) []
                ]
            ]
        , FormLayout.section (pick l "Runbook" "Driftshåndbok")
            (pick l "What the person on call should do first. Markdown." "Hva den som har vakt bør gjøre først. Markdown.")
            [ Form.markdownEditor v fields.runbook [ MarkdownEditor.rows 8 ] ]
        , FormLayout.unsavedFlag [] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.onClick Cancel, Button.settings ctx.settings ] (pick l "Cancel" "Avbryt")
            , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "rule-save", Button.settings ctx.settings ] (pick l "Save rule" "Lagre regelen")
            ]
        ]


minutesText : Locale -> Int -> String
minutesText l n =
    if n == 60 then
        pick l "1 hour" "1 time"

    else if n == 1 then
        pick l "1 minute" "1 minutt"

    else
        String.fromInt n ++ pick l " minutes" " minutter"
