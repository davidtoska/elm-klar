module Page.Admin.Topics exposing (Msg, State, init, open, overlays, update, view)

{-| The contact reasons (slice X6): the product areas, and the reasons of each with the queue that
usually handles it and the words the assistant looks for. "New" and "Edit" share one dialog with two
forms. "Archive" takes a reason, or an area with its reasons, out of what a ticket can be given; the
tickets that have it keep it.
-}

import Api
import Api.Admin as Admin exposing (Topic)
import Copy
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.TagInput as TagInput
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate


type alias AreaFields =
    { name : Form.Field String, nameNb : Form.Field String }


type alias AreaValues =
    { name : String, nameNb : String }


type alias ReasonFields =
    { name : Form.Field String
    , nameNb : Form.Field String
    , area : Form.Field (Maybe Int)
    , queue : Form.Field (Maybe Int)
    , words : Form.Field (List String)
    }


type alias ReasonValues =
    { name : String, nameNb : String, area : Int, queue : Maybe Int, words : List String }


areaForm : Form.Form () AreaFields AreaValues
areaForm =
    Spec.define "area" AreaFields AreaValues
        |> Spec.with (nameSpec "name" "Navn på engelsk" "Name in English")
        |> Spec.with (nameSpec "nameNb" "Navn på norsk" "Name in Norwegian")
        |> Spec.build


reasonForm : Form.Form () ReasonFields ReasonValues
reasonForm =
    Spec.define "reason" ReasonFields ReasonValues
        |> Spec.with (nameSpec "name" "Navn på engelsk" "Name in English")
        |> Spec.with (nameSpec "nameNb" "Navn på norsk" "Name in Norwegian")
        |> Spec.with (Spec.choice Ids.int "parentId" |> Spec.label (\l -> Copy.p l "Produktområde" "Product area") |> Spec.required)
        |> Spec.with (Spec.choice Ids.int "queueId" |> Spec.label (\l -> Copy.p l "Vanlig kø" "Usual queue"))
        |> Spec.with (Spec.tags "words" |> Spec.label (\l -> Copy.p l "Ord assistenten ser etter" "Words the assistant looks for") |> Spec.atMost 30)
        |> Spec.build


nameSpec : String -> String -> String -> Spec.Spec String String
nameSpec serverKey nb en =
    Spec.text serverKey |> Spec.label (\l -> Copy.p l nb en) |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 60 ]


type Editing
    = Area (Maybe Topic)
    | Reason (Maybe Topic)


type alias State =
    { table : Table.State Int
    , areaTable : Table.State Int
    , topics : Remote (List Topic)
    , queues : Remote (List Admin.Queue)
    , modal : Modal.State
    , area : Form.State ()
    , reason : Form.State ()
    , editing : Editing
    , notice : Maybe String
    , failure : Maybe String
    , keys : KlarApi.Keys
    , forms : KlarApi.Keys
    }


type Msg
    = TableMsg Table.Msg
    | AreaTableMsg Table.Msg
    | GotTopics (Result Remote.Problem (List Topic))
    | GotQueues (Result Remote.Problem (List Admin.Queue))
    | Open Editing
    | ModalMsg Modal.Msg
    | AreaMsg Form.Msg
    | ReasonMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Topic)
    | SetArchived Topic Bool
    | Archived (KlarApi.Reply Topic)
    | Cancel
    | DismissNotice
    | Retry


init : KlarApi.Keys -> State
init keys =
    { table = Table.init "reasons"
    , areaTable = Table.init "areas"
    , topics = Remote.NotAsked
    , queues = Remote.NotAsked
    , modal = Modal.init "topic-dialog"
    , area = Form.init areaForm
    , reason = Form.init reasonForm
    , editing = Reason Nothing
    , notice = Nothing
    , failure = Nothing
    , keys = keys
    , forms = keys
    }


open : Locale -> State -> ( State, Cmd Msg )
open l state =
    ( { state | topics = Remote.refresh state.topics, queues = Remote.refresh state.queues, notice = Nothing, failure = Nothing }
    , Cmd.batch
        [ fetch l
        , Api.get l "/api/queues" Admin.queueList GotQueues
        ]
    )


fetch : Locale -> Cmd Msg
fetch l =
    Api.get l "/api/topics?all=1" Admin.topicList GotTopics


isArea : Topic -> Bool
isArea topic =
    topic.parentId == Nothing


nameOf : Locale -> Topic -> String
nameOf l topic =
    Copy.p l topic.nameNb topic.name



-- UPDATE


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

        AreaTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.areaTable
            in
            ( { state | areaTable = table }, Cmd.map AreaTableMsg cmd, False )

        GotTopics (Ok topics) ->
            ( { state | topics = Remote.settle state.topics (Ok topics) }, Cmd.none, False )

        GotTopics (Err error) ->
            ( { state | topics = Remote.settle state.topics (Err error) }, Cmd.none, KlarApi.sessionEnded error )

        GotQueues (Ok queues) ->
            ( { state | queues = Remote.settle state.queues (Ok queues) }, Cmd.none, False )

        GotQueues (Err error) ->
            ( { state | queues = Remote.settle state.queues (Err error) }, Cmd.none, KlarApi.sessionEnded error )

        Open editing ->
            let
                ( modal, cmd ) =
                    Modal.open (openerId editing) state.modal
            in
            ( Api.newKeys { state | modal = modal, editing = editing, area = areaState editing, reason = reasonState editing, notice = Nothing, failure = Nothing }
            , Cmd.map ModalMsg cmd
            , False
            )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner state.modal
            in
            ( { state | modal = modal }, Cmd.map ModalMsg cmd, False )

        AreaMsg inner ->
            let
                ( next, cmd ) =
                    Form.update areaForm inner state.area
            in
            ( { state | area = next }, Cmd.map AreaMsg cmd, False )

        ReasonMsg inner ->
            let
                ( next, cmd ) =
                    Form.update reasonForm inner state.reason
            in
            ( { state | reason = next }, Cmd.map ReasonMsg cmd, False )

        Save ->
            case state.editing of
                Area current ->
                    let
                        attempt =
                            Form.submit l areaForm state.area

                        body v =
                            { name = v.name, nameNb = v.nameNb, parentId = Nothing, queueId = Nothing, words = [] }
                    in
                    send l current (Maybe.map (\r -> ( r.ticket, body r.values )) attempt.request) (Cmd.map AreaMsg attempt.cmd) { state | area = attempt.state }

                Reason current ->
                    let
                        attempt =
                            Form.submit l reasonForm state.reason

                        body v =
                            { name = v.name, nameNb = v.nameNb, parentId = Just v.area, queueId = v.queue, words = v.words }
                    in
                    send l current (Maybe.map (\r -> ( r.ticket, body r.values )) attempt.request) (Cmd.map ReasonMsg attempt.cmd) { state | reason = attempt.state }

        Saved ticket reply ->
            let
                ( settled, result ) =
                    Api.settle reply state

                outcome =
                    result |> Result.map (\_ -> "") |> Result.mapError KlarApi.submissionError

                ( area, areaCmd ) =
                    Form.finish ticket outcome areaForm settled.area

                ( reason, reasonCmd ) =
                    Form.finish ticket outcome reasonForm settled.reason

                ( finished, finishCmd ) =
                    case settled.editing of
                        Area _ ->
                            ( { settled | area = area }, Cmd.map AreaMsg areaCmd )

                        Reason _ ->
                            ( { settled | reason = reason }, Cmd.map ReasonMsg reasonCmd )
            in
            case result of
                Ok topic ->
                    let
                        ( closed, closeCmd ) =
                            Modal.close state.modal
                    in
                    ( { finished
                        | modal = closed
                        , topics = Remote.refresh state.topics
                        , notice = Just (Copy.p l (nameOf l topic ++ " er lagret.") (nameOf l topic ++ " was saved."))
                      }
                    , Cmd.batch [ finishCmd, Cmd.map ModalMsg closeCmd, fetch l ]
                    , False
                    )

                Err error ->
                    ( finished, finishCmd, KlarApi.sessionEnded error )

        SetArchived topic archived ->
            let
                ( next, cmd ) =
                    Api.behind (Api.write l { method = "PUT", url = path topic, body = Just (encode topic archived topic.version) } Admin.topic Archived) state
            in
            ( { next | notice = Nothing, failure = Nothing }, cmd, False )

        Archived reply ->
            case Api.behind (Api.settle reply) state of
                ( next, Ok topic ) ->
                    ( { next
                        | topics = Remote.refresh next.topics
                        , notice =
                            Just
                                (if topic.archived then
                                    Copy.p l (nameOf l topic ++ " er arkivert. Sakene beholder kontaktårsaken.") (nameOf l topic ++ " was archived. Its tickets keep it.")

                                 else
                                    Copy.p l (nameOf l topic ++ " kan velges igjen.") (nameOf l topic ++ " can be chosen again.")
                                )
                      }
                    , fetch l
                    , False
                    )

                ( next, Err error ) ->
                    ( { next | failure = Just (Api.message l error) }, Cmd.none, KlarApi.sessionEnded error )

        Cancel ->
            let
                ( modal, cmd ) =
                    Modal.close state.modal
            in
            ( { state | modal = modal }, Cmd.map ModalMsg cmd, False )

        DismissNotice ->
            ( { state | notice = Nothing, failure = Nothing }, Cmd.none, False )

        Retry ->
            let
                ( next, cmd ) =
                    open l state
            in
            ( next, cmd, False )


{-| The button that opened the dialog, where the focus goes back.
-}
openerId : Editing -> String
openerId editing =
    case editing of
        Area Nothing ->
            "area-new"

        Reason Nothing ->
            "reason-new"

        Area (Just topic) ->
            "topic-edit-" ++ String.fromInt topic.id

        Reason (Just topic) ->
            "topic-edit-" ++ String.fromInt topic.id


areaState : Editing -> Form.State ()
areaState editing =
    let
        f =
            Form.fields areaForm
    in
    case editing of
        Area (Just topic) ->
            Form.init areaForm |> Form.set f.name topic.name |> Form.set f.nameNb topic.nameNb |> Form.markClean

        _ ->
            Form.init areaForm


reasonState : Editing -> Form.State ()
reasonState editing =
    let
        f =
            Form.fields reasonForm
    in
    case editing of
        Reason (Just topic) ->
            Form.init reasonForm
                |> Form.set f.name topic.name
                |> Form.set f.nameNb topic.nameNb
                |> Form.set f.area topic.parentId
                |> Form.set f.queue topic.queueId
                |> Form.set f.words topic.words
                |> Form.markClean

        _ ->
            Form.init reasonForm


type alias Body a =
    { a | name : String, nameNb : String, parentId : Maybe Int, queueId : Maybe Int, words : List String }


send : Locale -> Maybe Topic -> Maybe ( Submission.Ticket, Body {} ) -> Cmd Msg -> State -> ( State, Cmd Msg, Bool )
send l current request formCmd state =
    case request of
        Nothing ->
            ( state, formCmd, False )

        Just ( ticket, body ) ->
            let
                ( next, cmd ) =
                    Api.write l
                        (case current of
                            Just topic ->
                                { method = "PUT", url = path topic, body = Just (encode body topic.archived topic.version) }

                            Nothing ->
                                { method = "POST", url = "/api/topics", body = Just (encode body False 0) }
                        )
                        Admin.topic
                        (Saved ticket)
                        state
            in
            ( next, Cmd.batch [ formCmd, cmd ], False )


path : Topic -> String
path topic =
    "/api/topics/" ++ String.fromInt topic.id


encode : Body a -> Bool -> Int -> E.Value
encode body archived version =
    let
        id =
            Maybe.map E.int >> Maybe.withDefault E.null
    in
    E.object
        [ ( "name", E.string body.name )
        , ( "nameNb", E.string body.nameNb )
        , ( "parentId", id body.parentId )
        , ( "queueId", id body.queueId )
        , ( "words", E.list E.string body.words )
        , ( "archived", E.bool archived )
        , ( "version", E.int version )
        ]



-- VIEW


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings

        all =
            Remote.withDefault [] state.topics

        only keep =
            Remote.map (List.filter keep) state.topics

        small id msg icon text =
            Button.view [ Button.secondary, Button.small, Button.id id, Button.icon icon, Button.onClick msg, Button.settings settings ] text

        table toMsg columns rows label empty more tableState =
            Table.view toMsg
                ([ Table.columns columns
                 , Table.remote rows
                 , Table.rowId Ids.int .id
                 , Table.rowLabel (nameOf l)
                 , Table.ariaLabel label
                 , Table.onRetry Retry
                 , Table.settings settings
                 , Table.emptyState [ EmptyState.title empty, EmptyState.settings settings ]
                 ]
                    ++ more
                )
                tableState
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Kontaktårsaker" "Contact reasons")
            , PageHeader.subtitle (Copy.p l "Hva sakene handler om. En sak trenger en kontaktårsak for å bli løst, og assistenten foreslår den ut fra ordene." "What tickets are about. A ticket needs a contact reason to be solved, and the assistant proposes it from the words.")
            , PageHeader.actions
                [ small "area-new" (Open (Area Nothing)) Icon.plus (Copy.p l "Nytt område" "New area")
                , Button.view [ Button.primary, Button.small, Button.id "reason-new", Button.icon Icon.plus, Button.onClick (Open (Reason Nothing)), Button.settings settings ] (Copy.p l "Ny kontaktårsak" "New contact reason")
                ]
            ]
        , case ( state.failure, state.notice ) of
            ( Just text, _ ) ->
                Alert.view [ Alert.tone Theme.Danger, Alert.id "topic-notice", Alert.onDismiss DismissNotice, Alert.settings settings ] text

            ( Nothing, Just text ) ->
                Alert.view [ Alert.tone Theme.Success, Alert.id "topic-notice", Alert.onDismiss DismissNotice, Alert.settings settings ] text

            _ ->
                Html.text ""
        , table TableMsg
            (reasonColumns settings all (Remote.withDefault [] state.queues))
            (only (isArea >> not))
            (Copy.p l "Kontaktårsaker" "Contact reasons")
            (Copy.p l "Ingen kontaktårsaker ennå" "No contact reasons yet")
            [ Table.searchable
            , Table.searchPlaceholder (Copy.p l "Søk i kontaktårsaker" "Search contact reasons")
            , Table.groupBy (Table.columnId "area")
            , Table.groupOrder (\t -> position t.parentId all)
            ]
            state.table
        , Card.view [ Card.title (Copy.p l "Produktområder" "Product areas"), Card.headingLevel 2 ]
            [ table AreaTableMsg
                (areaColumns settings all)
                (only isArea)
                (Copy.p l "Produktområder" "Product areas")
                (Copy.p l "Ingen produktområder ennå" "No product areas yet")
                []
                state.areaTable
            ]
        ]


{-| The place of an area in the list, which has the areas in their order.
-}
position : Maybe Int -> List Topic -> Int
position id all =
    all
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, t ) -> Just t.id == id)
        |> List.head
        |> Maybe.map Tuple.first
        |> Maybe.withDefault 0


areaName : Locale -> List Topic -> Topic -> String
areaName l all topic =
    all |> List.filter (\t -> Just t.id == topic.parentId) |> List.head |> Maybe.map (nameOf l) |> Maybe.withDefault ""


reasonColumns : Settings -> List Topic -> List Admin.Queue -> List (Table.Column Topic Msg)
reasonColumns settings all queues =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name

        queueName topic =
            case ( topic.queueId, List.filter (\q -> Just q.id == topic.queueId) queues ) of
                ( Just _, [] ) ->
                    Copy.restrictedQueue l

                ( _, found ) ->
                    found |> List.map .name |> String.concat
    in
    [ Table.text (id "name") (Copy.p l "Kontaktårsak" "Contact reason") (nameOf l) [ Table.width 200 ]
    , Table.text (id "area") (Copy.p l "Produktområde" "Product area") (areaName l all) []
    , Table.text (id "queue") (Copy.p l "Vanlig kø" "Usual queue") queueName [ Table.width 170 ]
    , Table.text (id "words") (Copy.p l "Ord" "Words") (.words >> String.join ", ") [ Table.minWidth 160 ]
    , Table.int (id "uses") (Copy.p l "Saker" "Tickets") .uses [ Table.width 90 ]
    , statusColumn settings
    , actionColumn settings (Just >> Reason)
    ]


areaColumns : Settings -> List Topic -> List (Table.Column Topic Msg)
areaColumns settings all =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name

        reasons topic =
            List.length (List.filter (\t -> t.parentId == Just topic.id && t.offered) all)
    in
    [ Table.text (id "name") (Copy.p l "Produktområde" "Product area") (nameOf l) [ Table.minWidth 200 ]
    , Table.int (id "reasons") (Copy.p l "Årsaker som kan velges" "Reasons on offer") reasons []
    , statusColumn settings
    , actionColumn settings (Just >> Area)
    ]


statusColumn : Settings -> Table.Column Topic Msg
statusColumn settings =
    let
        l =
            Settings.locale settings

        ( archived, areaArchived, active ) =
            ( Copy.p l "Arkivert" "Archived", Copy.p l "Området er arkivert" "Area archived", Copy.p l "Aktiv" "Active" )

        text t =
            if t.archived then
                archived

            else if not t.offered then
                areaArchived

            else
                active
    in
    Table.badge (Table.columnId "status")
        (Copy.p l "Status" "Status")
        (\t ->
            ( if t.offered then
                Theme.Success

              else
                Theme.Neutral
            , text t
            )
        )
        [ Table.width 140 ]


actionColumn : Settings -> (Topic -> Editing) -> Table.Column Topic Msg
actionColumn settings editing =
    let
        l =
            Settings.locale settings

        button t name msg extra text =
            Button.view ([ Button.secondary, Button.small, Button.id ("topic-" ++ name ++ "-" ++ String.fromInt t.id), Button.onClick msg, Button.settings settings ] ++ extra) text
    in
    Table.actions (Table.columnId "row")
        (Copy.p l "Handlinger" "Actions")
        (\t ->
            [ button t "edit" (Open (editing t)) [ Button.icon Icon.edit ] (Copy.p l "Rediger" "Edit")
            , if t.archived then
                button t "restore" (SetArchived t False) [] (Copy.p l "Gjenopprett" "Restore")

              else
                button t "archive" (SetArchived t True) [] (Copy.p l "Arkiver" "Archive")
            ]
        )
        [ Table.width 220 ]


overlays : Settings -> State -> List (Overlay Msg)
overlays settings state =
    let
        l =
            Settings.locale settings

        ( title, submission, content ) =
            case state.editing of
                Area current ->
                    ( if current == Nothing then
                        Copy.p l "Nytt produktområde" "New product area"

                      else
                        Copy.p l "Rediger produktområde" "Edit product area"
                    , Form.submission state.area
                    , areaInputs settings state
                    )

                Reason current ->
                    ( if current == Nothing then
                        Copy.p l "Ny kontaktårsak" "New contact reason"

                      else
                        Copy.p l "Rediger kontaktårsak" "Edit contact reason"
                    , Form.submission state.reason
                    , reasonInputs settings state
                    )
    in
    [ Modal.view ModalMsg
        [ Modal.medium, Modal.settings settings ]
        state.modal
        title
        [ FormLayout.view [ FormLayout.id "topic-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel title ]
            (content
                ++ [ FormLayout.actions
                        [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] submission
                        , Layout.spacer
                        , Button.view [ Button.secondary, Button.id "topic-cancel", Button.onClick Cancel, Button.settings settings ] (Copy.p l "Avbryt" "Cancel")
                        , Button.view [ Button.primary, Button.submit, Button.id "topic-save", Button.loading (Submission.status submission == FormLayout.Submitting), Button.settings settings ] (Copy.p l "Lagre" "Save")
                        ]
                   ]
            )
        ]
    ]


areaInputs : Settings -> State -> List (Html Msg)
areaInputs settings state =
    let
        f =
            Form.fields areaForm

        bound =
            Form.bind (Settings.locale settings) AreaMsg areaForm state.area
    in
    [ Form.summary bound
    , Form.textInput bound f.name [ TextInput.autofocus, TextInput.settings settings ]
    , Form.textInput bound f.nameNb [ TextInput.settings settings ]
    ]


reasonInputs : Settings -> State -> List (Html Msg)
reasonInputs settings state =
    let
        l =
            Settings.locale settings

        f =
            Form.fields reasonForm

        bound =
            Form.bind l ReasonMsg reasonForm state.reason

        chosen =
            Form.get f.area state.reason

        -- The queue the reason has is among the options also when this person may not see it.
        hidden queues =
            case Form.get f.queue state.reason of
                Just id ->
                    if List.any (\q -> q.id == id) queues then
                        []

                    else
                        [ Select.option id (Copy.restrictedQueue l) ]

                Nothing ->
                    []

        queueOptions queues =
            List.map (\q -> Select.option q.id q.name) queues ++ hidden queues

        areas =
            Remote.map (List.filter (\t -> isArea t && (not t.archived || Just t.id == chosen)) >> List.map (\t -> Select.option t.id (nameOf l t))) state.topics
    in
    [ Form.summary bound
    , Form.textInput bound f.name [ TextInput.autofocus, TextInput.settings settings ]
    , Form.textInput bound f.nameNb [ TextInput.settings settings ]
    , Form.select bound f.area areas [ Select.onRetry Retry, Select.settings settings ]
    , Form.select bound f.queue (Remote.map queueOptions state.queues) [ Select.clearable, Select.onRetry Retry, Select.settings settings ]
    , Form.tagInput bound
        f.words
        [ TagInput.hint (Copy.p l "Ord eller uttrykk en kunde skriver, også inne i lengre ord. Trykk Enter etter hvert." "Words or phrases a customer writes, also inside longer words. Press Enter after each.")
        , TagInput.settings settings
        ]
    ]
