module Page.ApiKeys exposing (Model, Msg, enter, init, isDirty, overlays, update, view)

{-| The API keys of one tenant: a client `Table` with pills (All, Active, Expiring soon, Never used,
Revoked), a row menu with Rotate (the hours the old key keeps working) and Revoke (the key's name
is typed), and "Check a key". A rotate that stops the old key at once asks first. A rotate shows the new secret once, in a dialog; nothing of it
is kept when the dialog closes.
-}

import Api
import Api.Keys as Keys exposing (ApiKey)
import Ask
import Context exposing (Context, Out(..))
import Copy.Keys as Texts
import Copy.Requests as RequestTexts
import Html exposing (Html)
import Json.Decode as Json
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Chart as Chart
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Tag as Tag
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route
import SecretDialog
import Time
import Ui
import Url


type alias Model =
    { tenantId : Int
    , listing : Remote Keys.Listing
    , pill : String
    , table : Table.State Int
    , revoking : Maybe ApiKey
    , dialog : ConfirmDialog.State
    , rotating : Ask.State ApiKey
    , secret : SecretDialog.State
    , checkDialog : Modal.State
    , checking : Bool
    , checkValue : String
    , checkResult : Maybe Keys.Check
    , keys : Api.Keys
    , drawer : Drawer.State
    , openId : Maybe Int
    , detail : Remote Keys.Trail
    }


type Msg
    = Got Int (Result Api.Failure Keys.Listing)
    | Retry
    | Pill String
    | TableMsg Table.Msg
    | Rotate ApiKey Int
    | Rotated (Result Api.Failure Keys.Made)
    | Ask ApiKey
    | DialogMsg ConfirmDialog.Msg
    | ConfirmRevoke
    | CancelRevoke
    | Revoked (Result Api.Failure ApiKey)
    | AskRotate ApiKey
    | RotateMsg Ask.Msg
    | SecretMsg SecretDialog.Msg
    | OpenCheck
    | CheckMsg Modal.Msg
    | CheckInput String
    | RunCheck
    | Checked (Result Api.Failure Keys.Check)
    | CloseCheck
    | Open ApiKey
    | GotDetail Int (Result Api.Failure Keys.Trail)
    | DrawerMsg Drawer.Msg
    | CloseDrawer


init : Model
init =
    { tenantId = 0
    , listing = Remote.NotAsked
    , pill = "all"
    , table = Table.init "api-keys"
    , revoking = Nothing
    , dialog = ConfirmDialog.init "api-key-revoke-dialog"
    , rotating = Ask.init "api-key-rotate-dialog"
    , secret = SecretDialog.init "api-key"
    , checkDialog = Modal.init "api-key-check-dialog"
    , checking = False
    , checkValue = ""
    , checkResult = Nothing
    , keys = Api.initKeys
    , drawer = Drawer.init "api-key-drawer"
    , openId = Nothing
    , detail = Remote.NotAsked
    }


{-| A rotated key's secret that has not been stored yet.
-}
isDirty : Model -> Bool
isDirty model =
    SecretDialog.isOpen model.secret


path : Int -> String
path tenantId =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/api-keys"


fetch : Context -> Int -> Cmd Msg
fetch context tenantId =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = path tenantId
        , key = ""
        , body = Nothing
        , decoder = Keys.listingDecoder
        , toMsg = Got tenantId
        }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId model =
    let
        base =
            if model.tenantId == tenantId then
                model

            else
                { init | tenantId = tenantId, keys = Api.initKeys }
    in
    ( { base | listing = Remote.refresh base.listing }, fetch context tenantId, [] )


failed : Api.Failure -> List Out
failed failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger failure.message ]


post : Context -> Model -> String -> Encode.Value -> String -> (Result Api.Failure a -> Msg) -> Json.Decoder a -> ( Model, Cmd Msg )
post context model suffix payload key toMsg decoder =
    ( model
    , Api.request
        { locale = Settings.locale context.settings
        , method = "POST"
        , path = path model.tenantId ++ suffix
        , key = key
        , body = Just payload
        , decoder = decoder
        , toMsg = toMsg
        }
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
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

        Retry ->
            ( { model | listing = Remote.refresh model.listing }, fetch context model.tenantId, [] )

        Pill pill ->
            ( { model | pill = pill }, Cmd.none, [] )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )

        Rotate key hours ->
            let
                ( taken, keys ) =
                    Api.takeKey context.keySeed model.keys

                ( next, cmd ) =
                    post context
                        { model | keys = keys }
                        ("/" ++ String.fromInt key.id ++ "/rotate")
                        (Encode.object [ ( "graceHours", Encode.int hours ), ( "version", Encode.int key.version ) ])
                        taken
                        Rotated
                        Keys.madeDecoder
            in
            ( next, cmd, [] )

        AskRotate key ->
            Ask.open "" key model.rotating
                |> (\( rotating, cmd ) -> ( { model | rotating = rotating }, Cmd.map RotateMsg cmd, [] ))

        RotateMsg inner ->
            case Ask.update inner model.rotating of
                ( rotating, cmd, Just key ) ->
                    let
                        ( next, sent, out ) =
                            update context (Rotate key 0) { model | rotating = rotating }
                    in
                    ( next, Cmd.batch [ Cmd.map RotateMsg cmd, sent ], out )

                ( rotating, cmd, Nothing ) ->
                    ( { model | rotating = rotating }, Cmd.map RotateMsg cmd, [] )

        Rotated result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case Api.secretLost (Texts.secretLost locale) result of
                Ok made ->
                    let
                        ( opened, cmd ) =
                            SecretDialog.open made.secret settled.secret
                    in
                    ( { settled | secret = opened, listing = Remote.refresh settled.listing }
                    , Cmd.batch [ Cmd.map SecretMsg cmd, fetch context settled.tenantId ]
                    , [ Notify Theme.Success (Texts.rotated locale made.key.name) ]
                    )

                Err failure ->
                    ( settled
                    , if failure.code == "alreadyDone" then
                        fetch context settled.tenantId

                      else
                        Cmd.none
                    , failed failure
                    )

        Ask key ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "" model.dialog
            in
            ( { model | dialog = dialog, revoking = Just key }, Cmd.map DialogMsg cmd, [] )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        ConfirmRevoke ->
            case model.revoking of
                Just key ->
                    if ConfirmDialog.isBusy model.dialog then
                        ( model, Cmd.none, [] )

                    else
                        let
                            ( taken, keys ) =
                                Api.takeKey context.keySeed model.keys

                            ( next, cmd ) =
                                post context
                                    { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }
                                    ("/" ++ String.fromInt key.id ++ "/revoke")
                                    (Encode.object [ ( "confirm", Encode.string key.name ), ( "version", Encode.int key.version ) ])
                                    taken
                                    Revoked
                                    Keys.decoder
                        in
                        ( next, cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        CancelRevoke ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, [] )

            else
                closeRevoke model

        Revoked result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Err failure ->
                    ( { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) settled.dialog }, Cmd.none, failed failure |> List.filter ((==) SessionEnded) )

                Ok key ->
                    let
                        ( closed, cmd, _ ) =
                            closeRevoke settled
                    in
                    ( { closed | listing = Remote.refresh closed.listing }
                    , Cmd.batch [ cmd, fetch context model.tenantId ]
                    , [ Notify Theme.Success (Texts.revoked locale key.name) ]
                    )

        SecretMsg inner ->
            SecretDialog.update inner model.secret
                |> (\( secret, cmd ) -> ( { model | secret = secret }, Cmd.map SecretMsg cmd, [] ))

        OpenCheck ->
            let
                ( dialog, cmd ) =
                    Modal.open "api-keys-check" model.checkDialog
            in
            ( { model | checkDialog = dialog, checking = True, checkValue = "", checkResult = Nothing }, Cmd.map CheckMsg cmd, [] )

        CheckMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.checkDialog
            in
            ( { model | checkDialog = dialog }, Cmd.map CheckMsg cmd, [] )

        CheckInput text ->
            ( { model | checkValue = text, checkResult = Nothing }, Cmd.none, [] )

        RunCheck ->
            if String.isEmpty (String.trim model.checkValue) then
                ( model, Cmd.none, [] )

            else
                let
                    ( taken, keys ) =
                        Api.takeKey context.keySeed model.keys

                    ( next, cmd ) =
                        post context
                            { model | keys = keys }
                            "/check"
                            (Encode.object [ ( "value", Encode.string (String.trim model.checkValue) ) ])
                            taken
                            Checked
                            Keys.checkDecoder
                in
                ( next, cmd, [] )

        Checked result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Ok check ->
                    ( { settled | checkResult = Just check }, Cmd.none, [] )

                Err failure ->
                    ( settled, Cmd.none, failed failure )

        Open key ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model | drawer = drawer, openId = Just key.id, detail = Remote.Loading }
            , Cmd.batch
                [ Cmd.map DrawerMsg cmd
                , Api.request
                    { locale = locale
                    , method = "GET"
                    , path = path model.tenantId ++ "/" ++ String.fromInt key.id
                    , key = ""
                    , body = Nothing
                    , decoder = Keys.trailDecoder
                    , toMsg = GotDetail key.id
                    }
                ]
            , []
            )

        GotDetail id result ->
            if Just id /= model.openId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok trail ->
                        ( { model | detail = Remote.Loaded trail }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | detail = Remote.settle model.detail (Err (Api.toProblem failure)) }, Cmd.none, [] )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] )

        CloseDrawer ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer, openId = Nothing, detail = Remote.NotAsked }, Cmd.map DrawerMsg cmd, [] )

        CloseCheck ->
            let
                ( dialog, cmd ) =
                    Modal.close model.checkDialog
            in
            -- the pasted value is dropped with the dialog
            ( { model | checkDialog = dialog, checking = False, checkValue = "", checkResult = Nothing }, Cmd.map CheckMsg cmd, [] )


closeRevoke : Model -> ( Model, Cmd Msg, List Out )
closeRevoke model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, revoking = Nothing }, Cmd.map DialogMsg cmd, [] )


tone : String -> Theme.Tone
tone status =
    case status of
        "active" ->
            Theme.Success

        "rotating" ->
            Theme.Info

        "expired" ->
            Theme.Warning

        _ ->
            Theme.Neutral


within14Days : Settings -> ApiKey -> Bool
within14Days settings key =
    case ( Settings.now settings, key.expiresAt ) of
        ( Just now, Just at ) ->
            key.status == "active" && Time.posixToMillis at - Time.posixToMillis now <= 14 * 24 * 3600 * 1000 && Time.posixToMillis at > Time.posixToMillis now

        _ ->
            False


matches : Settings -> String -> ApiKey -> Bool
matches settings pill key =
    case pill of
        "active" ->
            key.status == "active" || key.status == "rotating"

        "soon" ->
            within14Days settings key

        "never" ->
            key.lastUsedAt == Nothing && (key.status == "active" || key.status == "rotating")

        "revoked" ->
            key.status == "revoked"

        _ ->
            True


{-| A key works through the day that was chosen for it, and that day ends in UTC. The moment in the
reader's time zone would often be the day after.
-}
expiryDay : Locale -> Time.Posix -> String
expiryDay locale at =
    Format.date locale (Date.fromPosix Time.utc at)


relative : Settings -> Maybe Time.Posix -> String
relative settings moment =
    case ( Settings.now settings, moment ) of
        ( Just now, Just at ) ->
            Format.relative (Settings.locale settings) now at

        ( Nothing, Just at ) ->
            Settings.dateTime settings at

        _ ->
            "-"


columns : Settings -> List (Table.Column ApiKey Msg)
columns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "name") (Texts.colName locale) .name [ Table.minWidth 200 ]
    , Table.text (Table.columnId "prefix") (Texts.colPrefix locale) (\k -> k.prefix ++ "..." ++ k.last4) [ Table.width 230 ]
    , Table.text (Table.columnId "env") (Texts.colEnv locale) (\k -> Texts.envName locale k.env) [ Table.width 100 ]
    , Table.text (Table.columnId "scopes") (Texts.colScopes locale) (\k -> String.join ", " k.scopes) [ Table.minWidth 220, Table.unsortable ]
    , Table.badge (Table.columnId "status") (Texts.colStatus locale) (\k -> ( tone k.status, Texts.statusName locale k.status )) [ Table.width 130 ]
    , Table.dateTime (Table.columnId "created") (Texts.colCreated locale) .createdAt [ Table.width 170 ]
    , Table.text (Table.columnId "expires") (Texts.colExpires locale) (\k -> Maybe.map (expiryDay locale) k.expiresAt |> Maybe.withDefault (Texts.noExpiry locale)) [ Table.width 170 ]
    , Table.text (Table.columnId "used")
        (Texts.colLastUsed locale)
        (\k ->
            if k.lastUsedAt == Nothing then
                Texts.neverUsed locale

            else
                relative settings k.lastUsedAt
                    ++ (if String.isEmpty k.lastUsedIp then
                            ""

                        else
                            " (" ++ k.lastUsedIp ++ ")"
                       )
        )
        [ Table.width 220, Table.unsortable ]
    ]


rowMenu : Context -> ApiKey -> List (Menu.Item Msg)
rowMenu context key =
    let
        locale =
            Settings.locale context.settings
    in
    (if key.status == "active" && Context.canInTenant context "apikey.rotate" then
        List.map
            (\hours ->
                Menu.item (Texts.rotateItem locale hours)
                    (if hours == 0 then
                        AskRotate key

                     else
                        Rotate key hours
                    )
                    |> Menu.withIcon Icon.refresh
            )
            [ 24, 72, 1, 0 ]

     else
        []
    )
        ++ (if (key.status == "active" || key.status == "rotating") && Context.canInTenant context "apikey.revoke" then
                [ Menu.item (Texts.revokeLabel locale) (Ask key) |> Menu.danger |> Menu.withIcon Icon.trash ]

            else
                []
           )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings

        revoke =
            case model.revoking of
                Just key ->
                    [ ConfirmDialog.view DialogMsg
                        [ ConfirmDialog.message (Texts.revokeMessage locale)
                        , ConfirmDialog.confirmLabel (Texts.revokeLabel locale)
                        , ConfirmDialog.tone Theme.Danger
                        , ConfirmDialog.typeToConfirm key.name
                        , ConfirmDialog.onConfirm ConfirmRevoke
                        , ConfirmDialog.onCancel CancelRevoke
                        , ConfirmDialog.settings context.settings
                        ]
                        model.dialog
                        (Texts.revokeQuestion locale key.name)
                    ]

                Nothing ->
                    []

        secret =
            SecretDialog.overlay context.settings SecretMsg { title = Texts.secretTitle locale, intro = Texts.secretIntro locale, label = Texts.secretLabel locale } model.secret

        rotate =
            Ask.overlay context.settings RotateMsg (\key -> Texts.rotateQuestion locale key.name) model.rotating

        check =
            if model.checking then
                [ Modal.view CheckMsg
                    [ Modal.small
                    , Modal.onRequestClose CloseCheck
                    , Modal.footer
                        [ Button.view [ Button.secondary, Button.id "api-key-check-close", Button.onClick CloseCheck, Button.settings context.settings ] (Texts.doneLabel locale)
                        , Button.view [ Button.primary, Button.id "api-key-check-run", Button.onClick RunCheck, Button.settings context.settings ] (Texts.checkAction locale)
                        ]
                    , Modal.settings context.settings
                    ]
                    model.checkDialog
                    (Texts.checkTitle locale)
                    [ Layout.stack [ Layout.gap 3 ]
                        [ Text.caption (Texts.checkIntro locale)
                        , TextInput.view
                            [ TextInput.id "api-key-check-value"
                            , TextInput.label (Texts.checkLabel locale)
                            , TextInput.value model.checkValue
                            , TextInput.onInput CheckInput
                            , TextInput.onEnter RunCheck
                            , TextInput.settings context.settings
                            ]
                        , case model.checkResult of
                            Just result ->
                                if result.found then
                                    Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "api-key-check-result", Alert.settings context.settings ] (Texts.checkFound locale result.name result.prefix result.status)

                                else
                                    Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.id "api-key-check-result", Alert.settings context.settings ] (Texts.checkNone locale)

                            Nothing ->
                                Html.text ""
                        ]
                    ]
                ]

            else
                []
    in
    revoke ++ rotate ++ secret ++ check ++ [ detailDrawer context model ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        actions =
            Button.view [ Button.secondary, Button.id "api-keys-check", Button.onClick OpenCheck, Button.settings context.settings ] (Texts.checkAction locale)
                :: (if Context.canInTenant context "apikey.create" then
                        [ Button.view
                            [ Button.primary
                            , Button.id "api-keys-new"
                            , Button.icon Icon.plus
                            , Button.href (Link.internal (Route.href (Route.TenantApiKeyNew model.tenantId)))
                            , Button.settings context.settings
                            ]
                            (Texts.emptyAction locale)
                        ]

                    else
                        []
                   )
    in
    { header = Ui.pageHeader { title = Texts.tableLabel locale, subtitle = Texts.listIntro locale, actions = actions }
    , body =
        Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ] model.listing (body context model))
    }


body : Context -> Model -> Keys.Listing -> List (Html Msg)
body context model listing =
    let
        locale =
            Settings.locale context.settings

        shown =
            List.filter (matches context.settings model.pill) listing.items
    in
    [ Text.caption (Texts.limitLine locale listing.active listing.limit)
    , Radio.view
        [ Radio.id "api-keys-pills"
        , Radio.label (Texts.tableLabel locale)
        , Radio.selected (Just model.pill)
        , Radio.onChange Pill
        , Radio.horizontal
        , Radio.options (List.map (\pill -> Radio.option pill (Texts.pillName locale pill)) Texts.pills)
        ]
    , Table.view TableMsg
        [ Table.ariaLabel (Texts.tableLabel locale)
        , Table.settings context.settings
        , Table.columns (columns context.settings)
        , Table.remote (Remote.Loaded shown)
        , Table.rowId Ids.int .id
        , Table.rowActions (rowMenu context)
        , Table.onRowClick Open
        , Table.currentRow (\row -> Just row.id == model.openId)
        , Table.emptyState [ EmptyState.title (Texts.emptyTitle locale), EmptyState.description (Texts.emptyText locale) ]
        ]
        model.table
    ]


detailDrawer : Context -> Model -> Overlay Msg
detailDrawer context model =
    let
        locale =
            Settings.locale context.settings
    in
    Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseDrawer
        , Drawer.footer [ Button.view [ Button.secondary, Button.id "api-key-drawer-close", Button.onClick CloseDrawer, Button.settings context.settings ] (Texts.closeLabel locale) ]
        , Drawer.settings context.settings
        ]
        model.drawer
        (Texts.drawerTitle locale)
        [ RemoteView.view [ RemoteView.settings context.settings ] model.detail (detailBody context model.tenantId) |> Layout.stack [ Layout.gap 4 ] ]


detailBody : Context -> Int -> Keys.Trail -> List (Html Msg)
detailBody context tenantId { key, events, perDay } =
    let
        locale =
            Settings.locale context.settings

        when moment =
            Maybe.map (Settings.dateTime context.settings) moment |> Maybe.withDefault "-"
    in
    [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings context.settings ]
        [ DescriptionList.text (Texts.colName locale) key.name
        , DescriptionList.text (Texts.colPrefix locale) (key.prefix ++ "..." ++ key.last4)
        , DescriptionList.text (Texts.colEnv locale) (Texts.envName locale key.env)
        , DescriptionList.text (Texts.colStatus locale) (Texts.statusName locale key.status)
        , DescriptionList.values (Texts.colScopes locale) (List.map (\scope -> Tag.view [ Tag.settings context.settings ] scope) key.scopes)
        , DescriptionList.text (Texts.ipsLabel locale)
            (if List.isEmpty key.ipAllowlist then
                Texts.anyAddress locale

             else
                String.join ", " key.ipAllowlist
            )
        , DescriptionList.text (Texts.createdByLabel locale) key.createdBy
        , DescriptionList.text (Texts.colCreated locale) (Settings.dateTime context.settings key.createdAt)
        , DescriptionList.text (Texts.colExpires locale) (Maybe.map (expiryDay locale >> Texts.throughDay locale) key.expiresAt |> Maybe.withDefault (Texts.noExpiry locale))
        , DescriptionList.text (Texts.colLastUsed locale)
            (if key.lastUsedAt == Nothing then
                Texts.neverUsed locale

             else
                when key.lastUsedAt
                    ++ (if String.isEmpty key.lastUsedIp then
                            ""

                        else
                            " (" ++ key.lastUsedIp ++ ")"
                       )
            )
        , DescriptionList.text (Texts.graceLabel locale) (when key.graceEndsAt)
        ]
    , Text.strong (RequestTexts.perDayLabel locale)
    , Chart.sparkline
        [ Chart.ariaLabel (RequestTexts.perDayLabel locale), Chart.area, Chart.height 40 ]
        (List.map toFloat perDay)
    , Link.view [ Link.settings context.settings ]
        (Link.internal (Route.href (Route.TenantApiRequests tenantId) ++ "?search=" ++ Url.percentEncode key.prefix))
        (RequestTexts.keyLink locale)
    , Text.strong (Texts.trailTitle locale)
    , if List.isEmpty events then
        Text.caption (Texts.noTrail locale)

      else
        Layout.stack [ Layout.gap 2 ] (List.map (\line -> Html.div [] [ Text.caption line ]) events)
    ]
