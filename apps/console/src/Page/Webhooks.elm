module Page.Webhooks exposing (Model, Msg, enter, init, isDirty, overlays, update, view)

{-| The webhook endpoints of one tenant (screen 28): a client `Table` with the share of deliveries
that succeeded in the last 7 days, the reason a disabled endpoint carries, and a row menu (Edit,
Enable or Disable, Delete). New and Edit are a `Drawer` form; a new endpoint's signing secret is
shown once, in a dialog, and is kept nowhere.
-}

import Api
import Api.Webhooks as Hooks exposing (Endpoint, EventType)
import Ask
import Conflict
import Context exposing (Context, Out(..))
import Copy.Webhooks as Texts
import Dict
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Tree as Tree
import Page.Webhooks.Draft as Draft exposing (Draft)
import Route
import SecretDialog
import Transport
import Ui


type alias Model =
    { tenantId : Int
    , listing : Remote Hooks.Listing
    , types : List EventType
    , table : Table.State Int
    , drawer : Drawer.State
    , editing : Maybe Endpoint
    , url : String
    , description : String
    , behaviour : String
    , allTypes : Bool
    , tree : Tree.State String
    , failure : Maybe Remote.Problem
    , conflict : Conflict.State Endpoint
    , busy : Bool
    , dirty : Bool
    , keys : KlarApi.Keys
    , leaving : Ask.State ()
    , secret : SecretDialog.State
    , dialog : ConfirmDialog.State
    , deleting : Maybe Endpoint
    }


type Msg
    = Got Int (Result Remote.Problem Hooks.Listing)
    | GotTypes (Result Remote.Problem (List EventType))
    | Retry
    | TableMsg Table.Msg
    | New
    | Edit Endpoint
    | DrawerMsg Drawer.Msg
    | CloseForm
    | Url String
    | Desc String
    | Behaviour String
    | AllTypes Bool
    | TreeMsg Tree.Msg
    | Save
    | Created (KlarApi.Reply Hooks.Made)
    | Updated (KlarApi.Reply Endpoint)
    | ConflictMsg Conflict.Msg
    | Toggle Endpoint
    | Toggled (KlarApi.Reply Endpoint)
    | Ask Endpoint
    | DialogMsg ConfirmDialog.Msg
    | ConfirmDelete
    | CancelDelete
    | Deleted Endpoint (KlarApi.Reply ())
    | LeaveMsg Ask.Msg
    | SecretMsg SecretDialog.Msg
    | OpenEndpoint Endpoint


init : Model
init =
    { tenantId = 0
    , listing = Remote.NotAsked
    , types = []
    , table = Table.init "webhooks"
    , drawer = Drawer.init "webhook-drawer"
    , editing = Nothing
    , url = ""
    , description = ""
    , behaviour = "healthy"
    , allTypes = True
    , tree = Tree.init "webhook-types"
    , failure = Nothing
    , conflict = Conflict.init "webhook-conflict"
    , busy = False
    , dirty = False
    , keys = KlarApi.keys ""
    , leaving = Ask.init "webhook-leave-dialog"
    , secret = SecretDialog.init "webhook"
    , dialog = ConfirmDialog.init "webhook-delete-dialog"
    , deleting = Nothing
    }


{-| An open form with changes, or a secret that is still shown.
-}
isDirty : Model -> Bool
isDirty model =
    (Drawer.isOpen model.drawer && model.dirty) || SecretDialog.isOpen model.secret


path : Int -> String
path tenantId =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/webhooks"


fetch : Context -> Int -> Cmd Msg
fetch context tenantId =
    Transport.send (Settings.locale context.settings) (KlarApi.get (path tenantId) Hooks.listingDecoder) (Got tenantId)


fetchTypes : Context -> Cmd Msg
fetchTypes context =
    Transport.send (Settings.locale context.settings) (KlarApi.get "/api/event-types" Hooks.eventTypesDecoder) GotTypes


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId model =
    let
        base =
            if model.tenantId == tenantId then
                model

            else
                { init | tenantId = tenantId, keys = KlarApi.keys "" }
    in
    ( { base | listing = Remote.refresh base.listing }, Cmd.batch [ fetch context tenantId, fetchTypes context ], [] )


failed : Locale -> Remote.Problem -> List Out
failed locale failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger (Api.message locale failure) ]


write : Context -> Model -> String -> String -> Maybe Encode.Value -> Decode.Decoder a -> (KlarApi.Reply a -> Msg) -> ( Model, Cmd Msg )
write context model method suffix payload decoder toMsg =
    let
        ( keys, request ) =
            Context.write context { method = method, url = path model.tenantId ++ suffix, body = payload } decoder model.keys
    in
    ( { model | keys = keys }, Transport.send (Settings.locale context.settings) request toMsg )


chosenTypes : Model -> List String
chosenTypes model =
    if model.allTypes then
        [ "*" ]

    else
        Tree.checkedIds Ids.string model.tree |> List.filter (\id -> not (String.startsWith "group:" id))


openForm : Locale -> Maybe Endpoint -> Model -> ( Model, Cmd Msg )
openForm locale editing model =
    let
        ( drawer, cmd ) =
            case editing of
                Nothing ->
                    Drawer.open "webhooks-new" model.drawer

                Just _ ->
                    Drawer.open "" model.drawer

        filled =
            fill locale
                (Maybe.map Draft.ofEndpoint editing |> Maybe.withDefault { url = "", description = "", eventTypes = [ "*" ], behaviour = "healthy" })
                model
    in
    ( { filled | drawer = drawer, keys = KlarApi.keys "", editing = editing, failure = Nothing, conflict = Conflict.close model.conflict, busy = False, dirty = False }
    , Cmd.map DrawerMsg cmd
    )


{-| A draft written into the form.
-}
fill : Locale -> Draft -> Model -> Model
fill locale draft model =
    { model
        | url = draft.url
        , description = draft.description
        , behaviour = draft.behaviour
        , allTypes = draft.eventTypes == [ "*" ]
        , tree =
            Tree.init "webhook-types"
                |> Tree.expandAll (Draft.nodes locale model.types)
                |> Tree.setCheckedIds Ids.string (List.filter ((/=) "*") draft.eventTypes)
    }


{-| The form as it will be sent.
-}
draftOf : Model -> Draft
draftOf model =
    { url = String.trim model.url, description = String.trim model.description, eventTypes = chosenTypes model, behaviour = model.behaviour }


closeForm : Model -> ( Model, Cmd Msg )
closeForm model =
    let
        ( drawer, cmd ) =
            Drawer.close model.drawer
    in
    ( { model | drawer = drawer, editing = Nothing, busy = False, dirty = False, failure = Nothing, conflict = Conflict.close model.conflict }, Cmd.map DrawerMsg cmd )


edited : Model -> Model
edited model =
    { model | dirty = True, failure = Nothing }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        refresh settled =
            ( { settled | listing = Remote.refresh settled.listing }, fetch context settled.tenantId )
    in
    case msg of
        Got tenantId result ->
            if tenantId /= model.tenantId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok listing ->
                        ( { model | listing = Remote.Loaded listing }, Cmd.none, [] )

                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | listing = Remote.settle model.listing (Err failure) }, Cmd.none, [] )

        GotTypes result ->
            ( { model | types = Result.withDefault model.types result }, Cmd.none, [] )

        Retry ->
            ( { model | listing = Remote.refresh model.listing }, fetch context model.tenantId, [] )

        TableMsg inner ->
            Table.update inner model.table
                |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, [] ))

        New ->
            openForm (Settings.locale context.settings) Nothing model |> (\( next, cmd ) -> ( next, cmd, [] ))

        Edit endpoint ->
            openForm (Settings.locale context.settings) (Just endpoint) model |> (\( next, cmd ) -> ( next, cmd, [] ))

        DrawerMsg inner ->
            Drawer.update inner model.drawer
                |> (\( drawer, cmd ) -> ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] ))

        CloseForm ->
            if model.busy then
                ( model, Cmd.none, [] )

            else if model.dirty then
                Ask.open "" () model.leaving
                    |> (\( leaving, cmd ) -> ( { model | leaving = leaving }, Cmd.map LeaveMsg cmd, [] ))

            else
                closeForm model |> (\( next, cmd ) -> ( next, cmd, [] ))

        LeaveMsg inner ->
            case Ask.update inner model.leaving of
                ( leaving, cmd, Just () ) ->
                    closeForm { model | leaving = leaving }
                        |> (\( next, close ) -> ( next, Cmd.batch [ Cmd.map LeaveMsg cmd, close ], [] ))

                ( leaving, cmd, Nothing ) ->
                    ( { model | leaving = leaving }, Cmd.map LeaveMsg cmd, [] )

        Url value ->
            ( edited { model | url = value }, Cmd.none, [] )

        Desc value ->
            ( edited { model | description = value }, Cmd.none, [] )

        Behaviour value ->
            ( edited { model | behaviour = value }, Cmd.none, [] )

        AllTypes value ->
            ( edited { model | allTypes = value }, Cmd.none, [] )

        TreeMsg inner ->
            Tree.update inner model.tree
                |> (\( tree, cmd ) -> ( edited { model | tree = tree }, Cmd.map TreeMsg cmd, [] ))

        Save ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    draft =
                        draftOf model

                    payload =
                        Hooks.body
                            { url = draft.url
                            , description = draft.description
                            , eventTypes = draft.eventTypes
                            , behaviour = draft.behaviour
                            , version = Maybe.map .version model.editing
                            }

                    busy =
                        { model | busy = True, failure = Nothing }
                in
                (case model.editing of
                    Nothing ->
                        write context busy "POST" "" (Just payload) Hooks.madeDecoder Created

                    Just e ->
                        write context busy "PUT" ("/" ++ String.fromInt e.id) (Just payload) Hooks.endpointDecoder Updated
                )
                    |> (\( next, cmd ) -> ( next, cmd, [] ))

        Created reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, busy = False }
            in
            case Api.secretLost (Texts.secretLost locale) result of
                Err failure ->
                    if KlarApi.code failure == "alreadyDone" then
                        refresh { settled | failure = Just failure } |> (\( next, cmd ) -> ( next, cmd, [] ))

                    else
                        ( { settled | failure = Just failure }, Cmd.none, refused locale failure )

                Ok made ->
                    let
                        ( closed, closeCmd ) =
                            closeForm settled

                        ( opened, openCmd ) =
                            SecretDialog.open made.secret closed.secret

                        ( listed, listCmd ) =
                            refresh { closed | secret = opened }
                    in
                    ( listed, Cmd.batch [ closeCmd, Cmd.map SecretMsg openCmd, listCmd ], [ Notify Theme.Success (Texts.created locale made.endpoint.host) ] )

        Updated reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, busy = False }
            in
            case result of
                Err failure ->
                    case ( model.editing, Api.changedMeanwhile Hooks.endpointDecoder failure ) of
                        ( Just base, Just latest ) ->
                            if Conflict.nothingNew (Draft.subject locale) base latest then
                                update context Save { settled | editing = Just latest }

                            else
                                refresh { settled | conflict = Conflict.open base latest (Api.message locale failure) settled.conflict }
                                    |> (\( next, cmd ) -> ( next, cmd, [ FocusOn "webhook-conflict" ] ))

                        _ ->
                            ( { settled | failure = Just failure }, Cmd.none, refused locale failure )

                Ok endpoint ->
                    let
                        ( closed, closeCmd ) =
                            closeForm settled

                        ( listed, listCmd ) =
                            refresh closed
                    in
                    ( listed, Cmd.batch [ closeCmd, listCmd ], [ Notify Theme.Success (Texts.saved locale endpoint.host) ] )

        ConflictMsg inner ->
            case Conflict.update (Draft.subject locale) (draftOf model) inner model.conflict of
                ( conflict, cmd, Just ( latest, draft ) ) ->
                    ( fill locale draft { model | conflict = conflict, editing = Just latest, failure = Nothing }, Cmd.map ConflictMsg cmd, [ FocusOn "webhook-save" ] )

                ( conflict, cmd, Nothing ) ->
                    ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, [] )

        Toggle endpoint ->
            let
                ( keys, request ) =
                    Context.writeAnew context { method = "POST", url = path model.tenantId ++ "/" ++ String.fromInt endpoint.id ++ "/" ++ toggleVerb endpoint, body = Just (Encode.object []) } Hooks.endpointDecoder model.keys
            in
            ( { model | keys = keys }, Transport.send locale request Toggled, [] )

        Toggled reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Err failure ->
                    ( settled, Cmd.none, failed locale failure )

                Ok endpoint ->
                    refresh settled |> (\( next, cmd ) -> ( next, cmd, [ Notify Theme.Success (Texts.statusChanged locale endpoint.host endpoint.status) ] ))

        Ask endpoint ->
            ConfirmDialog.open "" model.dialog
                |> (\( dialog, cmd ) -> ( { model | dialog = dialog, deleting = Just endpoint }, Cmd.map DialogMsg cmd, [] ))

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog
                |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] ))

        ConfirmDelete ->
            case model.deleting of
                Just endpoint ->
                    if ConfirmDialog.isBusy model.dialog then
                        ( model, Cmd.none, [] )

                    else
                        write context { model | dialog = ConfirmDialog.setBusy model.dialog } "DELETE" ("/" ++ String.fromInt endpoint.id) Nothing (Decode.succeed ()) (Deleted endpoint)
                            |> (\( next, cmd ) -> ( next, cmd, [] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        CancelDelete ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, [] )

            else
                closeDelete model |> (\( next, cmd ) -> ( next, cmd, [] ))

        Deleted endpoint reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Err failure ->
                    ( { settled | dialog = ConfirmDialog.setFailed failure settled.dialog }, Cmd.none, failureOut failure )

                Ok () ->
                    let
                        ( closed, closeCmd ) =
                            closeDelete settled

                        ( listed, listCmd ) =
                            refresh closed
                    in
                    ( listed, Cmd.batch [ closeCmd, listCmd ], [ Notify Theme.Success (Texts.deleted locale endpoint.host) ] )

        SecretMsg inner ->
            SecretDialog.update inner model.secret
                |> (\( secret, cmd ) -> ( { model | secret = secret }, Cmd.map SecretMsg cmd, [] ))

        OpenEndpoint endpoint ->
            ( model, Cmd.none, [ Go (Route.href (Route.TenantEndpoint model.tenantId endpoint.id)) ] )


toggleVerb : Endpoint -> String
toggleVerb endpoint =
    if endpoint.status == "enabled" then
        "disable"

    else
        "enable"


failureOut : Remote.Problem -> List Out
failureOut failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        []


refused : Locale -> Remote.Problem -> List Out
refused locale failure =
    if Remote.kind failure == Remote.validation then
        Context.refused locale [ ( "url", "webhook-url" ), ( "description", "webhook-description" ), ( "eventTypes", "webhook-types-error" ), ( "simBehaviour", "webhook-behaviour" ) ] failure

    else
        failureOut failure


closeDelete : Model -> ( Model, Cmd Msg )
closeDelete model =
    ConfirmDialog.close model.dialog
        |> (\( dialog, cmd ) -> ( { model | dialog = dialog, deleting = Nothing }, Cmd.map DialogMsg cmd ))


rowMenu : Context -> Endpoint -> List (Menu.Item Msg)
rowMenu context endpoint =
    let
        locale =
            Settings.locale context.settings
    in
    if Context.canInTenant context "webhook.manage" then
        [ Menu.item (Texts.drawerEditTitle locale) (Edit endpoint) |> Menu.withIcon Icon.edit
        , Menu.item
            (if endpoint.status == "enabled" then
                Texts.disableLabel locale

             else
                Texts.enableLabel locale
            )
            (Toggle endpoint)
        , Menu.item (Texts.deleteLabel locale) (Ask endpoint) |> Menu.danger |> Menu.withIcon Icon.trash
        ]

    else
        []


columns : Context -> List (Table.Column Endpoint Msg)
columns context =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.text (Table.columnId "url") (Texts.colUrl locale) .url [ Table.minWidth 260 ]
    , Table.text (Table.columnId "events")
        (Texts.colEvents locale)
        (\e ->
            if e.eventTypes == [ "*" ] then
                Texts.allEvents locale

            else
                Texts.eventsCount locale (List.length e.eventTypes)
        )
        [ Table.width 170, Table.unsortable ]
    , Table.badge (Table.columnId "status")
        (Texts.colStatus locale)
        (\e ->
            ( if e.status == "enabled" then
                Theme.Success

              else
                Theme.Warning
            , Texts.statusName locale e.status
            )
        )
        [ Table.width 110 ]
    , Table.progress (Table.columnId "success") (Texts.colSuccess locale) (\e -> Maybe.map (\r -> r * 100) e.successRate |> Maybe.withDefault (0 / 0)) [ Table.width 180 ]
    , Table.text (Table.columnId "last")
        (Texts.colLastDelivery locale)
        (\e -> Maybe.map (Settings.dateTime context.settings) e.lastDeliveryAt |> Maybe.withDefault (Texts.neverDelivered locale))
        [ Table.width 180, Table.unsortable ]
    , Table.text (Table.columnId "note")
        ""
        (\e ->
            if e.status == "disabled" then
                Texts.disabledReason locale e.disabledReason

            else
                e.description
        )
        [ Table.minWidth 280, Table.unsortable ]
    ]


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings

        delete =
            case model.deleting of
                Just endpoint ->
                    [ ConfirmDialog.view DialogMsg
                        [ ConfirmDialog.message (Texts.deleteMessage locale)
                        , ConfirmDialog.confirmLabel (Texts.deleteLabel locale)
                        , ConfirmDialog.tone Theme.Danger
                        , ConfirmDialog.onConfirm ConfirmDelete
                        , ConfirmDialog.onCancel CancelDelete
                        , ConfirmDialog.settings context.settings
                        ]
                        model.dialog
                        (Texts.deleteQuestion locale endpoint.host)
                    ]

                Nothing ->
                    []

        secret =
            SecretDialog.overlay context.settings SecretMsg { title = Texts.secretTitle locale, intro = Texts.secretIntro locale, label = Texts.secretLabel locale } model.secret
    in
    delete ++ secret ++ [ formDrawer context model ] ++ Ask.overlay context.settings LeaveMsg (\_ -> Texts.leaveQuestion locale) model.leaving


formDrawer : Context -> Model -> Overlay Msg
formDrawer context model =
    let
        locale =
            Settings.locale context.settings

        field name =
            model.failure |> Maybe.andThen (Api.fieldMessage name)

        general =
            case model.failure of
                Just failure ->
                    if Remote.kind failure == Remote.validation && not (Dict.isEmpty (KlarApi.fields failure)) then
                        []

                    else
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.id "webhook-error", Alert.settings context.settings ] (Api.message locale failure) ]

                Nothing ->
                    []
    in
    Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseForm
        , Drawer.busy model.busy
        , Drawer.footer
            [ Button.view [ Button.secondary, Button.id "webhook-cancel", Button.onClick CloseForm, Button.settings context.settings ] (Texts.cancelLabel locale)
            , Button.view [ Button.primary, Button.id "webhook-save", Button.onClick Save, Button.settings context.settings ] (Texts.saveLabel locale)
            ]
        , Drawer.settings context.settings
        ]
        model.drawer
        (if model.editing == Nothing then
            Texts.drawerNewTitle locale

         else
            Texts.drawerEditTitle locale
        )
        [ Layout.stack [ Layout.gap 3 ]
            (general
                ++ Conflict.view context.settings ConflictMsg (Draft.subject locale) (draftOf model) model.conflict
                ++ [ Text.caption (Texts.simulatedNote locale)
                   , TextInput.view
                        [ TextInput.id "webhook-url"
                        , TextInput.label (Texts.urlLabel locale)
                        , TextInput.hint (Texts.urlHint locale)
                        , TextInput.value model.url
                        , TextInput.onInput Url
                        , TextInput.errorMaybe (field "url")
                        , TextInput.settings context.settings
                        ]
                   , TextInput.view
                        [ TextInput.id "webhook-description"
                        , TextInput.label (Texts.descLabel locale)
                        , TextInput.value model.description
                        , TextInput.onInput Desc
                        , TextInput.errorMaybe (field "description")
                        , TextInput.settings context.settings
                        ]
                   , Text.strong (Texts.typesLabel locale)
                   , Checkbox.view [ Checkbox.id "webhook-all-types", Checkbox.label (Texts.allTypesLabel locale), Checkbox.checked model.allTypes, Checkbox.onCheck AllTypes ]
                   ]
                ++ (if model.allTypes then
                        []

                    else
                        [ Tree.view TreeMsg
                            [ Tree.ariaLabel (Texts.typesLabel locale), Tree.checkboxes, Tree.compact, Tree.maxHeight 280, Tree.settings context.settings ]
                            model.tree
                            (Draft.nodes locale model.types)
                        , case field "eventTypes" of
                            Just message ->
                                Alert.view [ Alert.tone Theme.Danger, Alert.id "webhook-types-error", Alert.settings context.settings ] message

                            Nothing ->
                                Html.text ""
                        ]
                   )
                ++ [ Radio.view
                        [ Radio.id "webhook-behaviour"
                        , Radio.label (Texts.behaviourLabel locale)
                        , Radio.hint (Texts.behaviourHint locale)
                        , Radio.options (List.map (\b -> Radio.option b (Texts.behaviourName locale b)) Hooks.behaviours)
                        , Radio.selected (Just model.behaviour)
                        , Radio.onChange Behaviour
                        , Radio.errorMaybe (field "simBehaviour")
                        ]
                   ]
            )
        ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        actions =
            if Context.canInTenant context "webhook.manage" then
                [ Button.view [ Button.primary, Button.id "webhooks-new", Button.icon Icon.plus, Button.onClick New, Button.settings context.settings ] (Texts.emptyAction locale) ]

            else
                []
    in
    { header = Ui.pageHeader { title = Texts.title locale, subtitle = Texts.listIntro locale, actions = actions }
    , body =
        Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ] model.listing (body context model))
    }


body : Context -> Model -> Hooks.Listing -> List (Html Msg)
body context model listing =
    let
        locale =
            Settings.locale context.settings
    in
    [ Text.caption (Texts.limitLine locale (List.length listing.items) listing.limit)
    , Table.view TableMsg
        [ Table.ariaLabel (Texts.tableLabel locale)
        , Table.settings context.settings
        , Table.columns (columns context)
        , Table.remote (Remote.Loaded listing.items)
        , Table.rowId Ids.int .id
        , Table.onRowClick OpenEndpoint
        , Table.rowActions (rowMenu context)
        , Table.emptyState [ EmptyState.title (Texts.emptyTitle locale), EmptyState.description (Texts.emptyText locale) ]
        ]
        model.table
    ]
