module Page.ServiceForm exposing (Model, Msg, Values, fill, form, init, update, view)

{-| Screen 5: a new service (`/services/new`) or an edited one (`/services/:key/edit`), on
`Klar.Form` with one `Spec`. The server's field problems (a taken key, a loop of dependencies)
come back through `Api.toSubmission`; an edit sends the version it was loaded at.
-}

import Api
import Api.Catalogue as Catalogue exposing (ServiceDetail)
import Context exposing (Context, Out(..))
import Copy
import Copy.Catalogue as Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Button as Button
import Klar.ConflictResolver as Conflict
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.MultiSelect as MultiSelect
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Merge
import Route
import Teams
import Url



-- THE DECLARATION


type alias Fields =
    { key : Form.Field String
    , name : Form.Field String
    , kind : Form.Field (Maybe String)
    , tier : Form.Field (Maybe Int)
    , team : Form.Field (Maybe String)
    , language : Form.Field String
    , description : Form.Field String
    , runbookUrl : Form.Field String
    , repo : Form.Field String
    , tags : Form.Field (List String)
    , dependsOn : Form.Field (List String)
    }


type alias Values =
    { key : String
    , name : String
    , kind : String
    , tier : Int
    , team : String
    , language : Maybe String
    , description : Maybe String
    , runbookUrl : Maybe String
    , repo : Maybe String
    , tags : List String
    , dependsOn : List String
    }


form : Form.Form () Fields Values
form =
    Spec.define "service" Fields Values
        |> Spec.with (Spec.text "Key" |> Spec.label (named "Key" "Nøkkel") |> Spec.required |> Spec.rules [ Validate.minLength 3, Validate.maxLength 40 ] |> Spec.serverKey "key")
        |> Spec.with (Spec.text "Name" |> Spec.label (named "Name" "Navn") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.choice Ids.string "Kind" |> Spec.label (named "Kind" "Type") |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.choice Ids.int "Tier" |> Spec.label (named "Tier" "Nivå") |> Spec.required |> Spec.serverKey "tier")
        |> Spec.with (Spec.choice Ids.string "Team" |> Spec.label (named "Team" "Team") |> Spec.required |> Spec.serverKey "teamKey")
        |> Spec.with (Spec.text "Language" |> Spec.label (named "Language" "Språk") |> Spec.rules [ Validate.maxLength 40 ] |> Spec.serverKey "language")
        |> Spec.with (Spec.text "Description" |> Spec.label (named "Description" "Beskrivelse") |> Spec.rules [ Validate.maxLength 2000 ] |> Spec.serverKey "description")
        |> Spec.with (Spec.text "Runbook" |> Spec.label (named "Runbook" "Driftshåndbok") |> Spec.rules [ Validate.maxLength 300 ] |> Spec.serverKey "runbookUrl")
        |> Spec.with (Spec.text "Repository" |> Spec.label (named "Repository" "Kodelager") |> Spec.rules [ Validate.maxLength 300 ] |> Spec.serverKey "repo")
        |> Spec.with (Spec.tags "Tags" |> Spec.label (named "Tags" "Etiketter") |> Spec.atMost 10 |> Spec.serverKey "tags")
        |> Spec.with (Spec.choices Ids.string "Depends on" |> Spec.label (named "Depends on" "Avhenger av") |> Spec.atMost 40 |> Spec.serverKey "dependsOn")
        |> Spec.build


named : String -> String -> Locale -> String
named en nb locale =
    Locale.pick locale { en = en, nb = nb }


fields : Fields
fields =
    Form.fields form


{-| Loads a record into the form; `Form.Check.roundTrip` proves it against `form`.
-}
fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.key v.key
        |> Form.set fields.name v.name
        |> Form.set fields.kind (Just v.kind)
        |> Form.set fields.tier (Just v.tier)
        |> Form.set fields.team (Just v.team)
        |> Form.set fields.language (Maybe.withDefault "" v.language)
        |> Form.set fields.description (Maybe.withDefault "" v.description)
        |> Form.set fields.runbookUrl (Maybe.withDefault "" v.runbookUrl)
        |> Form.set fields.repo (Maybe.withDefault "" v.repo)
        |> Form.set fields.tags v.tags
        |> Form.set fields.dependsOn v.dependsOn


fromDetail : ServiceDetail -> Values
fromDetail d =
    let
        text s =
            if String.isEmpty s then
                Nothing

            else
                Just s
    in
    { key = d.row.key
    , name = d.row.name
    , kind = d.row.kind
    , tier = d.row.tier
    , team = d.row.team.key
    , language = text d.row.language
    , description = text d.description
    , runbookUrl = text d.runbookUrl
    , repo = text d.repo
    , tags = d.row.tags
    , dependsOn = List.map .key d.dependsOn
    }



-- THE MODEL


type alias Model =
    { editing : Maybe String
    , form : Form.State ()
    , loaded : Remote ()
    , version : Int
    , modes : Dict String ( String, Bool )
    , services : Remote (List (Select.Option String))
    , counter : Int
    , base : Maybe Values
    , conflict : Maybe ServiceDetail
    , resolver : Conflict.State
    }


type Msg
    = FormMsg Form.Msg
    | GotService String (Result Api.Failure ServiceDetail)
    | GotServices String (Result Api.Failure (ServerList.Answer Catalogue.ServiceRow))
    | Retry
    | RetryServices
    | Save
    | Replied Submission.Ticket String (Result Api.Failure ServiceDetail)
    | Cancel
    | ConflictMsg Conflict.Msg
    | ConflictShown
    | Merged


init : Context -> Maybe String -> ( Model, Cmd Msg, List Out )
init ctx editing =
    let
        l =
            Settings.locale ctx.settings

        blank =
            Form.init form
    in
    ( { editing = editing
      , form =
            case ( editing, ctx.user.teams ) of
                ( Nothing, first :: _ ) ->
                    Form.set fields.team (Just first.key) blank |> Form.markClean

                _ ->
                    blank
      , loaded =
            if editing == Nothing then
                Remote.Loaded ()

            else
                Remote.Loading
      , version = 0
      , modes = Dict.empty
      , services = Remote.Loading
      , counter = 0
      , base = Nothing
      , conflict = Nothing
      , resolver = Conflict.init "service-conflict"
      }
    , Cmd.batch
        [ searchServices l ""
        , Maybe.map (load ctx) editing |> Maybe.withDefault Cmd.none
        ]
    , []
    )


{-| The server does the searching for the depends-on field: the first 20 matches of the text.
-}
searchServices : Locale -> String -> Cmd Msg
searchServices l q =
    Api.get l
        (Catalogue.pickerUrl q)
        (Catalogue.answerDecoder Catalogue.serviceRowDecoder)
        (GotServices q)


load : Context -> String -> Cmd Msg
load ctx key =
    Api.get (Settings.locale ctx.settings) ("/services/" ++ key) Catalogue.serviceDecoder (GotService key)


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
            if Form.query fields.dependsOn state /= Form.query fields.dependsOn model.form then
                ( { model | form = state, services = Remote.refresh model.services }
                , Cmd.batch [ Cmd.map FormMsg cmd, searchServices l (Form.query fields.dependsOn state) ]
                , []
                )

            else
                ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        GotService key result ->
            case ( result, model.editing == Just key ) of
                ( _, False ) ->
                    ( model, Cmd.none, [] )

                ( Ok d, True ) ->
                    ( { model
                        | loaded = Remote.Loaded ()
                        , form = Form.init form |> fill (fromDetail d) |> Form.setOptions fields.dependsOn (dependencies d) |> Form.markClean
                        , version = d.row.version
                        , base = Just (fromDetail d)
                        , modes = modesOf d
                      }
                    , Cmd.none
                    , []
                    )

                ( Err failure, True ) ->
                    failed failure ( { model | loaded = Remote.Failed (Api.toProblem failure) }, Cmd.none, [] )

        GotServices q result ->
            if q /= Form.query fields.dependsOn model.form then
                -- an answer to a text that is no longer in the box
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok answer ->
                        ( { model | services = Remote.Loaded (List.map (\r -> Select.option r.key r.name) answer.rows) }, Cmd.none, [] )

                    Err failure ->
                        failed failure ( { model | services = Remote.Failed (Api.toProblem failure) }, Cmd.none, [] )

        Retry ->
            ( { model | loaded = Remote.Loading }, Maybe.map (load ctx) model.editing |> Maybe.withDefault Cmd.none, [] )

        RetryServices ->
            ( { model | services = Remote.refresh model.services }, searchServices l (Form.query fields.dependsOn model.form), [] )

        Save ->
            let
                attempt =
                    Form.submit l form model.form

                key =
                    ctx.keySeed ++ "-service-" ++ String.fromInt model.counter
            in
            ( { model | form = attempt.state, counter = model.counter + 1 }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Maybe.map (\request -> send ctx model key request.ticket request.values) attempt.request |> Maybe.withDefault Cmd.none
                ]
            , []
            )

        Replied ticket key result ->
            case result of
                Ok saved ->
                    let
                        ( state, cmd ) =
                            Form.finish ticket (Ok (pick l "Saved." "Lagret.")) form model.form
                    in
                    ( { model | form = state, version = saved.row.version }
                    , Cmd.map FormMsg cmd
                    , [ Notify Theme.Success (pick l ("Saved " ++ saved.row.name ++ ".") ("Lagret " ++ saved.row.name ++ ".")), Go (Route.Service key) ]
                    )

                Err failure ->
                    let
                        ( state, cmd ) =
                            Form.finish ticket (Err (Api.toSubmission failure)) form model.form
                    in
                    case ( failure.code, Maybe.andThen (D.decodeValue Catalogue.serviceDecoder >> Result.toMaybe) failure.current ) of
                        ( "conflict", Just theirs ) ->
                            ( { model | form = state, conflict = Just theirs, resolver = Conflict.reset model.resolver }
                            , Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "service-conflict" ConflictShown ]
                            , []
                            )

                        _ ->
                            failed failure ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        ConflictMsg inner ->
            let
                ( resolver, cmd ) =
                    Conflict.update inner model.resolver
            in
            ( { model | resolver = resolver }, Cmd.map ConflictMsg cmd, [] )

        ConflictShown ->
            ( model, Cmd.none, [] )

        Merged ->
            case model.conflict of
                Just theirs ->
                    -- how a service depends on another is not in this form: it is the latest version's
                    update ctx
                        Save
                        { model
                            | form = Merge.take model.resolver (compared l model) model.form
                            , version = theirs.row.version
                            , base = Just (fromDetail theirs)
                            , modes = modesOf theirs
                            , conflict = Nothing
                        }

                Nothing ->
                    ( model, Cmd.none, [] )

        Cancel ->
            ( model, Cmd.none, [ Go (Maybe.map Route.Service model.editing |> Maybe.withDefault Route.Services) ] )


{-| The fields of the conflict that is open.
-}
compared : Locale -> Model -> List Merge.Part
compared l model =
    case ( model.base, model.conflict, Result.toMaybe (Form.toValues l form model.form) ) of
        ( Just base, Just theirs, Just yours ) ->
            let
                optional =
                    Maybe.withDefault ""

                part toText id en nb get set =
                    Merge.field { base = base, yours = yours, theirs = fromDetail theirs } toText ( id, pick l en nb ) get set
            in
            [ part identity "name" "Name" "Navn" .name (Form.set fields.name)
            , part (Copy.kindName l) "kind" "Kind" "Type" .kind (Just >> Form.set fields.kind)
            , part (Copy.tierName l) "tier" "Tier" "Nivå" .tier (Just >> Form.set fields.tier)
            , part identity "team" "Team" "Team" .team (Just >> Form.set fields.team)
            , part optional "language" "Language" "Språk" .language (optional >> Form.set fields.language)
            , part optional "description" "Description" "Beskrivelse" .description (optional >> Form.set fields.description)
            , part optional "runbookUrl" "Runbook" "Driftshåndbok" .runbookUrl (optional >> Form.set fields.runbookUrl)
            , part optional "repo" "Repository" "Kodelager" .repo (optional >> Form.set fields.repo)
            , part (String.join ", ") "tags" "Tags" "Etiketter" .tags (Form.set fields.tags)
            , part (String.join ", ") "dependsOn" "Depends on" "Avhenger av" .dependsOn (dependsOn theirs)
            ]

        _ ->
            []


{-| The winning dependencies, with the names of those only the latest version has.
-}
dependsOn : ServiceDetail -> List String -> Form.State () -> Form.State ()
dependsOn theirs keys state =
    if keys == List.map .key theirs.dependsOn then
        Form.setOptions fields.dependsOn (dependencies theirs) state

    else
        Form.set fields.dependsOn keys state


dependencies : ServiceDetail -> List (Select.Option String)
dependencies d =
    List.map (\dep -> Select.option dep.key dep.name) d.dependsOn


{-| How the service depends on each of the others: the mode, and whether it goes down with it.
-}
modesOf : ServiceDetail -> Dict String ( String, Bool )
modesOf d =
    Dict.fromList (List.map (\dep -> ( dep.key, ( dep.mode, dep.critical ) )) d.dependsOn)


failed : Api.Failure -> ( Model, Cmd Msg, List Out ) -> ( Model, Cmd Msg, List Out )
failed failure ( model, cmd, outs ) =
    if Api.endsSession failure then
        ( model, cmd, outs ++ [ SessionEnded ] )

    else
        ( model, cmd, outs )


send : Context -> Model -> String -> Submission.Ticket -> Values -> Cmd Msg
send ctx model idempotency ticket v =
    let
        optional =
            Maybe.withDefault ""

        dependency key =
            let
                ( mode, critical ) =
                    Dict.get key model.modes |> Maybe.withDefault ( "sync", False )
            in
            E.object [ ( "key", E.string key ), ( "mode", E.string mode ), ( "critical", E.bool critical ) ]

        body =
            E.object
                [ ( "key", E.string v.key )
                , ( "name", E.string v.name )
                , ( "kind", E.string v.kind )
                , ( "tier", E.int v.tier )
                , ( "teamKey", E.string v.team )
                , ( "language", E.string (optional v.language) )
                , ( "description", E.string (optional v.description) )
                , ( "runbookUrl", E.string (optional v.runbookUrl) )
                , ( "repo", E.string (optional v.repo) )
                , ( "tags", E.list E.string v.tags )
                , ( "dependsOn", E.list dependency v.dependsOn )
                , ( "version", E.int model.version )
                ]

        ( method, path ) =
            case model.editing of
                Just key ->
                    ( "PUT", "/services/" ++ key )

                Nothing ->
                    ( "POST", "/services" )
    in
    Api.send (Settings.locale ctx.settings) method path idempotency (Just body) Catalogue.serviceDecoder (Replied ticket v.key)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }



-- THE VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        title =
            case model.editing of
                Just key ->
                    pick l ("Edit " ++ key) ("Endre " ++ key)

                Nothing ->
                    pick l "New service" "Ny tjeneste"
    in
    { header =
        PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink
                (case model.editing of
                    Just key ->
                        { href = Route.href (Route.Service key), label = key }

                    Nothing ->
                        { href = Route.href Route.Services, label = Copy.breadcrumbServices l }
                )
            ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "service-form-load", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.loaded
                (\() ->
                    let
                        refusal =
                            model.base
                                |> Maybe.andThen (.team >> Teams.byKey ctx)
                                |> Maybe.andThen (\team -> onlyIf (not (Teams.owns ctx team.id)) (Teams.notYours ctx team.name))
                    in
                    case ( refusal, model.conflict ) of
                        ( Just notice, _ ) ->
                            [ notice ]

                        ( Nothing, Just _ ) ->
                            [ Conflict.view ConflictMsg
                                [ Conflict.onApply (\_ -> Merged), Conflict.settings ctx.settings ]
                                { label = pick l "Someone else saved this service first. Choose what to keep." "Noen andre lagret denne tjenesten først. Velg hva som skal beholdes."
                                , ids = Ids.string
                                , fields = Remote.Loaded (Merge.fields (compared l model))
                                }
                                model.resolver
                            , formView ctx model
                            ]

                        ( Nothing, Nothing ) ->
                            [ formView ctx model ]
                )
            )
    , overlays = []
    }


onlyIf : Bool -> a -> Maybe a
onlyIf yes value =
    if yes then
        Just value

    else
        Nothing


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
            List.map (\t -> Select.option t.key t.name) ctx.teams

        kinds =
            List.map (\k -> Select.option k (Copy.kindName l k)) [ "service", "datastore", "queue", "external" ]

        tiers =
            List.map (\n -> Select.option n (Copy.tierName l n)) [ 1, 2, 3 ]
    in
    FormLayout.view [ FormLayout.id "service-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
        [ Form.summary v
        , FormLayout.section (pick l "The service" "Tjenesten")
            (pick l "What it is and who owns it." "Hva den er og hvem som eier den.")
            [ FormLayout.grid 2
                [ Form.textInput v fields.key [ TextInput.readOnly (model.editing /= Nothing), TextInput.hint (pick l "Lowercase letters, digits and hyphens; it cannot change later." "Små bokstaver, sifre og bindestreker; kan ikke endres senere.") ]
                , Form.textInput v fields.name []
                , Form.select v fields.kind (Remote.Loaded kinds) []
                , Form.select v fields.tier (Remote.Loaded tiers) []
                , Form.select v fields.team (Remote.Loaded teams) []
                , Form.textInput v fields.language []
                , FormLayout.fullRow (Form.textArea v fields.description [ TextArea.rows 3 ])
                ]
            ]
        , FormLayout.section (pick l "Links and relations" "Lenker og relasjoner")
            (pick l "Where to read more, its tags and what it calls." "Hvor man leser mer, etikettene og hva den kaller.")
            [ FormLayout.grid 2
                [ Form.textInput v fields.runbookUrl []
                , Form.textInput v fields.repo []
                , FormLayout.fullRow (Form.tagInput v fields.tags [])
                , FormLayout.fullRow (Form.multiSelect v fields.dependsOn (Remote.map (List.filter (\o -> Just (Select.optionValue o) /= model.editing)) model.services) [ MultiSelect.serverSearch, MultiSelect.onRetry RetryServices ])
                ]
            ]
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.onClick Cancel, Button.settings ctx.settings ] (pick l "Cancel" "Avbryt")
            , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "service-save", Button.settings ctx.settings ] (pick l "Save" "Lagre")
            ]
        ]
