module Page.Admin.Queues exposing (Msg, State, init, open, overlays, update, view)

{-| The queues (screen 30): every queue with its members and open tickets. "New queue" and
"Edit" open a drawer with the name, the description, the restricted switch and the members in a
`Transfer`. Saving is two writes, one after the other: the queue (which answers its
id and
version), then the members when they changed.
-}

import Api
import Api.Admin as Admin
import Copy
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Transfer as Transfer
import Klar.Validate as Validate


type alias Fields =
    { name : Form.Field String
    , description : Form.Field String
    , restricted : Form.Field Bool
    , members : Form.Field (List Int)
    }


type alias Values =
    { name : String, description : Maybe String, restricted : Bool, members : List Int }


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "queue" Fields Values
        |> Spec.with (Spec.text (Copy.p l "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text (Copy.p l "Beskrivelse" "Description") |> Spec.rules [ Validate.maxLength 200 ] |> Spec.serverKey "description")
        |> Spec.with (Spec.toggle (Copy.p l "Begrenset kø" "Restricted queue") |> Spec.serverKey "restricted")
        |> Spec.with (Spec.choices Ids.int (Copy.p l "Medlemmer" "Members") |> Spec.serverKey "userIds")
        |> Spec.build


type alias State =
    { table : Table.State Int
    , queues : Remote (List Admin.Queue)
    , people : Remote (List (Select.Option Int))
    , drawer : Drawer.State
    , form : Form.State ()
    , editing : Maybe Admin.Queue
    , notice : Maybe String
    , keys : KlarApi.Keys
    , forms : KlarApi.Keys
    }


type Msg
    = TableMsg Table.Msg
    | GotQueues (Result Remote.Problem (List Admin.Queue))
    | GotPeople (Result Remote.Problem (List { id : Int, name : String }))
    | New
    | Edit Admin.Queue
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Save
    | SavedQueue Submission.Ticket Values (KlarApi.Reply Admin.Queue)
    | SavedMembers Submission.Ticket (KlarApi.Reply Admin.Queue)
    | Cancel
    | DismissNotice
    | Retry


init : KlarApi.Keys -> Locale -> State
init keys l =
    { table = Table.init "queues"
    , queues = Remote.NotAsked
    , people = Remote.NotAsked
    , drawer = Drawer.init "queue-drawer"
    , form = Form.init (form l)
    , editing = Nothing
    , notice = Nothing
    , keys = keys
    , forms = keys
    }


open : Locale -> State -> ( State, Cmd Msg )
open l state =
    ( { state | queues = Remote.refresh state.queues, people = Remote.refresh state.people, notice = Nothing }
    , Cmd.batch
        [ Api.get l "/api/queues" Admin.queueList GotQueues
        , Api.get l "/api/users" Admin.activePeople GotPeople
        ]
    )


fill : Locale -> Admin.Queue -> Form.State () -> Form.State ()
fill l q state =
    let
        f =
            Form.fields (form l)
    in
    state
        |> Form.set f.name q.name
        |> Form.set f.description q.description
        |> Form.set f.restricted q.restricted
        |> Form.set f.members q.members
        |> Form.markClean


{-| The third part is `True` when the session ended.
-}
update : Locale -> Msg -> State -> ( State, Cmd Msg, Bool )
update l msg state =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.table
            in
            ( { state | table = table }, Cmd.map TableMsg cmd, False )

        GotQueues (Ok queues) ->
            ( { state | queues = Remote.settle state.queues (Ok queues) }, Cmd.none, False )

        GotQueues (Err error) ->
            ( { state | queues = Remote.settle state.queues (Err error) }, Cmd.none, KlarApi.sessionEnded error )

        GotPeople (Ok people) ->
            ( { state | people = Remote.settle state.people (Ok (List.map (\p -> Select.option p.id p.name) people)) }, Cmd.none, False )

        GotPeople (Err error) ->
            ( { state | people = Remote.settle state.people (Err error) }, Cmd.none, KlarApi.sessionEnded error )

        New ->
            edit l "queue-new" { id = 0, name = "", description = "", open = 0, restricted = False, version = 0, members = [] } state

        Edit queue ->
            edit l ("queue-edit-" ++ String.fromInt queue.id) queue state

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner state.drawer
            in
            ( { state | drawer = drawer }, Cmd.map DrawerMsg cmd, False )

        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (form l) inner state.form
            in
            ( { state | form = next }, Cmd.map FormMsg cmd, False )

        Save ->
            case state.editing of
                Nothing ->
                    ( state, Cmd.none, False )

                Just queue ->
                    let
                        attempt =
                            Form.submit l (form l) state.form
                    in
                    case attempt.request of
                        Nothing ->
                            ( { state | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )

                        Just request ->
                            let
                                v =
                                    request.values

                                body =
                                    E.object
                                        [ ( "name", E.string v.name )
                                        , ( "description", E.string (Maybe.withDefault "" v.description) )
                                        , ( "restricted", E.bool v.restricted )
                                        , ( "version", E.int queue.version )
                                        ]

                                ( next, cmd ) =
                                    Api.write l
                                        (if queue.id == 0 then
                                            { method = "POST", url = "/api/queues", body = Just body }

                                         else
                                            { method = "PUT", url = "/api/queues/" ++ String.fromInt queue.id, body = Just body }
                                        )
                                        Admin.queue
                                        (SavedQueue request.ticket v)
                                        state
                            in
                            ( { next | form = attempt.state }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], False )

        SavedQueue ticket values reply ->
            case Api.settle reply state of
                ( settled, Ok queue ) ->
                    if List.sort values.members == List.sort queue.members then
                        done l ticket queue settled

                    else
                        let
                            ( next, cmd ) =
                                Api.write l
                                    { method = "PUT"
                                    , url = "/api/queues/" ++ String.fromInt queue.id ++ "/members"
                                    , body = Just (E.object [ ( "userIds", E.list E.int values.members ), ( "version", E.int queue.version ) ])
                                    }
                                    Admin.queue
                                    (SavedMembers ticket)
                                    settled
                        in
                        -- A new queue is in the list from here: when its members are refused, Save tries them again.
                        ( { next | editing = Just queue, queues = Remote.map (upsert queue) next.queues }, cmd, False )

                ( settled, Err error ) ->
                    fail l ticket error settled

        SavedMembers ticket reply ->
            case Api.settle reply state of
                ( settled, Ok queue ) ->
                    done l ticket queue settled

                ( settled, Err error ) ->
                    fail l ticket error settled

        Cancel ->
            let
                ( drawer, cmd ) =
                    Drawer.close state.drawer
            in
            ( { state | drawer = drawer }, Cmd.map DrawerMsg cmd, False )

        DismissNotice ->
            ( { state | notice = Nothing }, Cmd.none, False )

        Retry ->
            let
                ( next, cmd ) =
                    open l state
            in
            ( next, cmd, False )


edit : Locale -> String -> Admin.Queue -> State -> ( State, Cmd Msg, Bool )
edit l opener queue state =
    let
        ( drawer, cmd ) =
            Drawer.open opener state.drawer
    in
    ( Api.newKeys { state | drawer = drawer, form = fill l queue (Form.init (form l)), editing = Just queue, notice = Nothing }, Cmd.map DrawerMsg cmd, False )


upsert : Admin.Queue -> List Admin.Queue -> List Admin.Queue
upsert queue queues =
    if List.any (\q -> q.id == queue.id) queues then
        List.map
            (\q ->
                if q.id == queue.id then
                    queue

                else
                    q
            )
            queues

    else
        queues ++ [ queue ]


done : Locale -> Submission.Ticket -> Admin.Queue -> State -> ( State, Cmd Msg, Bool )
done l ticket queue state =
    let
        ( next, cmd ) =
            Form.finish ticket (Ok (Copy.p l "Køen er lagret." "Queue saved.")) (form l) state.form

        ( drawer, closeCmd ) =
            Drawer.close state.drawer
    in
    ( { state
        | form = Form.markClean next
        , drawer = drawer
        , editing = Nothing
        , queues = Remote.map (upsert queue) state.queues
        , notice = Just (Copy.p l (queue.name ++ " er lagret.") (queue.name ++ " was saved."))
      }
    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closeCmd ]
    , False
    )


fail : Locale -> Submission.Ticket -> Remote.Problem -> State -> ( State, Cmd Msg, Bool )
fail l ticket error state =
    let
        ( next, cmd ) =
            Form.finish ticket (Err (KlarApi.submissionError error)) (form l) state.form
    in
    ( { state | form = next }, Cmd.map FormMsg cmd, KlarApi.sessionEnded error )


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Køer" "Queues")
            , PageHeader.subtitle (Copy.p l "Hvem som er medlem av hver kø, og hvilke køer som er begrenset." "Who is a member of each queue, and which queues are restricted.")
            , PageHeader.actions
                [ Button.view [ Button.primary, Button.id "queue-new", Button.icon Icon.plus, Button.onClick New, Button.settings settings ] (Copy.p l "Ny kø" "New queue") ]
            ]
        , case state.notice of
            Just text ->
                Alert.view [ Alert.tone Theme.Success, Alert.id "queue-notice", Alert.onDismiss DismissNotice, Alert.settings settings ] text

            Nothing ->
                Html.text ""
        , Table.view TableMsg
            [ Table.columns (columns settings)
            , Table.remote state.queues
            , Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.ariaLabel (Copy.p l "Køer" "Queues")
            , Table.onRetry Retry
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Copy.p l "Ingen køer" "No queues"), EmptyState.settings settings ]
            ]
            state.table
        ]


columns : Settings -> List (Table.Column Admin.Queue Msg)
columns settings =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.text (id "name") (Copy.p l "Navn" "Name") .name [ Table.minWidth 160 ]
    , Table.text (id "description") (Copy.p l "Beskrivelse" "Description") .description [ Table.minWidth 200 ]
    , Table.custom (id "restricted")
        (Copy.p l "Tilgang" "Access")
        (\q ->
            if q.restricted then
                Badge.status Theme.Warning (Copy.p l "Begrenset" "Restricted")

            else
                Badge.status Theme.Neutral (Copy.p l "Åpen" "Open")
        )
        [ Table.sortWith (\a b -> compare (boolInt a.restricted) (boolInt b.restricted)), Table.width 120 ]
    , Table.int (id "members") (Copy.p l "Medlemmer" "Members") (.members >> List.length) [ Table.width 130 ]
    , Table.int (id "open") (Copy.p l "Åpne saker" "Open tickets") .open [ Table.width 140 ]
    , Table.actions (id "row")
        (Copy.p l "Rediger" "Edit")
        (\q ->
            [ Button.view
                [ Button.secondary
                , Button.small
                , Button.id ("queue-edit-" ++ String.fromInt q.id)
                , Button.icon Icon.edit
                , Button.onClick (Edit q)
                , Button.settings settings
                ]
                (Copy.p l "Rediger" "Edit")
            ]
        )
        [ Table.width 140 ]
    ]


boolInt : Bool -> Int
boolInt b =
    if b then
        1

    else
        0


overlays : Settings -> State -> List (Overlay Msg)
overlays settings state =
    let
        l =
            Settings.locale settings

        f =
            Form.fields (form l)

        bound =
            Form.bind l FormMsg (form l) state.form

        busy =
            Submission.status (Form.submission state.form) == FormLayout.Submitting

        title =
            case state.editing |> Maybe.map .name of
                Just "" ->
                    Copy.p l "Ny kø" "New queue"

                Just name ->
                    name

                Nothing ->
                    Copy.p l "Kø" "Queue"
    in
    [ Drawer.view DrawerMsg
        [ Drawer.medium, Drawer.right, Drawer.busy busy, Drawer.onRequestClose Cancel, Drawer.settings settings ]
        state.drawer
        title
        [ FormLayout.view [ FormLayout.id "queue-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel (Copy.p l "Kø" "Queue") ]
            [ Form.summary bound
            , Form.textInput bound f.name [ TextInput.autofocus, TextInput.settings settings ]
            , Form.textInput bound f.description [ TextInput.settings settings ]
            , Form.switch bound f.restricted [ Switch.hint (Copy.p l "Bare medlemmer og administratorer ser sakene i en begrenset kø." "Only members and administrators see the tickets of a restricted queue."), Switch.settings settings ]
            , Form.transfer bound
                f.members
                state.people
                [ Transfer.titles { available = Copy.p l "Alle ansatte" "All staff", chosen = Copy.p l "Medlemmer av køen" "Members of the queue" }
                , Transfer.onRetry Retry
                , Transfer.settings settings
                ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.id "queue-cancel", Button.onClick Cancel, Button.settings settings ] (Copy.p l "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.id "queue-save", Button.loading busy, Button.settings settings ] (Copy.p l "Lagre" "Save")
                ]
            ]
        ]
    ]
