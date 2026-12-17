module Page.Suppliers exposing (Model, Msg, enter, init, update, view)

{-| The suppliers (screen 31): a `ServerList` with search, sort and paging in the address, the
server's CSV of everything that matches, and "New supplier" for whoever may manage suppliers.
-}

import Api
import Api.Suppliers exposing (Supplier)
import Context exposing (Context)
import Copy.Customers as Words
import Copy.Lists as Lists
import Copy.Suppliers as S
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { list : ServerList.State Int Supplier
    , asked : Bool
    }


type Msg
    = ListMsg (ServerList.Msg Supplier)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Supplier))


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "suppliers" []).state, asked = False }


enter : String -> Model -> ( Model, Cmd Msg, Effect )
enter query model =
    let
        first =
            ServerList.fromQueryString query model.list
    in
    follow model
        (if List.isEmpty first.requests && not model.asked then
            ServerList.refresh first.state

         else
            first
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


follow : Model -> ServerList.Step Int Supplier -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( state, cmd, effect ) =
            ListKit.followRule
                { path = "suppliers"
                , route = Route.Suppliers
                , params = []
                , decoder = Api.Suppliers.supplierDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, asked = model.asked || not (List.isEmpty step.requests) }, cmd, effect )


exportUrl : Model -> String
exportUrl model =
    let
        query =
            ServerList.query model.list

        sort =
            case query.sort of
                ( column, direction ) :: _ ->
                    [ Url.Builder.string "sort" (Table.columnName column)
                    , Url.Builder.string "dir"
                        (if direction == Table.Descending then
                            "desc"

                         else
                            "asc"
                        )
                    ]

                [] ->
                    []

        search =
            if String.isEmpty (String.trim query.search) then
                []

            else
                [ Url.Builder.string "q" (String.trim query.search) ]
    in
    Url.Builder.absolute [ "api", "suppliers", "export.csv" ] (sort ++ search)


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        columns =
            [ Table.text (Table.columnId "number")
                (Lists.number locale)
                .number
                [ Table.width 110
                , Table.cell (\s -> ListKit.link settings (Route.SupplierDetail s.id) s.number)
                ]
            , Table.text (Table.columnId "name") (Lists.name locale) .name [ Table.minWidth 240 ]
            , Table.text (Table.columnId "country") (Lists.country locale) .country [ Table.width 100 ]
            , Table.text (Table.columnId "currency") (Lists.currency locale) .currency [ Table.width 100 ]
            , Table.text (Table.columnId "bankAccount") (S.bankAccount locale) (\s -> s.bankAccountNo) [ Table.unsortable, Table.width 140 ]
            , Table.int (Table.columnId "postings") (S.postings locale) .postings [ Table.alignRight, Table.width 110 ]
            , Table.text (Table.columnId "lastPosting") (S.lastPosting locale) (\s -> Ui.date settings s.lastPosting) [ Table.width 130 ]
            ]
    in
    ListKit.frame context
        { title = S.suppliers locale
        , intro = S.intro locale
        , actions = ListKit.newButton context "supplier.manage" Route.SupplierNew (S.newSupplier locale)
        }
        (Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ Layout.spacer
                , Button.view
                    [ Button.secondary
                    , Button.small
                    , Button.icon Icon.download
                    , Button.id "supplier-export"
                    , Button.href (Link.serverFile { url = exportUrl model, fileName = "suppliers.csv" })
                    , Button.settings settings
                    ]
                    (Words.exportCsv locale)
                ]
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (S.label locale)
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
