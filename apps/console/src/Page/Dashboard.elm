module Page.Dashboard exposing (Model, Msg, enter, init, update, view)

{-| The staff dashboard: four tiles, each with its own endpoint, its own `Remote` and its own
retry, so one failing tile leaves the other three drawn. A tile opens the list it counts.
-}

import Api
import Api.Dashboard as Dashboard exposing (Counts, Tile(..))
import Context exposing (Context, Out(..))
import Copy
import Copy.Overview as Texts
import Html exposing (Html)
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Stat as Stat
import Route
import Ui


type alias Model =
    { tenants : Remote Counts
    , trials : Remote Counts
    , members : Remote Counts
    , invitations : Remote Counts
    }


type Msg
    = Got Tile (Result Api.Failure Counts)
    | Retry Tile
    | Open Tile


init : Model
init =
    { tenants = Remote.NotAsked
    , trials = Remote.NotAsked
    , members = Remote.NotAsked
    , invitations = Remote.NotAsked
    }


read : Tile -> Model -> Remote Counts
read tile model =
    case tile of
        ActiveTenants ->
            model.tenants

        TrialsEnding ->
            model.trials

        ActiveMembers ->
            model.members

        PendingInvitations ->
            model.invitations


write : Tile -> Remote Counts -> Model -> Model
write tile remote model =
    case tile of
        ActiveTenants ->
            { model | tenants = remote }

        TrialsEnding ->
            { model | trials = remote }

        ActiveMembers ->
            { model | members = remote }

        PendingInvitations ->
            { model | invitations = remote }


fetch : Context -> Tile -> Cmd Msg
fetch context tile =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = Dashboard.path tile
        , key = ""
        , body = Nothing
        , decoder = Dashboard.countsDecoder tile
        , toMsg = Got tile
        }


{-| Every visit asks for all four again; what was drawn stays until the answer comes.
-}
enter : Context -> Model -> ( Model, Cmd Msg, List Out )
enter context model =
    ( List.foldl (\tile m -> write tile (Remote.refresh (read tile m)) m) model Dashboard.all
    , Cmd.batch (List.map (fetch context) Dashboard.all)
    , []
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        Got tile (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( write tile (Remote.settle (read tile model) (Err (Api.toProblem failure))) model, Cmd.none, [] )

        Got tile (Ok counts) ->
            ( write tile (Remote.settle (read tile model) (Ok counts)) model, Cmd.none, [] )

        Retry tile ->
            ( write tile (Remote.refresh (read tile model)) model, fetch context tile, [] )

        Open _ ->
            -- The filtered lists arrive with the Tenants list's quick filters (S4).
            ( model, Cmd.none, [ Go (Route.href Route.Tenants) ] )


viewTile : Context -> Model -> Tile -> Html Msg
viewTile context model which =
    let
        locale =
            Settings.locale context.settings

        label =
            case which of
                ActiveTenants ->
                    Texts.tileActiveTenants locale

                TrialsEnding ->
                    Texts.tileTrials locale

                ActiveMembers ->
                    Texts.tileMembers locale

                PendingInvitations ->
                    Texts.tileInvitations locale

        caption counts =
            case which of
                ActiveTenants ->
                    Texts.tileActiveCaption locale counts.other

                TrialsEnding ->
                    Texts.tileTrialsCaption locale counts.other

                ActiveMembers ->
                    Texts.tileMembersCaption locale counts.other

                PendingInvitations ->
                    Texts.tileInvitationsCaption locale counts.other

        icon =
            case which of
                ActiveTenants ->
                    Icon.building

                TrialsEnding ->
                    Icon.clock

                ActiveMembers ->
                    Icon.users

                PendingInvitations ->
                    Icon.mail
    in
    Stat.view
        [ Stat.label label
        , Stat.icon icon
        , Stat.id ("tile-" ++ Dashboard.path which)
        , Stat.settings context.settings
        , Stat.onClick (Open which)
        , Stat.onRetry (Retry which)
        , Stat.remote (read which model) (\counts -> [ Stat.int counts.main, Stat.caption (caption counts) ])
        ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header = Ui.pageHeader { title = Copy.dashboard locale, subtitle = Texts.dashboardIntro locale, actions = [] }
    , body =
        Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
            (List.map (viewTile context model) Dashboard.all)
    }
