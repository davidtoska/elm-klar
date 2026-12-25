module Page.OrganisationForm exposing (Fields, Msg, State, Values, fillValues, form, init, isDirty, newId, open, update, view)

{-| The organisation form (`/organisations/new` and `/organisations/:id/edit`): name, domain, plan, MRR in the organisation's own
currency, account manager and notes. Choosing another plan asks the server how many active
tickets will get another SLA plan, and says so above the Save button. Saves with the
version: a 409 opens the `ConflictResolver`, and applying the merge saves again.
-}

import Api
import Api.Organisations as Organisations
import Api.Session as Session
import Context exposing (Context, Out(..))
import Copy
import Copy.CustomerForm as FormText
import Copy.Customers as Copy
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.MoneyInput as MoneyInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route


type alias Fields =
    { name : Form.Field String
    , domain : Form.Field String
    , plan : Form.Field (Maybe String)
    , mrr : Form.Field (Maybe Money)
    , manager : Form.Field (Maybe Int)
    , notes : Form.Field String
    }


type alias Values =
    { name : String
    , domain : Maybe String
    , plan : String
    , mrr : Money
    , manager : Maybe Int
    , notes : Maybe String
    }


form : Form.Form () Fields Values
form =
    Spec.define "organisation" Fields Values
        |> Spec.with (Spec.text "name" |> Spec.label Copy.nameLabel |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 120 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text "domain" |> Spec.label Copy.domain |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "domain")
        |> Spec.with (Spec.choice Ids.string "plan" |> Spec.label Copy.plan |> Spec.required |> Spec.serverKey "plan")
        |> Spec.with (Spec.money Money.nok "mrr" |> Spec.label (\at -> Copy.p at "MRR (månedlig inntekt)" "MRR (monthly revenue)") |> Spec.required |> Spec.serverKey "mrrMinor")
        |> Spec.with (Spec.choice Ids.int "manager" |> Spec.label (\at -> Copy.p at "Kundeansvarlig" "Account manager") |> Spec.serverKey "accountManagerId")
        |> Spec.with (Spec.text "notes" |> Spec.label FormText.notesLabel |> Spec.rules [ Validate.maxLength 2000 ] |> Spec.serverKey "notes")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| Put values into a form: how a loaded record, and a test, fill it.
-}
fillValues : Values -> Form.State () -> Form.State ()
fillValues values state =
    let
        f =
            fields
    in
    state
        |> Form.set f.name values.name
        |> Form.set f.domain (Maybe.withDefault "" values.domain)
        |> Form.set f.plan (Just values.plan)
        |> Form.setCurrency f.mrr (Money.currencyOf values.mrr)
        |> Form.set f.mrr (Just values.mrr)
        |> Form.set f.manager values.manager
        |> Form.set f.notes (Maybe.withDefault "" values.notes)


fill : Organisations.Detail -> Form.State () -> Form.State ()
fill detail state =
    let
        o =
            detail.organisation
    in
    fillValues { name = o.name, domain = Just o.domain, plan = o.plan, mrr = o.mrr, manager = o.accountManagerId, notes = Just detail.notes } state
        |> Form.markClean


type alias State =
    { id : Int
    , form : Form.State ()
    , loaded : Remote Organisations.Detail
    , managers : Remote (List Session.User)
    , change : Remote Organisations.PlanChange
    , conflict : Maybe Organisations.Detail
    , resolver : ConflictResolver.State
    , key : Maybe String
    , writes : Int
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Organisations.Detail)
    | GotDetail Int (Result Api.Failure Organisations.Detail)
    | GotManagers (Result Api.Failure (List Session.User))
    | GotChange String (Result Api.Failure Organisations.PlanChange)
    | ConflictMsg ConflictResolver.Msg
    | ApplyMerged
    | Focused
    | Retry
    | RetryManagers


{-| The id of an organisation that is not saved yet.
-}
newId : Int
newId =
    0


init : State
init =
    { id = newId
    , form = Form.init form
    , loaded = Remote.NotAsked
    , managers = Remote.NotAsked
    , change = Remote.NotAsked
    , conflict = Nothing
    , resolver = ConflictResolver.init "organisation-conflict"
    , key = Nothing
    , writes = 0
    }


isDirty : State -> Bool
isDirty state =
    Form.isDirty state.form


{-| Open the form. Unsaved work for the same organisation is kept as it is.
-}
open : Context -> Int -> State -> ( State, Cmd Msg )
open context id state =
    let
        l =
            Context.locale context
    in
    if state.id == id && isDirty state then
        ( state, Cmd.none )

    else if id == newId then
        ( { init | form = fill Organisations.blank init.form, loaded = Remote.Loaded Organisations.blank, managers = Remote.Loading, writes = state.writes }
        , loadManagers l
        )

    else
        ( { init | id = id, loaded = Remote.Loading, managers = Remote.Loading, writes = state.writes }
        , Cmd.batch [ Api.get l (path id) Organisations.detail (GotDetail id), loadManagers l ]
        )


path : Int -> String
path id =
    "/api/organisations/" ++ String.fromInt id


loadManagers : Locale -> Cmd Msg
loadManagers l =
    Api.get l "/api/users" Session.users GotManagers


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    let
        l =
            Context.locale context

        f =
            fields
    in
    case msg of
        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update form inner state.form

                ( asked, ask ) =
                    askChange l { state | form = next, key = Nothing } (Form.get f.plan state.form)
            in
            ( asked, Cmd.batch [ Cmd.map FormMsg cmd, ask ], Nothing )

        Save ->
            save context state

        Saved ticket result ->
            let
                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Copy.p l "Organisasjonen er lagret." "Organisation saved.") |> Result.mapError Api.toSubmission) form state.form
            in
            case result of
                Ok saved ->
                    ( { state | form = Form.markClean next, key = Nothing, conflict = Nothing }, Cmd.map FormMsg cmd, Just (Go (Route.Organisation saved.organisation.id)) )

                Err error ->
                    ( { state
                        | form = next
                        , conflict =
                            if error.status == 409 then
                                Remote.extension "current" Organisations.detail error.problem

                            else
                                state.conflict
                      }
                    , -- The question stands above the form: it has the focus.
                      if error.status == 409 then
                        Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "organisation-conflict" Focused ]

                      else
                        Cmd.map FormMsg cmd
                    , ended error
                    )

        GotDetail id result ->
            if id /= state.id then
                ( state, Cmd.none, Nothing )

            else
                case result of
                    Ok detail ->
                        ( { state | loaded = Remote.Loaded detail, form = fill detail state.form }, Cmd.none, Nothing )

                    Err error ->
                        ( { state | loaded = Remote.settle state.loaded (Err error.problem) }, Cmd.none, ended error )

        GotManagers result ->
            ( { state | managers = Remote.settle state.managers (Result.mapError .problem result) }, Cmd.none, failed result )

        GotChange plan result ->
            if Form.get f.plan state.form /= Just plan then
                ( state, Cmd.none, Nothing )

            else
                ( { state | change = Remote.settle state.change (Result.mapError .problem result) }, Cmd.none, failed result )

        Focused ->
            ( state, Cmd.none, Nothing )

        ConflictMsg inner ->
            let
                ( resolver, cmd ) =
                    ConflictResolver.update inner state.resolver
            in
            ( { state | resolver = resolver }, Cmd.map ConflictMsg cmd, Nothing )

        ApplyMerged ->
            case ( Remote.toMaybe state.loaded, state.conflict ) of
                ( Just base, Just theirs ) ->
                    save context
                        { state
                            | form = applyMerge l base theirs state
                            , loaded = Remote.Loaded theirs
                            , conflict = Nothing
                            , resolver = ConflictResolver.reset state.resolver
                            , key = Nothing
                        }

                _ ->
                    ( state, Cmd.none, Nothing )

        Retry ->
            ( { state | loaded = Remote.Loading }, Api.get l (path state.id) Organisations.detail (GotDetail state.id), Nothing )

        RetryManagers ->
            ( { state | managers = Remote.Loading }, loadManagers l, Nothing )


save : Context -> State -> ( State, Cmd Msg, Maybe Out )
save context state =
    let
        l =
            Context.locale context

        attempt =
            Form.submit l form state.form
    in
    case ( attempt.request, Remote.toMaybe state.loaded ) of
        ( Just request, Just loaded ) ->
            let
                ( key, writes ) =
                    case state.key of
                        Just existing ->
                            ( existing, state.writes )

                        Nothing ->
                            ( context.keySeed ++ "-org-" ++ String.fromInt (state.writes + 1), state.writes + 1 )
            in
            ( { state | form = attempt.state, key = Just key, writes = writes }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , (if state.id == newId then
                    Api.write l "POST" key "/api/organisations"

                   else
                    Api.write l "PUT" key (path state.id)
                  )
                    (encode loaded.version request.values)
                    Organisations.detail
                    (Saved request.ticket)
                ]
            , Nothing
            )

        _ ->
            ( { state | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )


encode : Int -> Values -> E.Value
encode version values =
    E.object
        [ ( "name", E.string values.name )
        , ( "domain", E.string (Maybe.withDefault "" values.domain) )
        , ( "plan", E.string values.plan )
        , ( "mrrMinor", Money.encodeMinor values.mrr )
        , ( "accountManagerId", values.manager |> Maybe.map E.int |> Maybe.withDefault E.null )
        , ( "notes", E.string (Maybe.withDefault "" values.notes) )
        , ( "version", E.int version )
        ]


{-| Ask what the chosen plan does, once per choice, and only when it is another plan than
the saved one.
-}
askChange : Locale -> State -> Maybe String -> ( State, Cmd Msg )
askChange l state before =
    let
        plan =
            Form.get fields.plan state.form
    in
    if plan == before then
        ( state, Cmd.none )

    else
        case ( plan, Remote.toMaybe state.loaded ) of
            ( Just chosen, Just loaded ) ->
                if state.id == newId || chosen == loaded.organisation.plan then
                    ( { state | change = Remote.NotAsked }, Cmd.none )

                else
                    ( { state | change = Remote.Loading }
                    , Api.get l (path state.id ++ "/plan-changes?plan=" ++ chosen) Organisations.planChange (GotChange chosen)
                    )

            _ ->
                ( { state | change = Remote.NotAsked }, Cmd.none )


ended : Api.Failure -> Maybe Out
ended error =
    if Api.expired error then
        Just SessionEnded

    else
        Nothing


failed : Result Api.Failure a -> Maybe Out
failed result =
    case result of
        Err error ->
            ended error

        Ok _ ->
            Nothing



-- CONFLICT


type OField
    = FName
    | FDomain
    | FPlan
    | FMrr
    | FManager
    | FNotes


conflictIds : Ids OField
conflictIds =
    Ids.list
        (\field ->
            case field of
                FName ->
                    "name"

                FDomain ->
                    "domain"

                FPlan ->
                    "plan"

                FMrr ->
                    "mrr"

                FManager ->
                    "manager"

                FNotes ->
                    "notes"
        )
        [ FName, FDomain, FPlan, FMrr, FManager, FNotes ]


type alias Three a =
    { base : Maybe a, yours : Maybe a, theirs : Maybe a }


{-| The three versions of every field. Nobody as account manager is id 0 here, so clearing
the field is a choice like any other.
-}
threeWays : Organisations.Detail -> Organisations.Detail -> State -> { name : Three String, domain : Three String, plan : Three String, mrr : Three Money, manager : Three Int, notes : Three String }
threeWays base theirs state =
    let
        f =
            fields

        three get yours =
            { base = Just (get base), yours = yours, theirs = Just (get theirs) }
    in
    { name = three (.organisation >> .name) (Just (Form.get f.name state.form))
    , domain = three (.organisation >> .domain) (Just (Form.get f.domain state.form))
    , plan = three (.organisation >> .plan) (Form.get f.plan state.form)
    , mrr = three (.organisation >> .mrr) (Form.get f.mrr state.form)
    , manager = three (.organisation >> .accountManagerId >> Maybe.withDefault 0) (Just (Form.get f.manager state.form |> Maybe.withDefault 0))
    , notes = three .notes (Just (Form.get f.notes state.form))
    }


managerName : Locale -> State -> Int -> String
managerName l state id =
    if id == 0 then
        Copy.p l "Ingen" "None"

    else
        Remote.toMaybe state.managers
            |> Maybe.withDefault []
            |> List.filter (\u -> u.id == id)
            |> List.head
            |> Maybe.map .name
            |> Maybe.withDefault ("#" ++ String.fromInt id)


applyMerge : Locale -> Organisations.Detail -> Organisations.Detail -> State -> Form.State ()
applyMerge l base theirs state =
    let
        f =
            fields

        three =
            threeWays base theirs state

        put toText id values set draft =
            case ConflictResolver.resolvedValue conflictIds toText id values state.resolver of
                Just winner ->
                    set winner draft

                Nothing ->
                    draft
    in
    state.form
        |> put identity FName three.name (Maybe.withDefault "" >> Form.set f.name)
        |> put identity FDomain three.domain (Maybe.withDefault "" >> Form.set f.domain)
        |> put (Copy.planName l) FPlan three.plan (Form.set f.plan)
        |> put (Money.toString l) FMrr three.mrr (Form.set f.mrr)
        |> put (managerName l state)
            FManager
            three.manager
            (\winner ->
                Form.set f.manager
                    (if winner == Just 0 then
                        Nothing

                     else
                        winner
                    )
            )
        |> put identity FNotes three.notes (Maybe.withDefault "" >> Form.set f.notes)



-- VIEW


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings

        ( title, parent ) =
            if state.id == newId then
                ( Route.title l Route.OrganisationNew, Route.Organisations "" )

            else
                ( Copy.p l "Rediger " "Edit " ++ (Remote.toMaybe state.loaded |> Maybe.map (.organisation >> .name) |> Maybe.withDefault (Route.title l (Route.Organisation state.id)))
                , Route.Organisation state.id
                )
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink (Route.back l parent)
            ]
        , Layout.stack [ Layout.gap 4, Layout.id "organisation-form-body" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "organisation-form-region", RemoteView.loadingLabel (Copy.p l "Henter organisasjonen" "Loading the organisation"), RemoteView.settings settings ]
                state.loaded
                (\base ->
                    (case state.conflict of
                        Just theirs ->
                            conflictView settings base theirs state

                        Nothing ->
                            []
                    )
                        ++ [ formCard settings state ]
                )
            )
        ]


formCard : Settings -> State -> Html Msg
formCard settings state =
    let
        l =
            Settings.locale settings

        f =
            fields

        bound =
            Form.bind l FormMsg form state.form
    in
    Card.view []
        [ FormLayout.view [ FormLayout.id "organisation-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel (Copy.p l "Organisasjonen" "The organisation") ]
            [ Form.summary bound
            , Form.textInput bound f.name [ TextInput.settings settings ]
            , Form.textInput bound f.domain [ TextInput.hint (Copy.p l "Det som står etter @ i e-postadressene deres." "The part after @ in their email addresses."), TextInput.settings settings ]
            , Form.select bound f.plan (Remote.Loaded (List.map (\plan -> Select.option plan (Copy.planName l plan)) [ "standard", "business", "enterprise" ])) [ Select.settings settings ]
            , changeNote settings state
            , Form.moneyInput bound f.mrr [ MoneyInput.settings settings ]
            , Form.select bound
                f.manager
                (Remote.map (List.filter (\u -> u.active || Just u.id == Form.get f.manager state.form) >> List.map (\u -> Select.option u.id u.name)) state.managers)
                [ Select.clearable, Select.onRetry RetryManagers, Select.settings settings ]
            , Form.textArea bound f.notes [ TextArea.minRows 4, TextArea.settings settings ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                , Layout.spacer
                , Button.view
                    [ Button.primary, Button.submit, Button.id "organisation-submit", Button.loading (saving state), Button.settings settings ]
                    (if state.id == newId then
                        Copy.p l "Opprett organisasjonen" "Create organisation"

                     else
                        Copy.p l "Lagre endringene" "Save changes"
                    )
                ]
            ]
        ]


saving : State -> Bool
saving state =
    Submission.status (Form.submission state.form) == FormLayout.Submitting


changeNote : Settings -> State -> Html Msg
changeNote settings state =
    let
        l =
            Settings.locale settings
    in
    case state.change of
        Remote.Loaded change ->
            Alert.view
                [ Alert.id "organisation-plan-change"
                , Alert.tone
                    (if change.moved == 0 then
                        Theme.Info

                     else
                        Theme.Warning
                    )
                , Alert.settings settings
                ]
                (if change.moved == 0 then
                    Copy.p l "Ingen aktive saker får en annen SLA-avtale." "No active tickets will get another SLA plan."

                 else if change.moved == 1 then
                    Copy.p l "1 aktiv sak får en annen SLA-avtale, og fristene regnes ut på nytt." "1 active ticket will get another SLA plan, and its due times are worked out again."

                 else
                    Copy.p l
                        (String.fromInt change.moved ++ " aktive saker får en annen SLA-avtale, og fristene regnes ut på nytt.")
                        (String.fromInt change.moved ++ " active tickets will get another SLA plan, and their due times are worked out again.")
                )

        Remote.Failed _ ->
            Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ]
                (Copy.p l "Kunne ikke telle sakene som får en annen SLA-avtale. Du kan likevel lagre." "Could not count the tickets that will get another SLA plan. You can still save.")

        _ ->
            Html.text ""


conflictView : Settings -> Organisations.Detail -> Organisations.Detail -> State -> List (Html Msg)
conflictView settings base theirs state =
    let
        l =
            Settings.locale settings

        three =
            threeWays base theirs state
    in
    [ Alert.view [ Alert.tone Theme.Warning, Alert.title (Copy.p l "Noen andre har endret organisasjonen" "Someone else changed this organisation"), Alert.settings settings ]
        (Copy.p l "Noen andre har lagret organisasjonen mens du redigerte. Velg hva som skal gjelde." "Someone else saved this organisation while you were editing. Choose what to keep.")
    , ConflictResolver.view ConflictMsg
        [ ConflictResolver.onApply (\_ -> ApplyMerged)
        , ConflictResolver.saving (saving state)
        , ConflictResolver.settings settings
        ]
        { label = FormText.conflictLabel l
        , ids = conflictIds
        , fields =
            Remote.Loaded
                [ ConflictResolver.field FName (Copy.nameLabel l) three.name
                , ConflictResolver.field FDomain (Copy.domain l) three.domain
                , ConflictResolver.fieldWith (Copy.planName l) FPlan (Copy.plan l) three.plan
                , ConflictResolver.fieldWith (Money.toString l) FMrr "MRR" three.mrr
                , ConflictResolver.fieldWith (managerName l state) FManager (Copy.p l "Kundeansvarlig" "Account manager") three.manager
                , ConflictResolver.field FNotes (FormText.notesLabel l) three.notes
                ]
        }
        state.resolver
    ]
