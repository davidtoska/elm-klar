module Page.Admin.UserEdit exposing (Msg, State, init, open, overlays, update, view)

{-| One user (screen 28): name, role, availability, capacity and queues in a form, and
deactivate with the consequence the server counts ("2 active tickets return to their
queues unassigned"). Reactivating is one click. You cannot change your own role or
deactivate yourself: the server says so, and the page does not offer it.
-}

import Api
import Api.Admin as Admin
import Copy
import Copy.Names as Names
import Html exposing (Html)
import Html.Attributes
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.MultiSelect as MultiSelect
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Page.Password as Password
import Route


type alias Fields =
    { name : Form.Field String
    , role : Form.Field (Maybe String)
    , availability : Form.Field (Maybe String)
    , capacity : Form.Field (Maybe Float)
    , queues : Form.Field (List Int)
    }


type alias Values =
    { name : String, role : String, availability : String, capacity : Float, queues : List Int }


roles : List String
roles =
    [ "observer", "agent", "editor", "lead", "admin" ]


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "user" Fields Values
        |> Spec.with (Spec.text (Copy.p l "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.choice Ids.string (Copy.p l "Rolle" "Role") |> Spec.required |> Spec.serverKey "role")
        |> Spec.with (Spec.choice Ids.string (Copy.p l "Tilgjengelighet" "Availability") |> Spec.required |> Spec.serverKey "availability")
        |> Spec.with (Spec.number (Copy.p l "Kapasitet (saker)" "Capacity (tickets)") |> Spec.whole |> Spec.range 1 200 |> Spec.required |> Spec.serverKey "capacity")
        |> Spec.with (Spec.choices Ids.int (Copy.p l "Køer" "Queues") |> Spec.serverKey "queues")
        |> Spec.build


type alias State =
    { id : Int
    , form : Form.State ()
    , loaded : Remote Admin.Person
    , queues : Remote (List (Select.Option Int))
    , confirm : ConfirmDialog.State
    , notice : Maybe String
    , keys : KlarApi.Keys
    , forms : KlarApi.Keys
    , password : Password.State
    }


type Msg
    = Focused
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Admin.Saved)
    | GotPerson Int (Result Remote.Problem Admin.Person)
    | GotQueues (Result Remote.Problem (List { id : Int, name : String }))
    | AskDeactivate
    | ConfirmMsg ConfirmDialog.Msg
    | Deactivate
    | CancelDeactivate
    | Reactivate
    | Changed (KlarApi.Reply Admin.Saved)
    | PasswordMsg Password.Msg
    | Retry


init : KlarApi.Keys -> Locale -> State
init before l =
    let
        ( keys, part ) =
            Api.parts before
    in
    { id = 0
    , form = Form.init (form l)
    , loaded = Remote.NotAsked
    , queues = Remote.NotAsked
    , confirm = ConfirmDialog.init "deactivate-user"
    , notice = Nothing
    , keys = keys
    , forms = keys
    , password = Password.init (part "password")
    }


open : Locale -> Int -> State -> ( State, Cmd Msg )
open l id state =
    let
        fresh =
            init state.forms l |> Api.newKeys
    in
    ( { fresh | id = id, loaded = Remote.Loading, queues = Remote.Loading, password = Password.reopened state.password }
    , Cmd.batch
        [ Api.get l ("/api/users/" ++ String.fromInt id) Admin.person (GotPerson id)
        , Api.get l "/api/queues" Admin.queues GotQueues
        ]
    )


fill : Locale -> Admin.Person -> Form.State () -> Form.State ()
fill l p state =
    let
        f =
            Form.fields (form l)
    in
    state
        |> Form.set f.name p.name
        |> Form.set f.role (Just p.role)
        |> Form.set f.availability (Just p.availability)
        |> Form.set f.capacity (Just (toFloat p.capacity))
        |> Form.set f.queues (List.map .id p.queues)
        |> Form.setOptions f.queues (List.map (\q -> Select.option q.id q.name) p.queues)
        |> Form.markClean


{-| The third part is `True` when the session ended.
-}
update : Locale -> Msg -> State -> ( State, Cmd Msg, Bool )
update l msg state =
    case msg of
        Focused ->
            ( state, Cmd.none, False )

        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (form l) inner state.form
            in
            ( { state | form = next }, Cmd.map FormMsg cmd, False )

        Save ->
            let
                attempt =
                    Form.submit l (form l) state.form
            in
            case attempt.request of
                Nothing ->
                    ( { state | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )

                Just request ->
                    let
                        ( next, cmd ) =
                            put l (Just request.values) Nothing (Saved request.ticket) state
                    in
                    ( { next | form = attempt.state, notice = Nothing }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], False )

        Saved ticket reply ->
            let
                ( settled, result ) =
                    Api.settle reply state

                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Copy.p l "Brukeren er lagret." "User saved.") |> Result.mapError KlarApi.submissionError) (form l) settled.form
            in
            case result of
                Ok saved ->
                    ( { settled | form = fill l saved.person next, loaded = Remote.Loaded saved.person }, Cmd.map FormMsg cmd, False )

                Err error ->
                    ( { settled | form = next }, Cmd.map FormMsg cmd, KlarApi.sessionEnded error )

        GotPerson id result ->
            if id /= state.id then
                ( state, Cmd.none, False )

            else
                case result of
                    Ok person ->
                        ( { state | loaded = Remote.settle state.loaded (Ok person), form = fill l person state.form }, Cmd.none, False )

                    Err error ->
                        ( { state | loaded = Remote.settle state.loaded (Err error) }, Cmd.none, KlarApi.sessionEnded error )

        GotQueues (Ok queues) ->
            ( { state | queues = Remote.settle state.queues (Ok (List.map (\q -> Select.option q.id q.name) queues)) }, Cmd.none, False )

        GotQueues (Err error) ->
            ( { state | queues = Remote.settle state.queues (Err error) }, Cmd.none, KlarApi.sessionEnded error )

        AskDeactivate ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open "user-deactivate" state.confirm
            in
            ( { state | confirm = confirm }, Cmd.map ConfirmMsg cmd, False )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner state.confirm
            in
            ( { state | confirm = confirm }, Cmd.map ConfirmMsg cmd, False )

        Deactivate ->
            let
                ( next, cmd ) =
                    put l Nothing (Just False) Changed state
            in
            ( { next | confirm = ConfirmDialog.setBusy state.confirm }, cmd, False )

        CancelDeactivate ->
            if ConfirmDialog.isBusy state.confirm then
                ( state, Cmd.none, False )

            else
                let
                    ( closed, cmd ) =
                        ConfirmDialog.close state.confirm
                in
                ( { state | confirm = closed }, Cmd.map ConfirmMsg cmd, False )

        Reactivate ->
            let
                ( next, cmd ) =
                    put l Nothing (Just True) Changed state
            in
            ( next, cmd, False )

        Changed reply ->
            case Api.settle reply state of
                ( next, Ok saved ) ->
                    let
                        ( closed, cmd ) =
                            ConfirmDialog.close next.confirm
                    in
                    ( { next
                        | confirm = closed
                        , loaded = Remote.Loaded saved.person
                        , form = fill l saved.person next.form
                        , notice =
                            if saved.person.active then
                                Just (Copy.p l "Brukeren er aktiv igjen." "The user is active again.")

                            else
                                Just (returned l saved.unassigned)
                      }
                    , Cmd.batch
                        [ Cmd.map ConfirmMsg cmd
                        , Klar.focus
                            (if saved.person.active then
                                "user-deactivate"

                             else
                                "user-reactivate"
                            )
                            Focused
                        ]
                    , False
                    )

                ( next, Err error ) ->
                    ( { next | confirm = ConfirmDialog.setFailed error next.confirm }, Cmd.none, KlarApi.sessionEnded error )

        PasswordMsg inner ->
            let
                ( password, cmd, expired ) =
                    Password.update l (Password.Person state.id) inner state.password
            in
            ( { state | password = password }, Cmd.map PasswordMsg cmd, expired )

        Retry ->
            let
                ( next, cmd ) =
                    open l state.id state
            in
            ( next, cmd, False )


{-| `PUT /api/users/:id` with the form's values (or the loaded ones) and, to deactivate or
reactivate, the `active` flag.
-}
put : Locale -> Maybe Values -> Maybe Bool -> (KlarApi.Reply Admin.Saved -> Msg) -> State -> ( State, Cmd Msg )
put l values active receive state =
    case Remote.toMaybe state.loaded of
        Nothing ->
            ( state, Cmd.none )

        Just person ->
            let
                shown =
                    values
                        |> Maybe.withDefault
                            { name = person.name
                            , role = person.role
                            , availability = person.availability
                            , capacity = toFloat person.capacity
                            , queues = List.map .id person.queues
                            }
            in
            Api.write l
                { method = "PUT"
                , url = "/api/users/" ++ String.fromInt state.id
                , body =
                    [ ( "name", E.string shown.name )
                    , ( "role", E.string shown.role )
                    , ( "availability", E.string shown.availability )
                    , ( "capacity", E.int (round shown.capacity) )
                    , ( "queues", E.list E.int shown.queues )
                    , ( "version", E.int person.version )
                    ]
                        ++ (case active of
                                Just on ->
                                    [ ( "active", E.bool on ) ]

                                Nothing ->
                                    []
                           )
                        |> E.object
                        |> Just
                }
                Admin.saved
                receive
                state


returned : Locale -> Int -> String
returned l n =
    if n == 1 then
        Copy.p l "1 aktiv sak er gått tilbake til køen uten eier." "1 active ticket returned to its queue unassigned."

    else
        Copy.p l (String.fromInt n ++ " aktive saker er gått tilbake til køene uten eier.") (String.fromInt n ++ " active tickets returned to their queues unassigned.")


consequence : Locale -> Int -> String
consequence l n =
    if n == 1 then
        Copy.p l "1 aktiv sak går tilbake til køen uten eier" "1 active ticket returns to its queue unassigned"

    else
        Copy.p l (String.fromInt n ++ " aktive saker går tilbake til køene uten eier") (String.fromInt n ++ " active tickets return to their queues unassigned")


roleName : Locale -> String -> String
roleName l role =
    case role of
        "observer" ->
            Copy.p l "Observatør" "Observer"

        "editor" ->
            Copy.p l "Redaktør" "Editor"

        "lead" ->
            Copy.p l "Teamleder" "Team lead"

        "admin" ->
            Copy.p l "Administrator" "Administrator"

        _ ->
            "Agent"


view : Settings -> Int -> State -> Html Msg
view settings selfId state =
    let
        l =
            Settings.locale settings

        title =
            Remote.toMaybe state.loaded |> Maybe.map .name |> Maybe.withDefault (Copy.p l "Bruker" "User")
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = Route.href Route.Users, label = Copy.p l "Tilbake til brukere" "Back to users" }
            , PageHeader.badges
                (case Remote.toMaybe state.loaded of
                    Just p ->
                        [ if p.active then
                            Badge.status Theme.Success (Copy.p l "Aktiv" "Active")

                          else
                            Badge.status Theme.Neutral (Copy.p l "Deaktivert" "Deactivated")
                        ]

                    Nothing ->
                        []
                )
            ]
            :: RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "user-region", RemoteView.loadingLabel (Copy.p l "Laster bruker" "Loading user"), RemoteView.settings settings ]
                state.loaded
                (\person -> [ body settings selfId state person ])
        )


body : Settings -> Int -> State -> Admin.Person -> Html Msg
body settings selfId state person =
    let
        l =
            Settings.locale settings

        f =
            Form.fields (form l)

        bound =
            Form.bind l FormMsg (form l) state.form

        busy =
            Submission.status (Form.submission state.form) == FormLayout.Submitting

        self =
            person.id == selfId
    in
    Layout.stack [ Layout.gap 4 ]
        [ case state.notice of
            Just text ->
                Alert.view [ Alert.tone Theme.Success, Alert.id "user-notice", Alert.settings settings ] text

            Nothing ->
                Html.text ""
        , Card.view []
            [ FormLayout.view [ FormLayout.id "user-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel (Copy.p l "Bruker" "User") ]
                [ Form.summary bound
                , Form.textInput bound f.name [ TextInput.autofocus, TextInput.settings settings ]
                , Form.select bound f.role (Remote.Loaded (List.map (\r -> Select.option r (roleName l r)) roles)) [ Select.disabled self, Select.settings settings ]
                , Form.select bound f.availability (Remote.Loaded (List.map (\a -> Select.option a (Names.availability l a)) Names.availabilities)) [ Select.settings settings ]
                , Form.numberInput bound f.capacity [ NumberInput.settings settings ]
                , Form.multiSelect bound f.queues state.queues [ MultiSelect.settings settings ]
                , FormLayout.actions
                    [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                    , Layout.spacer
                    , Button.view [ Button.primary, Button.submit, Button.id "user-save", Button.loading busy, Button.settings settings ] (Copy.p l "Lagre" "Save")
                    ]
                ]
            ]
        , if self || not person.active then
            Html.text ""

          else
            Password.view settings (Password.Person person.id) state.password |> Html.map PasswordMsg
        , if self then
            Alert.view [ Alert.tone Theme.Info, Alert.settings settings ]
                (Copy.p l "Du kan ikke endre din egen rolle eller deaktivere deg selv." "You cannot change your own role or deactivate yourself.")

          else if person.active then
            Card.view [ Card.title (Copy.p l "Deaktiver" "Deactivate"), Card.headingLevel 2 ]
                [ Layout.stack [ Layout.gap 2 ]
                    [ Html.text (Copy.p l "En deaktivert bruker kan ikke logge inn, og sakene går tilbake til køene." "A deactivated user cannot sign in, and their tickets return to the queues.")
                    , Html.div [ Html.Attributes.id "user-open-count" ] [ Html.text (consequence l person.activeTickets) ]
                    , Layout.row [ Layout.gap 2 ]
                        [ Button.view [ Button.danger, Button.id "user-deactivate", Button.onClick AskDeactivate, Button.settings settings ] (Copy.p l "Deaktiver bruker" "Deactivate user") ]
                    ]
                ]

          else
            Layout.row [ Layout.gap 2 ]
                [ Button.view [ Button.secondary, Button.id "user-reactivate", Button.onClick Reactivate, Button.settings settings ] (Copy.p l "Aktiver igjen" "Reactivate") ]
        ]


overlays : Settings -> State -> List (Overlay Msg)
overlays settings state =
    let
        l =
            Settings.locale settings

        count =
            Remote.toMaybe state.loaded |> Maybe.map .activeTickets |> Maybe.withDefault 0
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (Copy.p l "Brukeren mister tilgangen med en gang." "The user loses access at once.")
        , ConfirmDialog.consequences [ consequence l count ]
        , ConfirmDialog.confirmLabel (Copy.p l "Deaktiver" "Deactivate")
        , ConfirmDialog.cancelLabel (Copy.p l "Avbryt" "Cancel")
        , ConfirmDialog.onConfirm Deactivate
        , ConfirmDialog.onCancel CancelDeactivate
        , ConfirmDialog.settings settings
        ]
        state.confirm
        (Copy.p l "Deaktivere brukeren?" "Deactivate this user?")
    ]
