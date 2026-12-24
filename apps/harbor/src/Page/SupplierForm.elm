module Page.SupplierForm exposing (Exit(..), Model, Msg, Values, fill, form, init, isDirty, update, view)

{-| The supplier form (screen 45, H30): `#/{org}/suppliers/new` and `#/{org}/suppliers/{id}/edit`,
after the product form's pattern: one command, a 422 lands on its field, a 409 keeps what was typed
and compares it with the stored version.
-}

import Api exposing (Failure)
import Api.Records exposing (Outcome)
import Api.Sourcing as Sourcing exposing (Supplier)
import Context exposing (Context)
import Copy.Sourcing as T
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Text as Text
import Route


type alias Fields =
    { title : Form.Field String
    , currency : Form.Field (Maybe String)
    , leadDays : Form.Field (Maybe Float)
    , minOrder : Form.Field (Maybe Float)
    , contact : Form.Field String
    , email : Form.Field String
    , phone : Form.Field String
    }


type alias Values =
    { title : String, currency : String, leadDays : Float, minOrder : Float, contact : Maybe String, email : Maybe String, phone : Maybe String }


form : Form.Form () Fields Values
form =
    Spec.define "supplier" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label T.name |> Spec.serverKey "title" |> Spec.required)
        |> Spec.with (Spec.choice Ids.string "Currency" |> Spec.label T.currency |> Spec.serverKey "currency" |> Spec.initial (Just "NOK") |> Spec.required)
        |> Spec.with (Spec.number "Lead time" |> Spec.label T.leadDays |> Spec.serverKey "leadDays" |> Spec.whole |> Spec.range 0 365 |> Spec.required)
        |> Spec.with (Spec.number "Minimum order" |> Spec.label T.minOrder |> Spec.serverKey "minOrder" |> Spec.whole |> Spec.range 1 1000000 |> Spec.initial (Just 1) |> Spec.required)
        |> Spec.with (Spec.text "Contact" |> Spec.label T.contact |> Spec.serverKey "contact")
        |> Spec.with (Spec.text "Email" |> Spec.label T.email |> Spec.serverKey "email")
        |> Spec.with (Spec.text "Phone" |> Spec.label T.phone |> Spec.serverKey "phone")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


fill : Values -> Form.State () -> Form.State ()
fill values state =
    state
        |> Form.set fields.title values.title
        |> Form.set fields.currency (Just values.currency)
        |> Form.set fields.leadDays (Just values.leadDays)
        |> Form.set fields.minOrder (Just values.minOrder)
        |> Form.set fields.contact (Maybe.withDefault "" values.contact)
        |> Form.set fields.email (Maybe.withDefault "" values.email)
        |> Form.set fields.phone (Maybe.withDefault "" values.phone)


fromSupplier : Supplier -> Form.State ()
fromSupplier s =
    fill { title = s.title, currency = s.currency, leadDays = toFloat s.leadDays, minOrder = toFloat s.minOrder, contact = Just s.contact, email = Just s.email, phone = Just s.phone } (Form.init form)
        |> Form.markClean


type alias Model =
    { id : String
    , form : Form.State ()
    , base : Remote Supplier
    , latest : Remote Supplier
    , conflict : ConflictResolver.State
    , pending : Maybe { ticket : Submission.Ticket, values : Values }
    , key : String
    , sequence : Int
    , revision : Int
    }


type Msg
    = FormMsg Form.Msg
    | Loaded (Result Failure Supplier)
    | Save
    | Saved (Result Failure Outcome)
    | GotLatest (Result Failure Supplier)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( String, Maybe String ))


type Exit
    = SavedSupplier String
    | Unauthenticated Failure


{-| `id` is "" for a new supplier. `key` starts the command ids and is new for every visit.
-}
init : (String -> String) -> String -> String -> ( Model, Cmd Msg )
init scope key id =
    ( { id = id
      , form = Form.init form
      , base =
            if id == "" then
                Remote.NotAsked

            else
                Remote.Loading
      , latest = Remote.NotAsked
      , conflict = ConflictResolver.init "supplier-conflict"
      , pending = Nothing
      , key = key
      , sequence = 0
      , revision = 0
      }
    , if id == "" then
        Cmd.none

      else
        load scope id Loaded
    )


load : (String -> String) -> String -> (Result Failure Supplier -> Msg) -> Cmd Msg
load scope id toMsg =
    Api.get (scope ("suppliers/" ++ id)) Sourcing.supplierDecoder toMsg


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Maybe Exit )
update ctx scope msg model =
    case msg of
        FormMsg inner ->
            Form.update form inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, Nothing ))

        Loaded (Ok supplier) ->
            ( { model | base = Remote.Loaded supplier, revision = supplier.revision, form = fromSupplier supplier }, Cmd.none, Nothing )

        Loaded (Err failure) ->
            ( { model | base = Remote.Failed (Api.failureProblem failure) }, Cmd.none, unauthenticated failure )

        Save ->
            let
                attempt =
                    Form.submit ctx.locale form model.form
            in
            case attempt.request of
                Just request ->
                    ( { model | form = attempt.state, pending = Just request }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Sourcing.send scope
                            "suppliers"
                            { key = String.join "-" [ model.key, model.id, String.fromInt model.sequence ]
                            , id = model.id
                            , revision = model.revision
                            , fields = List.map (\part -> ( part.key, part.typed request.values )) parts
                            }
                            Saved
                        ]
                    , Nothing
                    )

                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

        Saved result ->
            case model.pending of
                Just request ->
                    let
                        ( state, cmd ) =
                            Form.finish request.ticket (result |> Result.map (\_ -> T.saved ctx.locale) |> Result.mapError (Api.toSubmission ctx.locale)) form model.form

                        next =
                            { model | form = state, pending = Nothing }
                    in
                    case result of
                        Ok outcome ->
                            ( { next | form = Form.markClean state }, Cmd.map FormMsg cmd, Just (SavedSupplier outcome.record) )

                        Err failure ->
                            if failure.status == 0 then
                                -- A lost answer keeps the command id, so Try again sends the same command.
                                ( next, Cmd.map FormMsg cmd, Nothing )

                            else if failure.status == 409 && model.id /= "" then
                                ( { next | sequence = model.sequence + 1, latest = Remote.Loading }, Cmd.batch [ Cmd.map FormMsg cmd, load scope model.id GotLatest ], Nothing )

                            else
                                ( { next | sequence = model.sequence + 1 }, Cmd.map FormMsg cmd, unauthenticated failure )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        GotLatest result ->
            ( { model | latest = Remote.settle model.latest (Result.mapError Api.failureProblem result) }, Cmd.none, Nothing )

        ConflictMsg inner ->
            ConflictResolver.update inner model.conflict |> (\( c, cmd ) -> ( { model | conflict = c }, Cmd.map ConflictMsg cmd, Nothing ))

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model
                        | form = List.foldl choose model.form choices
                        , base = Remote.Loaded theirs
                        , revision = theirs.revision
                        , latest = Remote.NotAsked
                        , conflict = ConflictResolver.reset model.conflict
                      }
                    , Cmd.none
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )


unauthenticated : Failure -> Maybe Exit
unauthenticated failure =
    if failure.status == 401 then
        Just (Unauthenticated failure)

    else
        Nothing


{-| Every field once, as text: how it is sent, how the stored supplier has it, how the form has it
and how a chosen text goes back in. The keys are the server's.
-}
type alias Part =
    { key : String
    , label : Context -> String
    , typed : Values -> String
    , stored : Supplier -> String
    , get : Form.State () -> String
    , set : String -> Form.State () -> Form.State ()
    }


parts : List Part
parts =
    let
        text key label typed stored field =
            Part key (.locale >> label) typed stored (Form.get field) (Form.set field)

        number key label typed stored field =
            Part key
                (.locale >> label)
                (typed >> round >> String.fromInt)
                (stored >> String.fromInt)
                (Form.get field >> Maybe.map (round >> String.fromInt) >> Maybe.withDefault "")
                (String.toFloat >> Form.set field)
    in
    [ text "title" T.name .title .title fields.title
    , Part "currency" (.locale >> T.currency) .currency .currency (Form.get fields.currency >> Maybe.withDefault "") (Just >> Form.set fields.currency)
    , number "leadDays" T.leadDays .leadDays .leadDays fields.leadDays
    , number "minOrder" T.minOrder .minOrder .minOrder fields.minOrder
    , text "contact" T.contact (.contact >> Maybe.withDefault "") .contact fields.contact
    , text "email" T.email (.email >> Maybe.withDefault "") .email fields.email
    , text "phone" T.phone (.phone >> Maybe.withDefault "") .phone fields.phone
    ]


choose : ( String, Maybe String ) -> Form.State () -> Form.State ()
choose ( key, chosen ) state =
    parts |> List.filter (\part -> part.key == key) |> List.foldl (\part -> part.set (Maybe.withDefault "" chosen)) state


conflictFields : Context -> Model -> Supplier -> List (ConflictResolver.Field String)
conflictFields ctx model theirs =
    List.map
        (\part ->
            ConflictResolver.field part.key
                (part.label ctx)
                { base = Remote.toMaybe model.base |> Maybe.map part.stored, yours = Just (part.get model.form), theirs = Just (part.stored theirs) }
        )
        parts


view : Context -> (Msg -> msg) -> Model -> Html msg
view ctx toMsg model =
    let
        locale =
            ctx.locale

        org =
            ctx.user.actor.org

        ( back, title ) =
            if model.id == "" then
                ( Route.forKind org "suppliers", T.newSupplier locale )

            else
                ( Route.forRecord org "suppliers" model.id, T.editSupplier locale )
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink
                { href = Route.href back
                , label =
                    if model.id == "" then
                        T.suppliers locale

                    else
                        Remote.toMaybe model.base |> Maybe.map .title |> Maybe.withDefault (T.loadingSupplier locale)
                }
            ]
        , if model.latest == Remote.NotAsked then
            Html.text ""

          else
            Card.view [ Card.title (T.changedMeanwhile locale), Card.id "supplier-conflict-card" ]
                [ Text.paragraph (T.theirsKept locale)
                , ConflictResolver.view (ConflictMsg >> toMsg)
                    [ ConflictResolver.onApply (Merged >> toMsg), ConflictResolver.settings ctx.settings ]
                    { label = T.changedMeanwhile locale, ids = Ids.string, fields = Remote.map (conflictFields ctx model) model.latest }
                    model.conflict
                ]
        , if model.id == "" then
            formView ctx toMsg back model

          else
            Layout.stack [] (RemoteView.view [ RemoteView.id "supplier-form-load", RemoteView.settings ctx.settings ] model.base (\_ -> [ formView ctx toMsg back model ]))
        ]


formView : Context -> (Msg -> msg) -> Route.Route -> Model -> Html msg
formView ctx toMsg back model =
    let
        locale =
            ctx.locale

        v =
            Form.bind locale (FormMsg >> toMsg) form model.form
    in
    FormLayout.view [ FormLayout.onSubmit (toMsg Save), FormLayout.settings ctx.settings ]
        [ Form.summary v
        , FormLayout.section (T.terms locale)
            ""
            [ FormLayout.grid 2
                [ Form.textInput v fields.title []
                , Form.select v fields.currency (Remote.Loaded (List.map (\c -> Select.option c c) [ "NOK", "EUR" ])) []
                , Form.numberInput v fields.leadDays []
                , Form.numberInput v fields.minOrder []
                , Form.textInput v fields.contact []
                , Form.textInput v fields.email []
                , Form.textInput v fields.phone []
                ]
            ]
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry (toMsg Save), FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Button.view [ Button.primary, Button.id "supplier-save", Button.submit, Button.settings ctx.settings ] (T.save locale)
            , Button.view [ Button.secondary, Button.href (Link.internal (Route.href back)), Button.settings ctx.settings ] (T.cancel locale)
            ]
        ]
