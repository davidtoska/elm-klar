module Page.SupportAccess exposing (Model, Msg, enter, init, overlays, update, view)

{-| The customer's consent to support access (screen 15): off, 24 hours, 7 days or until
withdrawn, and the past support sessions of the tenant. Only a member who holds `security.manage`
can change it; staff see the state and the reason they cannot. Every change opens a
`ConfirmDialog` that says what happens (switching off ends running sessions at once).
-}

import Api
import Api.Impersonation as Impersonation exposing (Access, Row)
import Context exposing (Context, Out(..))
import Copy
import Copy.Support as Texts
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


type alias Model =
    { tenantId : Int
    , access : Remote Access
    , asked : Maybe String
    , dialog : ConfirmDialog.State
    , table : Table.State Int
    , keys : Api.Keys
    }


type Msg
    = Got Int (Result Api.Failure Access)
    | Retry
    | Choose String
    | DialogMsg ConfirmDialog.Msg
    | Confirm
    | Cancel
    | Saved String (Result Api.Failure Access)
    | TableMsg Table.Msg


init : Model
init =
    { tenantId = 0
    , access = Remote.NotAsked
    , asked = Nothing
    , dialog = ConfirmDialog.init "support-access-dialog"
    , table = Table.init "support-sessions-past"
    , keys = Api.initKeys "support-access"
    }


path : Int -> String
path tenantId =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/support-access"


fetch : Context -> Int -> Cmd Msg
fetch context tenantId =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = path tenantId
        , key = ""
        , body = Nothing
        , decoder = Impersonation.accessDecoder
        , toMsg = Got tenantId
        }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId model =
    let
        base =
            if model.tenantId == tenantId then
                model

            else
                { init | tenantId = tenantId, keys = Api.initKeys (context.keySeed ++ "-support-" ++ String.fromInt tenantId) }
    in
    ( { base | access = Remote.refresh base.access }, fetch context tenantId, [] )


failed : Api.Failure -> List Out
failed failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger failure.message ]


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
                    Ok access ->
                        ( { model | access = Remote.Loaded access }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | access = Remote.settle model.access (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            ( { model | access = Remote.refresh model.access }, fetch context model.tenantId, [] )

        Choose value ->
            case Remote.toMaybe model.access of
                Just access ->
                    if value == access.choice then
                        ( model, Cmd.none, [] )

                    else
                        let
                            ( dialog, cmd ) =
                                ConfirmDialog.open "support-access-choice" model.dialog
                        in
                        ( { model | dialog = dialog, asked = Just value }, Cmd.map DialogMsg cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        Cancel ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, [] )

            else
                closeDialog model

        Confirm ->
            case model.asked of
                Just value ->
                    if ConfirmDialog.isBusy model.dialog then
                        ( model, Cmd.none, [] )

                    else
                        let
                            ( key, keys ) =
                                Api.takeKey model.keys
                        in
                        ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }
                        , Api.request
                            { locale = locale
                            , method = "PUT"
                            , path = path model.tenantId
                            , key = key
                            , body = Just (Encode.object [ ( "until", Encode.string value ) ])
                            , decoder = Impersonation.accessDecoder
                            , toMsg = Saved value
                            }
                        , []
                        )

                Nothing ->
                    ( model, Cmd.none, [] )

        Saved value result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Ok access ->
                    let
                        ( closed, cmd, _ ) =
                            closeDialog { settled | access = Remote.Loaded access }
                    in
                    ( closed, cmd, [ Notify Theme.Success (Texts.accessChanged locale value) ] )

                Err failure ->
                    ( { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) settled.dialog }
                    , Cmd.none
                    , if failure.status == 401 then
                        [ SessionEnded ]

                      else
                        []
                    )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )


closeDialog : Model -> ( Model, Cmd Msg, List Out )
closeDialog model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, asked = Nothing }, Cmd.map DialogMsg cmd, [] )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    case model.asked of
        Just value ->
            let
                locale =
                    Settings.locale context.settings
            in
            [ ConfirmDialog.view DialogMsg
                [ ConfirmDialog.message (Texts.confirmMessage locale value)
                , ConfirmDialog.confirmLabel (Texts.confirmLabel locale value)
                , ConfirmDialog.tone
                    (if value == "off" then
                        Theme.Warning

                     else
                        Theme.Info
                    )
                , ConfirmDialog.onConfirm Confirm
                , ConfirmDialog.onCancel Cancel
                , ConfirmDialog.settings context.settings
                ]
                model.dialog
                (Texts.confirmQuestion locale value)
            ]

        Nothing ->
            []


modeTone : String -> Theme.Tone
modeTone mode =
    if mode == "write" then
        Theme.Warning

    else
        Theme.Neutral


columns : Context -> List (Table.Column Row Msg)
columns context =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.dateTime (Table.columnId "started") (Texts.colStarted locale) .startedAt [ Table.width 170 ]
    , Table.text (Table.columnId "staff") (Texts.colStaff locale) .staffName [ Table.width 160 ]
    , Table.text (Table.columnId "member") (Texts.colMember locale) .memberName [ Table.width 160 ]
    , Table.text (Table.columnId "reason") (Texts.colReason locale) .reason [ Table.minWidth 240 ]
    , Table.badge (Table.columnId "mode") (Texts.colMode locale) (\r -> ( modeTone r.mode, Texts.modeName locale r.mode )) [ Table.width 150 ]
    , Table.text (Table.columnId "status")
        (Texts.colStatus locale)
        (\r ->
            if r.status == "active" then
                Texts.statusName locale "active"

            else
                Texts.endReasonName locale r.endReason
        )
        [ Table.width 170 ]
    ]


body : Context -> Model -> Access -> List (Html Msg)
body context model access =
    let
        locale =
            Settings.locale context.settings

        canChange =
            context.user.kind == "member" && Context.can context "security.manage"

        stateText =
            Texts.accessState locale access.choice (Maybe.map (Settings.dateTime context.settings) access.untilAt)

        notice =
            if canChange then
                []

            else
                [ Alert.view [ Alert.tone Theme.Info, Alert.title (Texts.accessOnlyCustomerTitle locale), Alert.settings context.settings ] (Texts.accessOnlyCustomer locale) ]
    in
    [ Card.view [ Card.title (Texts.choiceLabel locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            (notice
                ++ [ Text.paragraph stateText
                   , Radio.view
                        [ Radio.label (Texts.choiceLabel locale)
                        , Radio.id "support-access-choice"
                        , Radio.options
                            (List.map
                                (\choice -> Radio.option choice (Texts.choiceName locale choice) |> Radio.withDescription (Texts.choiceHint locale choice))
                                [ "off", "24h", "7d", "open" ]
                            )
                        , Radio.selected (Just access.choice)
                        , Radio.onChange Choose
                        , Radio.disabled (not canChange)
                        ]
                   ]
            )
        ]
    , Card.view [ Card.title (Texts.pastTitle locale) ]
        [ Table.view TableMsg
            [ Table.ariaLabel (Texts.pastLabel locale)
            , Table.settings context.settings
            , Table.columns (columns context)
            , Table.remote (Remote.Loaded access.sessions)
            , Table.rowId Ids.int .id
            , Table.emptyState [ EmptyState.title (Texts.pastEmpty locale) ]
            ]
            model.table
        ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header = Ui.pageHeader { title = Copy.supportAccess locale, subtitle = Texts.accessIntro locale, actions = [] }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ] model.access (body context model))
    }
