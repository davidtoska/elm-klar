module Page.Members exposing (Model, Msg, enter, init, update, view)

{-| The members of one tenant: a `ServerList` whose query lives in the address, with a filter bar
on status and second factor. Bulk work and the member page arrive with S5.
-}

import Api
import Api.Json as Json
import Api.Members as Members exposing (Member)
import Context exposing (Context, Out(..))
import Copy.Overview as Texts
import Html exposing (Html)
import Klar.Avatar as Avatar
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui


type alias Model =
    { tenantId : Int
    , list : ServerList.State Int Member
    , shown : Maybe String
    }


type Msg
    = ListMsg (ServerList.Msg Member)
    | Answered Int ServerList.Request (Result Api.Failure (ServerList.Answer Member))


fresh : ServerList.State Int Member
fresh =
    (ServerList.init "members" []).state


init : Model
init =
    { tenantId = 0, list = fresh, shown = Nothing }


{-| The route was entered, or its address changed. A list of another tenant starts again; the
address that says what the list already shows is left alone (see `Page.Tenants.enter`).
-}
enter : Context -> Int -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId query model =
    let
        base =
            if model.tenantId == tenantId then
                model

            else
                { tenantId = tenantId, list = fresh, shown = Nothing }

        step =
            ServerList.fromQueryString query base.list
    in
    if base.shown == Just (ServerList.toQueryString step.state) then
        ( base, Cmd.none, [] )

    else
        follow context base step


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered tenantId request result ->
            if tenantId /= model.tenantId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            follow context model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

                    Ok answer ->
                        follow context model (ServerList.update (ServerList.got request (Ok answer)) model.list)


follow : Context -> Model -> ServerList.Step Int Member -> ( Model, Cmd Msg, List Out )
follow context model step =
    let
        locale =
            Settings.locale context.settings
    in
    ( { model
        | list = step.state
        , shown =
            if List.isEmpty step.requests then
                model.shown

            else
                Just (ServerList.toQueryString step.state)
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map
                (\request ->
                    Api.request
                        { locale = locale
                        , method = "GET"
                        , path = Api.listUrl ("tenants/" ++ String.fromInt model.tenantId ++ "/members") (Members.listParams (fields locale) request) request
                        , key = ""
                        , body = Nothing
                        , decoder = Json.answer Members.memberDecoder
                        , toMsg = Answered model.tenantId request
                        }
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (withQuery model.tenantId (ServerList.toQueryString step.state)) ]
    )


withQuery : Int -> String -> String
withQuery tenantId query =
    if String.isEmpty query then
        Route.href (Route.TenantMembers tenantId)

    else
        Route.href (Route.TenantMembers tenantId) ++ "?" ++ query


fields : Locale -> List (Rule.Field Member)
fields locale =
    let
        pick id label values name read =
            Rule.choiceField id label (List.map (\value -> { value = value, label = name value }) values) read
                |> Rule.withOperators [ Rule.Is ]
    in
    [ pick "status" (Texts.filterStatus locale) Members.statuses (Texts.memberStatus locale) (\m -> statusOf m)
    , pick "mfa" (Texts.filterMfa locale) Members.mfaKinds (Texts.mfaName locale) .mfa
    ]


statusOf : Member -> String
statusOf member =
    if member.active then
        "active"

    else
        "inactive"


columns : Settings.Settings -> List (Table.Column Member Msg)
columns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "name")
        (Texts.colMember locale)
        .name
        [ Table.minWidth 260
        , Table.cell
            (\m ->
                Layout.row [ Layout.gap 2, Layout.alignCenter ]
                    [ Avatar.view [ Avatar.decorative, Avatar.settings settings ] m.name
                    , Layout.stack [ Layout.gap 0 ]
                        [ Text.strong m.name
                        , Text.caption m.email
                        ]
                    ]
            )
        ]
    , Table.text (Table.columnId "role") (Texts.colRole locale) .roleName [ Table.width 160 ]
    , Table.badge (Table.columnId "status")
        (Texts.colStatus locale)
        (\m ->
            if m.active then
                ( Theme.Success, Texts.memberStatus locale "active" )

            else
                ( Theme.Neutral, Texts.memberStatus locale "inactive" )
        )
        [ Table.width 140 ]
    , Table.text (Table.columnId "mfa") (Texts.colMfa locale) (\m -> Texts.mfaName locale m.mfa) [ Table.unsortable, Table.width 170 ]
    , Table.dateTime (Table.columnId "lastSeen") (Texts.colLastSeen locale) .lastSeenAt [ Table.width 170 ]
    , Table.dateTime (Table.columnId "created") (Texts.colJoined locale) .createdAt [ Table.width 170 ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header =
        Ui.pageHeader { title = Texts.membersTableLabel locale, subtitle = Texts.membersIntro locale, actions = [] }
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.ariaLabel (Texts.membersFilterLabel locale)
                , FilterBar.settings context.settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (Texts.membersTableLabel locale)
                , Table.settings context.settings
                , Table.columns (columns context.settings)
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (Texts.searchMembers locale)
                , Table.pageSizes [ 25, 50, 100 ]
                ]
                model.list
            ]
    }
