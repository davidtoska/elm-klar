module Page.Journal exposing (Model, Msg, enter, init, update, view)

{-| The journal: a `ServerList` whose query lives in the address (`/journal?page=2`).
-}

import Api
import Api.Journal
import Context exposing (Context)
import Copy
import Copy.Lists as Lists
import Html exposing (Html)
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int Api.Journal.EntryRow }


type Msg
    = ListMsg (ServerList.Msg Api.Journal.EntryRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Api.Journal.EntryRow))


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "journal" []).state }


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


follow : Model -> ServerList.Step Int Api.Journal.EntryRow -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { path = "journal"
                , route = Route.Journal
                , params = []
                , decoder = Api.Journal.entryRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state }, cmd, effect )


columns : Settings.Settings -> Locale -> List (Table.Column Api.Journal.EntryRow Msg)
columns settings locale =
    [ Table.text (Table.columnId "number") (Lists.number locale) .number [ Table.width 130, Table.cell (\e -> ListKit.link settings (Route.JournalDetail e.id) e.number) ]
    , Table.text (Table.columnId "date") (Lists.date locale) (\e -> Ui.date settings e.date) [ Table.width 130 ]
    , Table.text (Table.columnId "memo") (Lists.memo locale) .memo [ Table.minWidth 260 ]
    , Table.text (Table.columnId "currency") (Lists.currency locale) .currency [ Table.unsortable, Table.width 90 ]
    , Table.money (Table.columnId "total") (Lists.total locale) .baseTotal []
    , Table.int (Table.columnId "lines") (Lists.lines locale) .lines [ Table.alignRight, Table.width 90 ]
    , Table.badge (Table.columnId "status")
        (Lists.status locale)
        (\e ->
            if e.status == "posted" then
                ( Theme.Success, Lists.posted locale )

            else
                ( Theme.Warning, Lists.reversed locale )
        )
        [ Table.unsortable ]
    , Table.text (Table.columnId "createdBy") (Lists.createdBy locale) .createdBy [ Table.unsortable ]
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    ListKit.frame context
        { title = Copy.journal locale
        , intro = Lists.journalIntro locale
        , actions = ListKit.newButton context "journal.post" Route.JournalNew (Copy.newEntry locale)
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (Lists.journalLabel locale)
            , Table.settings context.settings
            , Table.columns (columns context.settings locale)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (Lists.search locale)
            , Table.pageSizes [ 25, 50, 100 ]
            ]
            model.list
        )
