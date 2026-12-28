module Page.EmployeeEdit exposing (Contact, ContactFields, Fields, Model, Msg, Values, form, init, isDirty, update, view)

{-| Edit personal details: the pattern for an edit form (README "Patterns").

  - One `Form.Spec` declaration, a constant, with a `label` per language; the
    language can change while the form is open.
  - Sections with `FormLayout.section`; the emergency contacts are `Spec.rows`
    (at most three); the bank account is a `masked` field (Norwegian account in
    Norway, IBAN elsewhere).
  - Fields of a group the viewer may not edit are not drawn; the fields only HR may
    change are drawn disabled with the reason as hint.
  - One write per press: a Save while a save is on its way does nothing, and the
    Idempotency-Key repeats for the same body.
  - 409: the current record is fetched and `ConflictResolver` shows the fields that
    differ; "Apply" fills the form with the merged values and saves at the new version.
  - The page model stays in `Pages` when the session ends, so the draft is still there
    after signing in again; `Main` keeps the `LeaveGuard` dirty mark from `isDirty`.

-}

import Api
import Api.Employee exposing (Detail)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy
import Copy.Employee as C
import Copy.Labels as Labels
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.MaskedInput as MaskedInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Page.NoAccess as NoAccess
import Page.PendingChanges as PendingChanges
import Route
import Ui



-- The declaration


type alias ContactFields =
    { name : Form.Field String
    , relation : Form.Field String
    , phone : Form.Field String
    }


type alias Contact =
    { name : String
    , relation : Maybe String
    , phone : String
    }


type alias Fields =
    { firstName : Form.Field String
    , lastName : Form.Field String
    , email : Form.Field String
    , phone : Form.Field String
    , privatePhone : Form.Field String
    , birthDate : Form.Field (Maybe Date)
    , address : Form.Field String
    , contacts : Form.Field (Form.Rows ContactFields)
    , bankNo : Form.Field (Maybe String)
    , bankIban : Form.Field (Maybe String)
    }


type alias Values =
    { firstName : String
    , lastName : String
    , email : String
    , phone : Maybe String
    , privatePhone : Maybe String
    , birthDate : Maybe Date
    , address : Maybe String
    , contacts : List Contact
    , bankNo : Maybe String
    , bankIban : Maybe String
    }


words : String -> String -> Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


contact : Form.Form () ContactFields Contact
contact =
    Spec.define "contact" ContactFields Contact
        |> Spec.with (Spec.text "Name" |> Spec.label (words "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text "Relation" |> Spec.label C.relation |> Spec.rules [ Validate.maxLength 40 ] |> Spec.serverKey "relation")
        |> Spec.with (Spec.text "Phone" |> Spec.label Copy.phone |> Spec.required |> Spec.serverKey "phone")
        |> Spec.build


form : Form.Form () Fields Values
form =
    Spec.define "employee" Fields Values
        |> Spec.with (Spec.text "First name" |> Spec.label Copy.firstName |> Spec.required |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "firstName")
        |> Spec.with (Spec.text "Last name" |> Spec.label Copy.lastName |> Spec.required |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "lastName")
        |> Spec.with (Spec.text "Email" |> Spec.label Copy.email |> Spec.required |> Spec.rules [ Validate.email ] |> Spec.serverKey "email")
        |> Spec.with (Spec.text "Phone" |> Spec.label Copy.phone |> Spec.serverKey "phone")
        |> Spec.with (Spec.text "Private phone" |> Spec.label C.privatePhone |> Spec.serverKey "privatePhone")
        |> Spec.with (Spec.date "Birth date" |> Spec.label Copy.birthDate |> Spec.serverKey "birthDate")
        |> Spec.with (Spec.text "Address" |> Spec.label Copy.address |> Spec.rules [ Validate.maxLength 200 ] |> Spec.serverKey "address")
        |> Spec.with (Spec.rows { label = "Emergency contacts", item = C.contactItem } contact |> Spec.label C.contacts |> Spec.atMost 3 |> Spec.serverKey "contacts" |> Spec.serverRowsFromOne)
        |> Spec.with (Spec.masked MaskedInput.norwegianBankAccount "Bank account" |> Spec.label C.bankAccount |> Spec.serverKey "bankAccount")
        |> Spec.with (Spec.masked MaskedInput.iban "IBAN" |> Spec.label (words "IBAN" "IBAN") |> Spec.serverKey "bankIban")
        |> Spec.build


fields : Fields
fields =
    Form.fields form



-- The model


type alias Model =
    { id : Int
    , source : Remote Detail
    , form : Form.State ()
    , keys : KlarApi.Keys
    , conflict : Maybe Conflict
    , resolver : ConflictResolver.State
    , pending : PendingChanges.Model
    }


{-| A save that met a newer version: what the user sent and what the server has now.
-}
type alias Conflict =
    { yours : Snapshot, theirs : Remote Detail }


type Msg
    = FormMsg Form.Msg
    | GotDetail (Result Remote.Problem Detail)
    | Save
    | Replied Submission.Ticket (KlarApi.Reply Detail)
    | GotTheirs (Result Remote.Problem Detail)
    | Reload
    | ResolverMsg ConflictResolver.Msg
    | ApplyMerge (List ( String, Maybe String ))
    | CancelMerge
    | NoOp
    | PendingMsg PendingChanges.Msg


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    ( { id = id
      , source = Remote.Loading
      , form = Form.init form
      , keys = Context.keys ctx "employee"
      , conflict = Nothing
      , resolver = ConflictResolver.init "employee-conflict"
      , pending = PendingChanges.init ctx
      }
    , Cmd.batch [ load ctx id GotDetail, Cmd.map PendingMsg (PendingChanges.load ctx id) ]
    )


load : Context -> Int -> (Result Remote.Problem Detail -> Msg) -> Cmd Msg
load ctx id toMsg =
    Api.get (Ui.lang ctx) ("/api/employees/" ++ String.fromInt id) Api.Employee.detailDecoder toMsg


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


norway : Detail -> Bool
norway d =
    d.country == "" || d.country == "NO"



-- Snapshots: the form's values as text, for the conflict view


{-| The edited fields as text, one per field id, the contacts as one summary line
each (the group is one field of the resolver).
-}
type alias Snapshot =
    { fieldsText : List ( String, String ), contacts : List ( String, String, String ) }


ofDetail : Detail -> Snapshot
ofDetail d =
    let
        text =
            Maybe.withDefault ""
    in
    { fieldsText =
        [ ( "firstName", d.employee.firstName )
        , ( "lastName", d.employee.lastName )
        , ( "email", d.employee.email )
        , ( "phone", d.employee.phone )
        , ( "privatePhone", text d.privatePhone )
        , ( "birthDate", text d.birthDate )
        , ( "address", text d.address )
        , ( "bankAccount", digits (text d.bankAccount) )
        ]
    , contacts = d.contacts |> Maybe.withDefault [] |> List.map (\c -> ( c.name, c.relation, c.phone ))
    }


ofForm : Detail -> Form.State () -> Snapshot
ofForm d state =
    let
        text f =
            String.trim (Form.get f state)
    in
    { fieldsText =
        [ ( "firstName", text fields.firstName )
        , ( "lastName", text fields.lastName )
        , ( "email", text fields.email )
        , ( "phone", text fields.phone )
        , ( "privatePhone", text fields.privatePhone )
        , ( "birthDate", Form.get fields.birthDate state |> Maybe.map Date.toIso |> Maybe.withDefault "" )
        , ( "address", text fields.address )
        , ( "bankAccount", Maybe.withDefault "" (Form.get (bankField d) state) )
        ]
    , contacts =
        Form.rowFields fields.contacts state
            |> List.map (\row -> ( text row.name, text row.relation, text row.phone ))
            |> List.filter (\( n, _, p ) -> n /= "" || p /= "")
    }


contactsSummary : Snapshot -> String
contactsSummary snap =
    snap.contacts
        |> List.map (\( n, r, p ) -> Labels.contact n r ++ " " ++ p)
        |> String.join "\n"


digits : String -> String
digits =
    String.filter (\c -> c /= '.' && c /= ' ')


bankField : Detail -> Form.Field (Maybe String)
bankField d =
    if norwegianAccount d then
        fields.bankNo

    else
        fields.bankIban


{-| A stored account of eleven digits is Norwegian whatever the country; an empty one
follows the country (Norway: a Norwegian account, elsewhere an IBAN).
-}
norwegianAccount : Detail -> Bool
norwegianAccount d =
    let
        stored =
            digits (Maybe.withDefault "" d.bankAccount)
    in
    if stored == "" then
        norway d

    else
        String.length stored == 11 && String.all Char.isDigit stored


fill : Detail -> Form.State () -> Form.State ()
fill d state =
    let
        snap =
            ofDetail d
    in
    fillSnapshot d snap state |> Form.markClean


fillSnapshot : Detail -> Snapshot -> Form.State () -> Form.State ()
fillSnapshot d snap state =
    let
        get key =
            snap.fieldsText |> List.filter (\( k, _ ) -> k == key) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""

        bank =
            get "bankAccount"
    in
    state
        |> Form.set fields.firstName (get "firstName")
        |> Form.set fields.lastName (get "lastName")
        |> Form.set fields.email (get "email")
        |> Form.set fields.phone (get "phone")
        |> Form.set fields.privatePhone (get "privatePhone")
        |> Form.set fields.birthDate (Date.fromIso (get "birthDate"))
        |> Form.set fields.address (get "address")
        |> Form.set (bankField d)
            (if bank == "" then
                Nothing

             else
                Just bank
            )
        |> Form.fillRows fields.contacts
            (\( n, r, p ) row -> Form.set row.name n >> Form.set row.relation r >> Form.set row.phone p)
            snap.contacts


{-| The body of a save: every drawn field, and the three contact places, empty
where there is no contact (the server removes those).
-}
body : Detail -> Int -> Values -> E.Value
body d version v =
    let
        text value =
            E.string (Maybe.withDefault "" value)

        contactPlace n =
            case List.drop (n - 1) v.contacts |> List.head of
                Just c ->
                    [ ( key n "name", E.string c.name ), ( key n "relation", text c.relation ), ( key n "phone", E.string c.phone ) ]

                Nothing ->
                    [ ( key n "name", E.string "" ), ( key n "relation", E.string "" ), ( key n "phone", E.string "" ) ]

        key n field =
            "contacts." ++ String.fromInt n ++ "." ++ field

        bank =
            if norwegianAccount d then
                v.bankNo |> Maybe.map formatNorwegian

            else
                v.bankIban

        hrFields =
            if d.access.personal == "edit" then
                [ ( "firstName", E.string v.firstName )
                , ( "lastName", E.string v.lastName )
                , ( "email", E.string v.email )
                , ( "birthDate", E.string (v.birthDate |> Maybe.map Date.toIso |> Maybe.withDefault "") )
                ]

            else
                []
    in
    E.object
        (hrFields
            ++ [ ( "phone", text v.phone )
               , ( "privatePhone", text v.privatePhone )
               , ( "address", text v.address )
               , ( "bankAccount", text bank )
               , ( "version", E.int version )
               ]
            ++ List.concatMap contactPlace [ 1, 2, 3 ]
        )


formatNorwegian : String -> String
formatNorwegian raw =
    let
        d =
            digits raw
    in
    if String.length d == 11 then
        String.left 4 d ++ "." ++ String.slice 4 6 d ++ "." ++ String.dropLeft 6 d

    else
        raw



-- Update


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, False )

        GotDetail result ->
            case result of
                Ok detail ->
                    ( { model | source = Remote.Loaded detail, conflict = Nothing, form = fill detail model.form }, Cmd.none, False )

                Err failure ->
                    ( { model | source = Remote.Failed failure }, Cmd.none, Ui.expired result )

        Reload ->
            ( { model | source = Remote.Loading }, load ctx model.id GotDetail, False )

        Save ->
            case Remote.toMaybe model.source of
                Just detail ->
                    save ctx detail detail.version model

                Nothing ->
                    ( model, Cmd.none, False )

        Replied ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                outcome =
                    result |> Result.map (\_ -> Ui.t ctx C.savedDetails) |> Result.mapError (chooseAbove ctx >> KlarApi.submissionError)

                ( state, cmd ) =
                    Form.finish ticket outcome form model.form
            in
            case result of
                Ok detail ->
                    ( { model | form = fill detail state, source = Remote.Loaded detail, keys = keys, conflict = Nothing }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Nav.pushUrl ctx.key (Route.toPath (Route.Employee detail.employee.id)) ]
                    , False
                    )

                Err failure ->
                    if isConflict failure then
                        case Remote.toMaybe model.source of
                            Just detail ->
                                ( { model
                                    | form = state
                                    , keys = keys
                                    , conflict = Just { yours = ofForm detail model.form, theirs = Remote.Loading }
                                    , resolver = ConflictResolver.reset model.resolver
                                  }
                                  -- the card stands above the form, and on a phone the button is far below it
                                , Cmd.batch [ Klar.focus "employee-conflict-said" NoOp, load ctx model.id GotTheirs ]
                                , False
                                )

                            Nothing ->
                                ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, False )

                    else
                        ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, Ui.expired result )

        GotTheirs result ->
            case model.conflict of
                Just conflict ->
                    ( { model | conflict = Just { conflict | theirs = Remote.settle conflict.theirs result } }, Cmd.none, Ui.expired result )

                Nothing ->
                    ( model, Cmd.none, False )

        ResolverMsg inner ->
            let
                ( resolver, cmd ) =
                    ConflictResolver.update inner model.resolver
            in
            ( { model | resolver = resolver }, Cmd.map ResolverMsg cmd, False )

        PendingMsg inner ->
            let
                ( pending, cmd, ended ) =
                    PendingChanges.update ctx model.id inner model.pending
            in
            ( { model | pending = pending }, Cmd.map PendingMsg cmd, ended )

        CancelMerge ->
            -- the card goes away: back to the button that opened it
            ( { model | conflict = Nothing }, Klar.focus "save-employee" NoOp, False )

        NoOp ->
            ( model, Cmd.none, False )

        ApplyMerge merged ->
            case ( model.conflict |> Maybe.andThen (.theirs >> Remote.toMaybe), model.conflict, Remote.toMaybe model.source ) of
                ( Just theirs, Just conflict, Just mine ) ->
                    let
                        value key =
                            merged |> List.filter (\( k, _ ) -> k == key) |> List.head |> Maybe.andThen Tuple.second |> Maybe.withDefault ""

                        theirSnap =
                            ofDetail theirs

                        contactsChosen =
                            if value "contacts" == contactsSummary conflict.yours then
                                conflict.yours.contacts

                            else
                                theirSnap.contacts

                        snap =
                            { fieldsText = List.map (\( k, _ ) -> ( k, value k )) theirSnap.fieldsText
                            , contacts = contactsChosen
                            }

                        filled =
                            { model | form = fillSnapshot mine snap model.form, conflict = Nothing }
                    in
                    let
                        ( next, cmd, ended ) =
                            save ctx mine theirs.version filled
                    in
                    -- the answer stands by the button of the form
                    ( next, Cmd.batch [ Klar.focus "save-employee" NoOp, cmd ], ended )

                _ ->
                    ( model, Cmd.none, False )


{-| By the button of a refused save: where the choice between the two versions is.
-}
chooseAbove : Context -> Remote.Problem -> Remote.Problem
chooseAbove ctx failure =
    if isConflict failure then
        Remote.withDetail (Ui.t ctx C.conflictAbove) failure

    else
        failure


{-| Somebody else saved first. A refused `Idempotency-Key` is a 409 as well, and is not.
-}
isConflict : Remote.Problem -> Bool
isConflict failure =
    KlarApi.code failure == "conflict"


{-| One write per press: nothing is sent while a save is on its way.
-}
save : Context -> Detail -> Int -> Model -> ( Model, Cmd Msg, Bool )
save ctx detail version model =
    if Submission.status (Form.submission model.form) == FormLayout.Submitting then
        ( model, Cmd.none, False )

    else
        let
            attempt =
                Form.submit (Ui.lang ctx) form model.form
        in
        case attempt.request of
            Just request ->
                let
                    payload =
                        body detail version request.values

                    ( keys, cmd ) =
                        Api.write (Ui.lang ctx)
                            { method = "PUT", url = "/api/employees/" ++ String.fromInt model.id, body = Just payload }
                            Api.Employee.detailDecoder
                            (Replied request.ticket)
                            model.keys
                in
                ( { model | form = attempt.state, keys = keys, conflict = Nothing }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ]
                , False
                )

            Nothing ->
                ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        backTo =
            Route.toPath (Route.Employee model.id)
    in
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title (Ui.t ctx C.editPersonal)
            , PageHeader.subtitle (Remote.toMaybe model.source |> Maybe.map (\d -> d.employee.firstName ++ " " ++ d.employee.lastName) |> Maybe.withDefault "")
            , PageHeader.backLink { href = backTo, label = Ui.t ctx Copy.back }
            ]
            :: RemoteView.view [ RemoteView.id "employee-form", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                model.source
                (\detail ->
                    if Api.Employee.canEdit detail then
                        [ conflictView ctx model detail, formView ctx model detail backTo ]

                    else
                        [ NoAccess.view ctx.settings "personal.editAll" ]
                )
        )


conflictView : Context -> Model -> Detail -> Html Msg
conflictView ctx model base =
    case model.conflict of
        Nothing ->
            Html.text ""

        Just conflict ->
            let
                baseSnap =
                    ofDetail base

                field key label theirs =
                    ConflictResolver.field key
                        label
                        { base = lookup key baseSnap
                        , yours = lookup key conflict.yours
                        , theirs = Maybe.andThen (lookup key) theirs
                        }

                lookup key snap =
                    if key == "contacts" then
                        Just (contactsSummary snap)

                    else
                        snap.fieldsText |> List.filter (\( k, _ ) -> k == key) |> List.head |> Maybe.map Tuple.second

                l =
                    Ui.lang ctx

                labels =
                    [ ( "firstName", Copy.firstName l )
                    , ( "lastName", Copy.lastName l )
                    , ( "email", Copy.email l )
                    , ( "phone", Copy.phone l )
                    , ( "privatePhone", C.privatePhone l )
                    , ( "birthDate", Copy.birthDate l )
                    , ( "address", Copy.address l )
                    , ( "bankAccount", C.bankAccount l )
                    , ( "contacts", C.contacts l )
                    ]

                theirSnap =
                    Remote.map ofDetail conflict.theirs
            in
            Card.view [ Card.title (Ui.t ctx C.conflictTitle), Card.id "employee-conflict-card" ]
                [ Layout.stack [ Layout.gap 4 ]
                    [ Ui.landing "employee-conflict-said" [ Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.settings ctx.settings ] (Ui.t ctx C.conflictLead) ]
                    , ConflictResolver.view ResolverMsg
                        [ ConflictResolver.onApply ApplyMerge
                        , ConflictResolver.onRetry Reload
                        , ConflictResolver.saving (Submission.status (Form.submission model.form) == FormLayout.Submitting)
                        , ConflictResolver.settings ctx.settings
                        ]
                        { label = Ui.t ctx C.conflictTitle
                        , ids = Ids.string
                        , fields = Remote.map (\snap -> List.map (\( key, label ) -> field key label (Just snap)) labels) theirSnap
                        }
                        model.resolver
                    , Button.view [ Button.secondary, Button.small, Button.onClick CancelMerge, Button.settings ctx.settings ] (Ui.t ctx C.cancelEdit)
                    ]
                ]


formView : Context -> Model -> Detail -> String -> Html Msg
formView ctx model detail backTo =
    let
        t =
            Ui.t ctx

        v =
            Form.bind (Ui.lang ctx) FormMsg form model.form

        hrOnly =
            not (ctx.can "personal.editAll")

        hrHint =
            if hrOnly then
                [ TextInput.hint (Ui.pick ctx "Bare HR kan endre dette." "Only HR can change this.") ]

            else
                []

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        rows =
            Form.rowFields fields.contacts model.form
    in
    FormLayout.view [ FormLayout.id "employee", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
        [ Form.summary v
        , FormLayout.section (t C.sectionContact)
            (t Copy.formPersonalHint)
            [ FormLayout.grid 2
                [ Form.textInput v fields.firstName ([ TextInput.disabled hrOnly, TextInput.autocomplete "off", TextInput.settings ctx.settings ] ++ hrHint)
                , Form.textInput v fields.lastName ([ TextInput.disabled hrOnly, TextInput.settings ctx.settings ] ++ hrHint)
                , Form.textInput v fields.email ([ TextInput.email, TextInput.disabled hrOnly, TextInput.settings ctx.settings ] ++ hrHint)
                , Form.textInput v fields.phone [ TextInput.settings ctx.settings ]
                , Form.textInput v fields.privatePhone [ TextInput.settings ctx.settings ]
                , Form.datePicker v fields.birthDate [ DatePicker.disabled hrOnly, DatePicker.settings ctx.settings ]
                ]
            ]
        , FormLayout.section (t C.sectionHome)
            ""
            [ Form.textInput v fields.address [ TextInput.settings ctx.settings ] ]
        , FormLayout.section (t C.contacts)
            (t C.contactsHint)
            (List.indexedMap
                (\i row ->
                    FormLayout.grid 4
                        [ Form.textInput v row.name [ TextInput.settings ctx.settings ]
                        , Form.textInput v row.relation [ TextInput.settings ctx.settings ]
                        , Form.textInput v row.phone [ TextInput.settings ctx.settings ]
                        , Form.removeRow v fields.contacts i [ Button.settings ctx.settings ]
                        ]
                )
                rows
                ++ [ if List.isEmpty rows then
                        Text.muted (t C.noContacts)

                     else
                        Html.text ""
                   , Form.addRow v fields.contacts [ Button.icon Icon.plus, Button.settings ctx.settings ] (t C.addContact)
                   ]
            )
        , FormLayout.section (t C.sectionBank)
            (t C.bankHint)
            [ FormLayout.grid 2
                [ Form.maskedInput v (bankField detail) [ MaskedInput.settings ctx.settings ]
                , DescriptionList.view [ DescriptionList.settings ctx.settings ] [ DescriptionList.text (t C.nationalId) (detail.nationalId |> Maybe.withDefault "-") ]
                ]
            , Layout.stack [] (List.map (Html.map PendingMsg) (PendingChanges.view ctx [ "bank" ] model.pending))
            ]
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.href (Link.internal backTo), Button.settings ctx.settings ] (t Copy.cancel)
            , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "save-employee", Button.loading saving, Button.settings ctx.settings ] (t Copy.save)
            ]
        ]
