module Page.Accounts exposing (Model, Msg, enter, init, update, view)

{-| The chart of accounts: a `ServerList` whose query lives in the address (`/accounts?page=2`).
-}

import Api
import Api.Accounts
import Context exposing (Context)
import Copy
import Copy.Lists as Lists
import Html exposing (Html)
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int Api.Accounts.Account }


type Msg
    = ListMsg (ServerList.Msg Api.Accounts.Account)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Api.Accounts.Account))


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "accounts" []).state }


{-| The route was entered, or its address changed: put the list where the address says.
-}
enter : String -> Model -> ( Model, Cmd Msg, Effect )
enter query model =
    if ListKit.written [] query model.list then
        ( model, Cmd.none, NoEffect )

    else
        follow model (ServerList.fromQueryString query model.list)


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        ListMsg inner ->
            follow model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )


follow : Model -> ServerList.Step Int Api.Accounts.Account -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { path = "accounts"
                , route = Route.Accounts
                , params = []
                , decoder = Api.Accounts.accountDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state }, cmd, effect )


columns : Settings.Settings -> Locale -> List (Table.Column Api.Accounts.Account Msg)
columns settings locale =
    [ Table.text (Table.columnId "code") (Lists.code locale) .code [ Table.width 110, Table.cell (\a -> ListKit.link settings (Route.AccountDetail a.id) a.code) ]
    , Table.text (Table.columnId "name") (Lists.name locale) .name [ Table.minWidth 220 ]
    , Table.badge (Table.columnId "kind")
        (Lists.kind locale)
        (\a -> ( Ui.kindTone a.kind, Lists.accountKind locale a.kind ))
        []
    , Table.text (Table.columnId "parent") (Lists.parent locale) .parentName [ Table.unsortable ]
    , Table.text (Table.columnId "postable")
        (Lists.postable locale)
        (\a ->
            if a.postable then
                Lists.yes locale

            else
                Lists.header locale
        )
        [ Table.unsortable ]
    , Table.money (Table.columnId "balance") (Lists.balance locale) .balance [ Table.unsortable ]
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    ListKit.frame context
        { title = Copy.accounts locale
        , intro = Lists.accountsIntro locale
        , actions = ListKit.newButton context "account.manage" Route.AccountNew (Copy.newAccount locale)
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (Lists.accountsLabel locale)
            , Table.settings context.settings
            , Table.columns (columns context.settings locale)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (Lists.search locale)
            , Table.pageSizes [ 25, 50, 100 ]
            ]
            model.list
        )
