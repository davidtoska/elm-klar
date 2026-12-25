module Page.CustomerForm exposing (Fields, Msg, Out(..), State, Target(..), Values, fillCustomer, fillValues, form, init, isDirty, open, update, view)

{-| The customer form (screen 10), as a page (`/customers/new`, `/customers/:id/edit`) and
as the "New customer" dialog of the ticket form. The server's message per field (the
duplicate email lands on the email field), one Idempotency-Key per attempt, and the
`version` of the record: a 409 opens the `ConflictResolver` beside the form with the base
(what was loaded), yours (the form) and theirs (the server's `current`); applying the merge
saves again with the new version.
-}

import Api
import Copy
import Copy.CustomerForm as Text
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
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Url.Builder as Builder


type Target
    = New
    | Edit Int


type Out
    = Stay
    | Expired
    | Done Api.Customer
    | Cancelled


type alias Fields =
    { name : Form.Field String
    , email : Form.Field String
    , phone : Form.Field String
    , org : Form.Field (Maybe Int)
    , language : Form.Field (Maybe String)
    , notes : Form.Field String
    , blocked : Form.Field Bool
    }


type alias Values =
    { name : String
    , email : String
    , phone : Maybe String
    , org : Int
    , language : String
    , notes : Maybe String
    , blocked : Bool
    }


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "customer" Fields Values
        |> Spec.with (Spec.text (Text.nameLabel l) |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text (Text.emailLabel l) |> Spec.required |> Spec.rules [ Validate.email ] |> Spec.serverKey "email")
        |> Spec.with (Spec.text (Text.phoneLabel l) |> Spec.rules [ Validate.maxLength 40 ] |> Spec.serverKey "phone")
        |> Spec.with (Spec.choice Ids.int (Text.organisationLabel l) |> Spec.required |> Spec.serverKey "orgId")
        |> Spec.with (Spec.choice Ids.string (Text.languageLabel l) |> Spec.required |> Spec.initial (Just "en") |> Spec.serverKey "language")
        |> Spec.with (Spec.text (Text.notesLabel l) |> Spec.rules [ Validate.maxLength 2000 ] |> Spec.serverKey "notes")
        |> Spec.with (Spec.toggle (Text.blockedLabel l) |> Spec.serverKey "blocked")
        |> Spec.build


fields : Locale -> Fields
fields l =
    Form.fields (form l)


{-| Put values into a form: how a loaded record, and a test, fill it.
-}
fillValues : Locale -> Values -> Form.State () -> Form.State ()
fillValues l values state =
    let
        f =
            fields l
    in
    state
        |> Form.set f.name values.name
        |> Form.set f.email values.email
        |> Form.set f.phone (Maybe.withDefault "" values.phone)
        |> Form.set f.org (Just values.org)
        |> Form.set f.language (Just values.language)
        |> Form.set f.notes (Maybe.withDefault "" values.notes)
        |> Form.set f.blocked values.blocked


fillCustomer : Locale -> Api.Customer -> Form.State () -> Form.State ()
fillCustomer l c state =
    fillValues l
        { name = c.name
        , email = c.email
        , phone = Just c.phone
        , org = c.orgId
        , language = c.language
        , notes = Just c.notes
        , blocked = c.blocked
        }
        state
        |> Form.setOption (fields l).org (Select.option c.orgId c.org)
        |> Form.markClean


type CField
    = FName
    | FEmail
    | FPhone
    | FOrg
    | FLanguage
    | FNotes
    | FBlocked


conflictIds : Ids CField
conflictIds =
    Ids.list conflictKey [ FName, FEmail, FPhone, FOrg, FLanguage, FNotes, FBlocked ]


conflictKey : CField -> String
conflictKey field =
    case field of
        FName ->
            "name"

        FEmail ->
            "email"

        FPhone ->
            "phone"

        FOrg ->
            "org"

        FLanguage ->
            "language"

        FNotes ->
            "notes"

        FBlocked ->
            "blocked"


type alias State =
    { form : Form.State ()
    , target : Maybe Target
    , loaded : Remote Api.Customer
    , orgs : Remote (List (Select.Option Int))
    , search : String
    , knownOrgs : List ( Int, String )
    , conflict : Maybe Api.Customer
    , resolver : ConflictResolver.State
    , key : Maybe String
    , writes : Int
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Api.Customer)
    | GotCustomer Int (Result Api.Failure Api.Customer)
    | GotOrgs String (Result Api.Failure (Api.Page Api.Organisation))
    | ConflictMsg ConflictResolver.Msg
    | ApplyMerged
    | Focused
    | Cancel
    | Retry


init : Locale -> State
init l =
    { form = Form.init (form l)
    , target = Nothing
    , loaded = Remote.NotAsked
    , orgs = Remote.NotAsked
    , search = ""
    , knownOrgs = []
    , conflict = Nothing
    , resolver = ConflictResolver.init "customer-conflict"
    , key = Nothing
    , writes = 0
    }


isDirty : State -> Bool
isDirty state =
    Form.isDirty state.form


{-| Open the form for a target. A dirty form for the same target is kept as it is: after the
session ended and the person signed in again, the draft is still there.
-}
open : Locale -> Target -> State -> ( State, Cmd Msg )
open l target state =
    if state.target == Just target && isDirty state then
        ( state, searchOrgs l state.search )

    else
        let
            fresh =
                init l

            base =
                { fresh | target = Just target, orgs = Remote.Loading, writes = state.writes }
        in
        case target of
            New ->
                ( base, searchOrgs l "" )

            Edit id ->
                ( { base | loaded = Remote.Loading }
                , Cmd.batch [ searchOrgs l "", Api.get l ("/api/customers/" ++ String.fromInt id) Api.customer (GotCustomer id) ]
                )


searchOrgs : Locale -> String -> Cmd Msg
searchOrgs l query =
    Api.get l
        (Builder.absolute [ "api", "organisations" ] [ Builder.string "q" query, Builder.int "pageSize" 20, Builder.string "sort" "name" ])
        (Api.page Api.organisation)
        (GotOrgs query)


update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l seed msg state =
    let
        f =
            fields l
    in
    case msg of
        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (form l) inner state.form

                query =
                    Form.query f.org next
            in
            if query /= Form.query f.org state.form then
                ( { state | form = next, key = Nothing, search = query, orgs = Remote.refresh state.orgs }
                , Cmd.batch [ Cmd.map FormMsg cmd, searchOrgs l query ]
                , Stay
                )

            else
                ( { state | form = next, key = Nothing }, Cmd.map FormMsg cmd, Stay )

        Save ->
            let
                attempt =
                    Form.submit l (form l) state.form
            in
            case attempt.request of
                Nothing ->
                    ( { state | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Stay )

                Just request ->
                    let
                        ( key, writes ) =
                            case state.key of
                                Just existing ->
                                    ( existing, state.writes )

                                Nothing ->
                                    ( seed ++ "-cust-" ++ String.fromInt (state.writes + 1), state.writes + 1 )

                        version =
                            Remote.toMaybe state.loaded |> Maybe.map .version |> Maybe.withDefault 0

                        ( method, path ) =
                            case state.target of
                                Just (Edit id) ->
                                    ( "PUT", "/api/customers/" ++ String.fromInt id )

                                _ ->
                                    ( "POST", "/api/customers" )
                    in
                    ( { state | form = attempt.state, key = Just key, writes = writes }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.write l method key path (encode version request.values) Api.customer (Saved request.ticket)
                        ]
                    , Stay
                    )

        Saved ticket result ->
            let
                created =
                    state.target == Just New

                done =
                    if created then
                        Text.customerCreated l

                    else
                        Text.customerSaved l

                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> done) |> Result.mapError Api.toSubmission) (form l) state.form
            in
            case result of
                Ok customer ->
                    ( { state | form = Form.markClean next, key = Nothing, conflict = Nothing }, Cmd.map FormMsg cmd, Done customer )

                Err error ->
                    ( { state
                        | form = next
                        , conflict =
                            if error.status == 409 then
                                Remote.extension "current" Api.customer error.problem

                            else
                                state.conflict
                      }
                    , -- The question stands above the form: it has the focus.
                      if error.status == 409 then
                        Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "customer-conflict" Focused ]

                      else
                        Cmd.map FormMsg cmd
                    , expired error
                    )

        GotCustomer id result ->
            if state.target /= Just (Edit id) then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Ok customer ->
                        ( { state | loaded = Remote.settle state.loaded (Ok customer), form = fillCustomer l customer state.form }, Cmd.none, Stay )

                    Err error ->
                        ( { state | loaded = Remote.settle state.loaded (Err error.problem) }, Cmd.none, expired error )

        GotOrgs query result ->
            if query /= state.search then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Ok page ->
                        ( { state | knownOrgs = List.map (\o -> ( o.id, o.name )) page.items ++ state.knownOrgs, orgs = Remote.settle state.orgs (Ok (List.map (\o -> Select.option o.id o.name |> Select.withDescription o.domain) page.items)) }, Cmd.none, Stay )

                    Err error ->
                        ( { state | orgs = Remote.settle state.orgs (Err error.problem) }, Cmd.none, expired error )

        Focused ->
            ( state, Cmd.none, Stay )

        ConflictMsg inner ->
            let
                ( resolver, cmd ) =
                    ConflictResolver.update inner state.resolver
            in
            ( { state | resolver = resolver }, Cmd.map ConflictMsg cmd, Stay )

        ApplyMerged ->
            case ( Remote.toMaybe state.loaded, state.conflict ) of
                ( Just base, Just theirs ) ->
                    let
                        merged =
                            applyMerge l base theirs state

                        next =
                            { state
                                | form = merged
                                , loaded = Remote.Loaded theirs
                                , conflict = Nothing
                                , resolver = ConflictResolver.reset state.resolver
                                , key = Nothing
                            }
                    in
                    update l seed Save next

                _ ->
                    ( state, Cmd.none, Stay )

        Cancel ->
            ( state, Cmd.none, Cancelled )

        Retry ->
            case state.target of
                Just target ->
                    let
                        ( next, cmd ) =
                            open l target { state | target = Nothing }
                    in
                    ( { next | form = state.form }, cmd, Stay )

                Nothing ->
                    ( state, Cmd.none, Stay )


expired : Api.Failure -> Out
expired error =
    if Remote.kind error.problem == Remote.unauthorized then
        Expired

    else
        Stay


encode : Int -> Values -> E.Value
encode version values =
    E.object
        [ ( "name", E.string values.name )
        , ( "email", E.string values.email )
        , ( "phone", E.string (Maybe.withDefault "" values.phone) )
        , ( "orgId", E.int values.org )
        , ( "language", E.string values.language )
        , ( "notes", E.string (Maybe.withDefault "" values.notes) )
        , ( "blocked", E.bool values.blocked )
        , ( "version", E.int version )
        ]



-- CONFLICT


yesNo : Locale -> Bool -> String
yesNo l value =
    if value then
        Text.yes l

    else
        Text.no l


orgVersion : State -> Api.Customer -> Api.Customer -> Locale -> Maybe ( Int, String )
orgVersion state base theirs l =
    Form.get (fields l).org state.form
        |> Maybe.map
            (\id ->
                if id == base.orgId then
                    ( id, base.org )

                else if id == theirs.orgId then
                    ( id, theirs.org )

                else
                    ( id
                    , List.filter (\( known, _ ) -> known == id) state.knownOrgs
                        |> List.head
                        |> Maybe.map Tuple.second
                        |> Maybe.withDefault (String.fromInt id)
                    )
            )


conflictFields : Locale -> Api.Customer -> Api.Customer -> State -> List (ConflictResolver.Field CField)
conflictFields l base theirs state =
    let
        f =
            fields l

        text id label get yours =
            ConflictResolver.field id label { base = Just (get base), yours = Just yours, theirs = Just (get theirs) }
    in
    [ text FName (Text.nameLabel l) .name (Form.get f.name state.form)
    , text FEmail (Text.emailLabel l) .email (Form.get f.email state.form)
    , text FPhone (Text.phoneLabel l) .phone (Form.get f.phone state.form)
    , ConflictResolver.fieldWith Tuple.second
        FOrg
        (Text.organisationLabel l)
        { base = Just ( base.orgId, base.org ), yours = orgVersion state base theirs l, theirs = Just ( theirs.orgId, theirs.org ) }
    , ConflictResolver.fieldWith (Text.languageName l)
        FLanguage
        (Text.languageLabel l)
        { base = Just base.language, yours = Form.get f.language state.form, theirs = Just theirs.language }
    , text FNotes (Text.notesLabel l) .notes (Form.get f.notes state.form)
    , ConflictResolver.fieldWith (yesNo l)
        FBlocked
        (Text.blockedLabel l)
        { base = Just base.blocked, yours = Just (Form.get f.blocked state.form), theirs = Just theirs.blocked }
    ]


applyMerge : Locale -> Api.Customer -> Api.Customer -> State -> Form.State ()
applyMerge l base theirs state =
    let
        f =
            fields l

        text id get yours set draft =
            case ConflictResolver.resolvedValue conflictIds identity id { base = Just (get base), yours = Just yours, theirs = Just (get theirs) } state.resolver of
                Just winner ->
                    set (Maybe.withDefault "" winner) draft

                Nothing ->
                    draft
    in
    state.form
        |> text FName .name (Form.get f.name state.form) (Form.set f.name)
        |> text FEmail .email (Form.get f.email state.form) (Form.set f.email)
        |> text FPhone .phone (Form.get f.phone state.form) (Form.set f.phone)
        |> text FNotes .notes (Form.get f.notes state.form) (Form.set f.notes)
        |> (\draft ->
                case
                    ConflictResolver.resolvedValue conflictIds
                        Tuple.second
                        FOrg
                        { base = Just ( base.orgId, base.org ), yours = orgVersion state base theirs l, theirs = Just ( theirs.orgId, theirs.org ) }
                        state.resolver
                of
                    Just (Just ( id, name )) ->
                        Form.setOption f.org (Select.option id name) draft

                    _ ->
                        draft
           )
        |> (\draft ->
                case
                    ConflictResolver.resolvedValue conflictIds
                        (Text.languageName l)
                        FLanguage
                        { base = Just base.language, yours = Form.get f.language state.form, theirs = Just theirs.language }
                        state.resolver
                of
                    Just winner ->
                        Form.set f.language winner draft

                    Nothing ->
                        draft
           )
        |> (\draft ->
                case
                    ConflictResolver.resolvedValue conflictIds
                        (yesNo l)
                        FBlocked
                        { base = Just base.blocked, yours = Just (Form.get f.blocked state.form), theirs = Just theirs.blocked }
                        state.resolver
                of
                    Just winner ->
                        Form.set f.blocked (Maybe.withDefault False winner) draft

                    Nothing ->
                        draft
           )



-- VIEW


{-| The whole page: header, then the form (an edit waits for the record). `dialog` draws the
form alone with a Cancel button, for the ticket form's "New customer" dialog.
-}
view : Settings -> { canBlock : Bool, dialog : Bool } -> State -> Html Msg
view settings options state =
    let
        l =
            Settings.locale settings

        title =
            case state.target of
                Just (Edit _) ->
                    Text.editCustomerTitle l

                _ ->
                    Text.newCustomerTitle l

        back =
            case state.target of
                Just (Edit id) ->
                    Route.back l (Route.Customer id)

                _ ->
                    Route.back l (Route.Customers "")

        body =
            formBody settings options state
    in
    if options.dialog then
        Layout.stack [ Layout.gap 3 ] body

    else
        Layout.stack [ Layout.gap 4 ]
            [ PageHeader.view [ PageHeader.title title, PageHeader.backLink back ]
            , Layout.stack [ Layout.gap 4, Layout.id "customer-form-body" ] body
            ]


formBody : Settings -> { canBlock : Bool, dialog : Bool } -> State -> List (Html Msg)
formBody settings options state =
    let
        l =
            Settings.locale settings
    in
    case state.target of
        Just (Edit _) ->
            RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "customer-form-region", RemoteView.loadingLabel (Text.loadingCustomer l), RemoteView.settings settings ]
                state.loaded
                (\_ -> [ formCard settings options state ])

        _ ->
            [ formCard settings options state ]


formCard : Settings -> { canBlock : Bool, dialog : Bool } -> State -> Html Msg
formCard settings options state =
    let
        l =
            Settings.locale settings

        f =
            fields l

        bound =
            Form.bind l FormMsg (form l) state.form

        busy =
            Submission.status (Form.submission state.form) == FormLayout.Submitting

        editing =
            case state.target of
                Just (Edit _) ->
                    True

                _ ->
                    False

        conflictView =
            case ( Remote.toMaybe state.loaded, state.conflict ) of
                ( Just base, Just theirs ) ->
                    [ Alert.view [ Alert.tone Theme.Warning, Alert.title (Text.conflictTitle l), Alert.settings settings ] (Text.conflictBody l)
                    , ConflictResolver.view ConflictMsg
                        [ ConflictResolver.onApply (\_ -> ApplyMerged)
                        , ConflictResolver.saving busy
                        , ConflictResolver.settings settings
                        ]
                        { label = Text.conflictLabel l, ids = conflictIds, fields = Remote.Loaded (conflictFields l base theirs state) }
                        state.resolver
                    ]

                _ ->
                    []
    in
    Layout.stack [ Layout.gap 4 ]
        (conflictView
            ++ [ Card.view []
                    [ FormLayout.view [ FormLayout.id "customer-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel (Text.newCustomerTitle l) ]
                        [ Form.summary bound
                        , Form.textInput bound f.name [ TextInput.autofocus, TextInput.settings settings ]
                        , Form.textInput bound f.email [ TextInput.settings settings ]
                        , Form.textInput bound f.phone [ TextInput.settings settings ]
                        , Form.select bound f.org state.orgs [ Select.serverSearch, Select.searchPlaceholder (Text.orgSearchPlaceholder l), Select.settings settings ]
                        , Form.select bound f.language (Remote.Loaded (List.map (\code -> Select.option code (Text.languageName l code)) [ "en", "nb" ])) [ Select.settings settings ]
                        , Form.textArea bound f.notes [ TextArea.minRows 3, TextArea.settings settings ]
                        , if options.canBlock then
                            Form.switch bound f.blocked [ Switch.hint (Text.blockedHint l), Switch.settings settings ]

                          else
                            Html.text ""
                        , FormLayout.actions
                            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                            , Layout.spacer
                            , if options.dialog then
                                Button.view [ Button.secondary, Button.id "customer-cancel", Button.onClick Cancel, Button.settings settings ] (Text.cancel l)

                              else
                                Html.text ""
                            , Button.view
                                [ Button.primary, Button.submit, Button.id "customer-submit", Button.loading busy, Button.settings settings ]
                                (if editing then
                                    Text.saveCustomer l

                                 else
                                    Text.createCustomer l
                                )
                            ]
                        ]
                    ]
               ]
        )
