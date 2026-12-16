module Page.Webhooks exposing (Model, Msg, enter, init, isDirty, overlays, update, view)

{-| The webhook endpoints of one tenant (screen 28): a client `Table` with the share of deliveries
that succeeded in the last 7 days, the reason a disabled endpoint carries, and a row menu (Edit,
Enable or Disable, Delete). New and Edit are a `Drawer` form; a new endpoint's signing secret is
shown once, in a dialog, and is kept nowhere.
-}

import Api
import Api.Webhooks as Hooks exposing (Endpoint, EventType)
import Context exposing (Context, Out(..))
import Copy.Webhooks as Texts
import Dict
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.ConfirmDialog as ConfirmDialog
import Klar.CopyField as CopyField
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Modal as Modal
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
import Ports
import Route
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
    , failure : Maybe Api.Failure
    , busy : Bool
    , dirty : Bool
    , keys : Api.Keys
    , secret : Maybe Hooks.Made
    , secretDialog : Modal.State
    , secretField : CopyField.State
    , dialog : ConfirmDialog.State
    , deleting : Maybe Endpoint
    }


type Msg
    = Got Int (Result Api.Failure Hooks.Listing)
    | GotTypes (Result Api.Failure (List EventType))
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
    | Created (Result Api.Failure Hooks.Made)
    | Updated (Result Api.Failure Endpoint)
    | Toggle Endpoint
    | Toggled (Result Api.Failure Endpoint)
    | Ask Endpoint
    | DialogMsg ConfirmDialog.Msg
    | ConfirmDelete
    | CancelDelete
    | Deleted Endpoint (Result Api.Failure ())
    | SecretMsg Modal.Msg
    | CloseSecret
    | CopyMsg CopyField.Msg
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
    , busy = False
    , dirty = False
    , keys = Api.initKeys "webhooks"
    , secret = Nothing
    , secretDialog = Modal.init "webhook-secret-dialog"
    , secretField = CopyField.init "webhook-secret"
    , dialog = ConfirmDialog.init "webhook-delete-dialog"
    , deleting = Nothing
    }


{-| An open form with changes, or a secret that is still shown.
-}
isDirty : Model -> Bool
isDirty model =
    (Drawer.isOpen model.drawer && model.dirty) || model.secret /= Nothing


path : Int -> String
path tenantId =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/webhooks"


fetch : Context -> Int -> Cmd Msg
fetch context tenantId =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = path tenantId
        , key = ""
        , body = Nothing
        , decoder = Hooks.listingDecoder
        , toMsg = Got tenantId
        }


fetchTypes : Context -> Cmd Msg
fetchTypes context =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/event-types"
        , key = ""
        , body = Nothing
        , decoder = Hooks.eventTypesDecoder
        , toMsg = GotTypes
        }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId model =
    let
        base =
            if model.tenantId == tenantId then
                model

            else
                { init | tenantId = tenantId, keys = Api.initKeys (context.keySeed ++ "-webhooks-" ++ String.fromInt tenantId) }
    in
    ( { base | listing = Remote.refresh base.listing }, Cmd.batch [ fetch context tenantId, fetchTypes context ], [] )


failed : Api.Failure -> List Out
failed failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger failure.message ]


write : Context -> Model -> String -> String -> Maybe Encode.Value -> Decode.Decoder a -> (Result Api.Failure a -> Msg) -> ( Model, Cmd Msg )
write context model method suffix payload decoder toMsg =
    let
        ( taken, keys ) =
            Api.takeKey model.keys
    in
    ( { model | keys = keys }
    , Api.request
        { locale = Settings.locale context.settings
        , method = method
        , path = path model.tenantId ++ suffix
        , key = taken
        , body = payload
        , decoder = decoder
        , toMsg = toMsg
        }
    )


groupId : String -> String
groupId name =
    "group:" ++ name


nodes : List EventType -> List (Tree.Node String)
nodes types =
    let
        groups =
            List.foldl
                (\t acc ->
                    if List.member t.group acc then
                        acc

                    else
                        acc ++ [ t.group ]
                )
                []
                types
    in
    List.map
        (\g ->
            Tree.branch Ids.string
                (groupId g)
                g
                (List.filter (\t -> t.group == g) types
                    |> List.map (\t -> Tree.leaf Ids.string t.key t.key |> Tree.withDescription t.description)
                )
        )
        groups


chosenTypes : Model -> List String
chosenTypes model =
    if model.allTypes then
        [ "*" ]

    else
        Tree.checkedIds Ids.string model.tree |> List.filter (\id -> not (String.startsWith "group:" id))


openForm : Maybe Endpoint -> Model -> ( Model, Cmd Msg )
openForm editing model =
    let
        ( drawer, cmd ) =
            case editing of
                Nothing ->
                    Drawer.open "webhooks-new" model.drawer

                Just _ ->
                    -- klar-lint: verified opened from a row menu item (Edit); the row keeps the focus
                    Drawer.open "" model.drawer

        everything =
            case editing of
                Just e ->
                    e.eventTypes == [ "*" ]

                Nothing ->
                    True

        tree =
            Tree.init "webhook-types"
                |> Tree.expandAll (nodes model.types)
                |> Tree.setCheckedIds Ids.string (Maybe.map .eventTypes editing |> Maybe.withDefault [])
    in
    ( { model
        | drawer = drawer
        , editing = editing
        , url = Maybe.map .url editing |> Maybe.withDefault ""
        , description = Maybe.map .description editing |> Maybe.withDefault ""
        , behaviour = Maybe.map .simBehaviour editing |> Maybe.withDefault "healthy"
        , allTypes = everything
        , tree = tree
        , failure = Nothing
        , busy = False
        , dirty = False
      }
    , Cmd.map DrawerMsg cmd
    )


closeForm : Model -> ( Model, Cmd Msg )
closeForm model =
    let
        ( drawer, cmd ) =
            Drawer.close model.drawer
    in
    ( { model | drawer = drawer, editing = Nothing, busy = False, dirty = False, failure = Nothing }, Cmd.map DrawerMsg cmd )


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
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | listing = Remote.settle model.listing (Err (Api.toProblem failure)) }, Cmd.none, [] )

        GotTypes result ->
            ( { model | types = Result.withDefault model.types result }, Cmd.none, [] )

        Retry ->
            ( { model | listing = Remote.refresh model.listing }, fetch context model.tenantId, [] )

        TableMsg inner ->
            Table.update inner model.table
                |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, [] ))

        New ->
            openForm Nothing model |> (\( next, cmd ) -> ( next, cmd, [] ))

        Edit endpoint ->
            openForm (Just endpoint) model |> (\( next, cmd ) -> ( next, cmd, [] ))

        DrawerMsg inner ->
            Drawer.update inner model.drawer
                |> (\( drawer, cmd ) -> ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] ))

        CloseForm ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                closeForm model |> (\( next, cmd ) -> ( next, cmd, [] ))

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
                    payload =
                        Hooks.body
                            { url = String.trim model.url
                            , description = String.trim model.description
                            , eventTypes = chosenTypes model
                            , behaviour = model.behaviour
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

        Created result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, busy = False }
            in
            case result of
                Err failure ->
                    ( { settled | failure = Just failure }, Cmd.none, failureOut failure )

                Ok made ->
                    let
                        ( closed, closeCmd ) =
                            closeForm settled

                        ( opened, openCmd ) =
                            -- klar-lint: verified opened by the save of the form; the drawer's own return takes the focus
                            Modal.open "" closed.secretDialog

                        ( listed, listCmd ) =
                            refresh { closed | secret = Just made, secretDialog = opened }
                    in
                    ( listed, Cmd.batch [ closeCmd, Cmd.map SecretMsg openCmd, listCmd ], [ Notify Theme.Success (Texts.created locale made.endpoint.host) ] )

        Updated result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, busy = False }
            in
            case result of
                Err failure ->
                    ( { settled | failure = Just failure }, Cmd.none, failureOut failure )

                Ok endpoint ->
                    let
                        ( closed, closeCmd ) =
                            closeForm settled

                        ( listed, listCmd ) =
                            refresh closed
                    in
                    ( listed, Cmd.batch [ closeCmd, listCmd ], [ Notify Theme.Success (Texts.saved locale endpoint.host) ] )

        Toggle endpoint ->
            write context model "POST" ("/" ++ String.fromInt endpoint.id ++ "/" ++ toggleVerb endpoint) Nothing Hooks.endpointDecoder Toggled
                |> (\( next, cmd ) -> ( next, cmd, [] ))

        Toggled result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Err failure ->
                    ( settled, Cmd.none, failed failure )

                Ok endpoint ->
                    refresh settled |> (\( next, cmd ) -> ( next, cmd, [ Notify Theme.Success (Texts.statusChanged locale endpoint.host endpoint.status) ] ))

        Ask endpoint ->
            -- klar-lint: verified opened from a row menu item (Delete); the row keeps the focus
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

        Deleted endpoint result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Err failure ->
                    ( { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) settled.dialog }, Cmd.none, failureOut failure )

                Ok () ->
                    let
                        ( closed, closeCmd ) =
                            closeDelete settled

                        ( listed, listCmd ) =
                            refresh closed
                    in
                    ( listed, Cmd.batch [ closeCmd, listCmd ], [ Notify Theme.Success (Texts.deleted locale endpoint.host) ] )

        SecretMsg inner ->
            Modal.update inner model.secretDialog
                |> (\( dialog, cmd ) -> ( { model | secretDialog = dialog }, Cmd.map SecretMsg cmd, [] ))

        CloseSecret ->
            Modal.close model.secretDialog
                |> (\( dialog, cmd ) -> ( { model | secretDialog = dialog, secret = Nothing }, Cmd.map SecretMsg cmd, [] ))

        OpenEndpoint endpoint ->
            ( model, Cmd.none, [ Go (Route.href (Route.TenantEndpoint model.tenantId endpoint.id)) ] )

        CopyMsg inner ->
            CopyField.update Ports.copyToClipboard inner model.secretField
                |> (\( field, cmd ) -> ( { model | secretField = field }, Cmd.map CopyMsg cmd, [] ))


toggleVerb : Endpoint -> String
toggleVerb endpoint =
    if endpoint.status == "enabled" then
        "disable"

    else
        "enable"


failureOut : Api.Failure -> List Out
failureOut failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []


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
            case model.secret of
                Just made ->
                    [ Modal.view SecretMsg
                        [ Modal.small
                        , Modal.onRequestClose CloseSecret
                        , Modal.footer [ Button.view [ Button.primary, Button.id "webhook-secret-close", Button.onClick CloseSecret, Button.settings context.settings ] (Texts.doneLabel locale) ]
                        , Modal.settings context.settings
                        ]
                        model.secretDialog
                        (Texts.secretTitle locale)
                        [ Layout.stack [ Layout.gap 3 ]
                            [ Text.caption (Texts.secretIntro locale)
                            , CopyField.view CopyMsg [ CopyField.label (Texts.secretLabel locale), CopyField.settings context.settings ] made.secret model.secretField
                            ]
                        ]
                    ]

                Nothing ->
                    []
    in
    delete ++ secret ++ [ formDrawer context model ]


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
                    if failure.status == 422 && not (Dict.isEmpty failure.fields) then
                        []

                    else
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.id "webhook-error", Alert.settings context.settings ] failure.message ]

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
                            (nodes model.types)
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
