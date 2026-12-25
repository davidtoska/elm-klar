module Page.OrgClosed exposing (Model, Msg, enter, init, update, view)

{-| Organisation closed (screen 38, S20): the only page a member of a closed organisation reaches.
It says when the organisation was closed and when its data is removed, offers the three CSV files
(`org.update`) and, for whoever holds `billing.cancel`, Restore organisation: the tenant is active
again with a period that starts today. Main shows it in place of every other page.
-}

import Api
import Api.Json as Json
import Browser.Navigation as Navigation
import Context exposing (Context, Out(..))
import Copy.Change as Texts
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Time
import Ui


type alias Info =
    { name : String
    , closedAt : Maybe Time.Posix
    , deleteAfter : Maybe String
    }


type alias Model =
    { tenant : Int
    , info : Remote Info
    , busy : Bool
    , keys : Api.Keys
    }


type Msg
    = GotInfo Int (Result Api.Failure Info)
    | Retry
    | Restore
    | Restored (Result Api.Failure ())


init : Model
init =
    { tenant = 0, info = Remote.NotAsked, busy = False, keys = Api.initKeys }


infoDecoder : Decoder Info
infoDecoder =
    Decode.map3 Info
        (Decode.field "name" Decode.string)
        (Decode.field "closedAt" (Decode.nullable Json.moment))
        (Decode.field "deleteAfter" (Decode.nullable Decode.string))


enter : Context -> Model -> ( Model, Cmd Msg, List Out )
enter context model =
    case context.tenantId of
        Just tenant ->
            ( { model
                | tenant = tenant
                , info =
                    if model.tenant == tenant then
                        Remote.refresh model.info

                    else
                        Remote.Loading
                , keys = Api.initKeys
              }
            , fetch context tenant
            , []
            )

        Nothing ->
            ( model, Cmd.none, [] )


fetch : Context -> Int -> Cmd Msg
fetch context tenant =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/tenants/" ++ String.fromInt tenant
        , key = ""
        , body = Nothing
        , decoder = infoDecoder
        , toMsg = GotInfo tenant
        }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        GotInfo tenant result ->
            if tenant /= model.tenant then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok info ->
                        ( { model | info = Remote.Loaded info }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | info = Remote.settle model.info (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            ( { model | info = Remote.Loading }, fetch context model.tenant, [] )

        Restore ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    ( key, keys ) =
                        Api.takeKey context.keySeed model.keys
                in
                ( { model | busy = True, keys = keys }
                , Api.request
                    { locale = Settings.locale context.settings
                    , method = "POST"
                    , path = "/api/tenants/" ++ String.fromInt model.tenant ++ "/restore"
                    , key = key
                    , body = Just (Encode.object [])
                    , decoder = Decode.succeed ()
                    , toMsg = Restored
                    }
                , []
                )

        Restored result ->
            let
                settled =
                    { model | busy = False, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok () ->
                    -- The session says the organisation is closed until it is read again: load the page anew.
                    ( settled, Navigation.load "/", [] )

                Err failure ->
                    if failure.status == 401 then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else
                        ( settled, Cmd.none, [ Notify Theme.Danger failure.message ] )


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        mayDownload =
            Context.can context "org.update"

        mayRestore =
            Context.can context "billing.cancel"

        download id label name tail =
            Button.view
                [ Button.secondary
                , Button.id id
                , Button.icon Icon.download
                , Button.href (Link.serverFile { url = "/api/tenants/" ++ String.fromInt model.tenant ++ "/closure/" ++ tail, fileName = name })
                , Button.settings context.settings
                ]
                label
    in
    { header = Ui.pageHeader { title = Texts.closedTitle locale, subtitle = "", actions = [] }
    , body =
        Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                model.info
                (\info ->
                    [ Card.view [ Card.title (Texts.closedTitle locale) ]
                        [ Layout.stack [ Layout.gap 3, Layout.id "org-closed" ]
                            ([ Text.paragraph (Texts.closedBody locale { download = mayDownload, restore = mayRestore } info.name (info.closedAt |> Maybe.map (Format.date locale << Date.fromPosix (Settings.zone context.settings)) |> Maybe.withDefault "-")) ]
                                ++ (case info.deleteAfter of
                                        Just day ->
                                            [ Text.caption (Texts.closedDelete locale (Date.fromIso day |> Maybe.map (Format.date locale) |> Maybe.withDefault day)) ]

                                        Nothing ->
                                            []
                                   )
                                ++ (if mayDownload then
                                        [ Text.strong (Texts.closedDownloads locale)
                                        , Layout.row [ Layout.gap 2, Layout.wrap ]
                                            [ download "closed-members" (Texts.downloadMembers locale) "members.csv" "members.csv"
                                            , download "closed-invoices" (Texts.downloadInvoices locale) "invoices.csv" "invoices.csv"
                                            , download "closed-audit" (Texts.downloadAudit locale) "audit.csv" "audit.csv"
                                            ]
                                        ]

                                    else
                                        []
                                   )
                                ++ [ if mayRestore then
                                        Layout.stack [ Layout.gap 2, Layout.alignStart ]
                                            [ Text.paragraph (Texts.restoreBilling locale)
                                            , Button.view [ Button.primary, Button.id "closed-restore", Button.loading model.busy, Button.onClick Restore, Button.settings context.settings ] (Texts.restore locale)
                                            ]

                                     else
                                        Text.caption (Texts.noRestoreRight locale)
                                   ]
                            )
                        ]
                    ]
                )
            )
    }
