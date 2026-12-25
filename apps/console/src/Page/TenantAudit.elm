module Page.TenantAudit exposing (Model, Msg, enter, init, refresh, update, view)

{-| The audit log of one organisation (screen 18): an `AuditLog` of its own rows, newest first,
with "Show more" and a CSV export. The page asks for the first `wanted` rows each time (25, then
25 more on every "Show more"), so a refresh keeps what was loaded and shows the new rows on top.
-}

import Api
import Api.Audit as Audit exposing (Row)
import Api.Json as Json
import Context exposing (Context, Out(..))
import Copy
import Copy.Audit as Texts
import Copy.AuditSentence as AuditSentence
import Html exposing (Html)
import Klar.AuditLog as AuditLog
import Klar.Button as Button
import Klar.Diff as Diff
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Ui
import Url.Builder


type alias Model =
    { tenantId : Int
    , wanted : Int
    , total : Int
    , entries : Remote (List Row)
    }


type Msg
    = Got Int (Result Api.Failure (ServerList.Answer Row))
    | LoadMore
    | Retry


pageStep : Int
pageStep =
    25


init : Model
init =
    { tenantId = 0, wanted = pageStep, total = 0, entries = Remote.NotAsked }


fetch : Context -> Model -> Cmd Msg
fetch context model =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path =
            Url.Builder.absolute [ "api", "tenants", String.fromInt model.tenantId, "audit" ]
                [ Url.Builder.int "pageSize" model.wanted ]
        , key = ""
        , body = Nothing
        , decoder = Json.answer Audit.decoder
        , toMsg = Got model.tenantId
        }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId model =
    let
        next =
            if model.tenantId == tenantId then
                { model | entries = Remote.refresh model.entries }

            else
                { init | tenantId = tenantId, entries = Remote.Loading }
    in
    ( next, fetch context next, [] )


{-| New rows were written somewhere: ask again for the rows on screen.
-}
refresh : Context -> Model -> ( Model, Cmd Msg, List Out )
refresh context model =
    if model.tenantId == 0 then
        ( model, Cmd.none, [] )

    else
        ( { model | entries = Remote.refresh model.entries }, fetch context model, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        Got id result ->
            if id /= model.tenantId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok answer ->
                        ( { model | entries = Remote.settle model.entries (Ok answer.rows), total = Maybe.withDefault 0 answer.total }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | entries = Remote.settle model.entries (Err (Api.toProblem failure)) }, Cmd.none, [] )

        LoadMore ->
            let
                next =
                    { model | wanted = min 200 (model.wanted + pageStep), entries = Remote.refresh model.entries }
            in
            ( next, fetch context next, [] )

        Retry ->
            let
                next =
                    { model | entries = Remote.refresh model.entries }
            in
            ( next, fetch context next, [] )


entry : Context -> Row -> AuditLog.Entry Int
entry context row =
    let
        locale =
            Settings.locale context.settings

        sentence =
            AuditSentence.sentence locale row.summary

        title =
            Texts.actionName locale row.action row.summary

        base =
            AuditLog.entry { id = row.id, actor = row.userName, action = title, at = row.at }
                |> (if sentence == title then
                        identity

                    else
                        AuditLog.withDetail sentence
                   )

        acting =
            if row.onBehalfOfId > 0 then
                AuditLog.withActingAs row.onBehalfOfName base

            else
                base
    in
    if List.isEmpty row.changes then
        acting

    else
        AuditLog.withDiff (Diff.fields (List.map (\c -> { label = c.field, before = c.before, after = c.after }) row.changes)) acting


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        shownCount =
            Remote.toMaybe model.entries |> Maybe.map List.length |> Maybe.withDefault 0

        more =
            if shownCount < model.total && model.wanted < 200 then
                [ AuditLog.onLoadMore LoadMore ]

            else
                []

        export =
            Button.view
                [ Button.secondary
                , Button.id "tenant-audit-export"
                , Button.icon Icon.download
                , Button.href (Link.serverFile { url = "/api/tenants/" ++ String.fromInt model.tenantId ++ "/audit/export.csv", fileName = "audit.csv" })
                , Button.settings context.settings
                ]
                (Texts.exportCsv locale)
    in
    { header = Ui.pageHeader { title = Copy.auditLog locale, subtitle = Texts.tenantIntro locale (context.user.kind == "staff"), actions = [ export ] }
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ AuditLog.view
                ([ AuditLog.id "tenant-audit"
                 , AuditLog.onRetry Retry
                 , AuditLog.settings context.settings
                 ]
                    ++ more
                )
                { label = Texts.trailLabel locale
                , ids = Ids.int
                , entries = Remote.map (List.map (entry context)) model.entries
                }
            ]
    }
