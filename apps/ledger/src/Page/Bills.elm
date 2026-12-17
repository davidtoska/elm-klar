module Page.Bills exposing (Model, Msg, enter, init, update, view)

{-| The bills (screen 34): a `ServerList` with search, sort and page in the address, a status
filter (`?status=submitted`), and "New bill" for whoever may enter bills.
-}

import Api
import Api.Bills exposing (Bill)
import Context exposing (Context)
import Copy.Bills as B
import Copy.Customers as Words
import Copy.Lists as Lists
import Html exposing (Html)
import Klar.Button as Button
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListFilters as ListFilters
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { list : ServerList.State Int Bill
    , asked : Bool
    }


type Msg
    = ListMsg (ServerList.Msg Bill)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Bill))


init : Model
init =
    { list = (ServerList.init "bills" []).state, asked = False }


statuses : List String
statuses =
    [ "draft", "submitted", "approved", "rejected", "void" ]


paramSpecs : List ListFilters.Param
paramSpecs =
    [ { name = "status", accepts = \v -> List.member v statuses } ]


enter : String -> Model -> ( Model, Cmd Msg, Effect )
enter query model =
    let
        first =
            ServerList.fromQueryString query model.list

        step =
            case ListFilters.legacyRule paramSpecs query of
                Just rule ->
                    if ListFilters.hasRule query then
                        first

                    else
                        let
                            second =
                                ServerList.setRule rule first.state
                        in
                        if List.isEmpty second.requests then
                            first

                        else
                            { second | cmd = Cmd.batch [ first.cmd, second.cmd ] }

                Nothing ->
                    first
    in
    follow model
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh step.state

         else
            step
        )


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


follow : Model -> ServerList.Step Int Bill -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( state, cmd, effect ) =
            ListKit.followRule
                { path = "bills"
                , route = Route.Bills
                , params = ListFilters.paramsOf paramSpecs (ServerList.rule step.state)
                , decoder = Api.Bills.billDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, asked = model.asked || not (List.isEmpty step.requests) }, cmd, effect )


fields : Locale -> List (Rule.Field Bill)
fields locale =
    [ Rule.choiceField "status"
        (Lists.status locale)
        (List.map (\s -> { value = s, label = B.statusName locale s }) statuses)
        (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    ]


tone : String -> Theme.Tone
tone status =
    case status of
        "approved" ->
            Theme.Success

        "submitted" ->
            Theme.Warning

        "rejected" ->
            Theme.Danger

        _ ->
            Theme.Neutral


exportUrl : Model -> String
exportUrl model =
    let
        query =
            ServerList.query model.list

        search =
            if String.isEmpty (String.trim query.search) then
                []

            else
                [ Url.Builder.string "q" (String.trim query.search) ]
    in
    Url.Builder.absolute [ "api", "bills", "export.csv" ]
        (search ++ List.map (\( name, value ) -> Url.Builder.string name value) (ListFilters.paramsOf paramSpecs (ServerList.rule model.list)))


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        columns =
            [ Table.text (Table.columnId "number") (Lists.number locale) .number [ Table.width 120, Table.cell (\b -> ListKit.link settings (Route.BillDetail b.id) b.number) ]
            , Table.text (Table.columnId "supplier") (B.supplier locale) .supplierName [ Table.minWidth 220 ]
            , Table.text (Table.columnId "billDate") (B.billDate locale) (\b -> Ui.date settings b.billDate) [ Table.width 130 ]
            , Table.text (Table.columnId "dueDate") (B.dueDate locale) (\b -> Ui.date settings b.dueDate) [ Table.width 130 ]
            , Table.money (Table.columnId "gross") (Lists.gross locale) .gross []
            , Table.badge (Table.columnId "status") (Lists.status locale) (\b -> ( tone b.status, B.statusName locale b.status )) []
            ]
    in
    ListKit.frame context
        { title = B.bills locale
        , intro = B.intro locale
        , actions = ListKit.newButton context "bill.enter" Route.BillNew (B.newBill locale)
        }
        (Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ Layout.spacer
                , Button.view
                    [ Button.secondary
                    , Button.small
                    , Button.icon Icon.download
                    , Button.id "bill-export"
                    , Button.href (Link.serverFile { url = exportUrl model, fileName = "bills.csv" })
                    , Button.settings settings
                    ]
                    (Words.exportCsv locale)
                ]
            , ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.settings settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (B.label locale)
                , Table.settings settings
                , Table.columns columns
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (Lists.search locale)
                , Table.pageSizes [ 25, 50, 100 ]
                ]
                model.list
            ]
        )
