module Page.Suppliers exposing (Model, Msg, enter, init, update, view)

{-| The suppliers (screen 31): a `ServerList` with a filter bar and saved views, kept per person
on the server like the customers'. The filters are the bar's rule in the address
(`/suppliers?rule=...`); an address of the old kind (`/suppliers?active=true`) still works. The CSV
link is the server's file of everything that matches the filters and the search.
-}

import Api.Suppliers exposing (Supplier)
import Context exposing (Context)
import Copy.Customers as Words
import Copy.Lists as Lists
import Copy.Suppliers as S
import Html exposing (Html)
import Klar.Button as Button
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListFilters as ListFilters
import Page.ListKit as ListKit
import Page.ListViews as ListViews
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int Supplier
    , asked : Bool
    , views : ListViews.Model
    }


type Msg
    = ListMsg (ServerList.Msg Supplier)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer Supplier))
    | ViewsMsg ListViews.Msg


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "suppliers" []).state
    , asked = False
    , views = ListViews.init
    }


{-| The countries the seed's suppliers live in; the server takes any two-letter code.
-}
countries : List String
countries =
    [ "NO", "DE", "GB", "NL", "PL", "SE" ]


{-| The parameters of the server and what each accepts.
-}
paramSpecs : List ListFilters.Param
paramSpecs =
    [ { name = "active", accepts = \v -> List.member v [ "true", "false" ] }
    , { name = "country", accepts = \v -> List.member v countries }
    ]


enter : Settings.Settings -> String -> String -> Model -> ( Model, Cmd Msg, Effect )
enter settings seed query model =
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

        ( views, viewsCmd ) =
            ListViews.open viewsSource settings seed model.views

        ( next, cmd, effect ) =
            follow { model | views = views }
                (if List.isEmpty step.requests && not model.asked then
                    ServerList.refresh step.state

                 else
                    step
                )
    in
    ( next, Cmd.batch [ cmd, Cmd.map ViewsMsg viewsCmd ], effect )


viewsSource : ListViews.Source
viewsSource =
    { list = "suppliers", builtIn = \_ -> [] }


fields : Locale -> List (Rule.Field Supplier)
fields locale =
    [ Rule.choiceField "active"
        (Words.activeFilter locale)
        [ { value = "true", label = Words.active locale }, { value = "false", label = Words.inactive locale } ]
        (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "country"
        (Lists.country locale)
        (List.map (\c -> { value = c, label = c }) countries)
        (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    ]


update : Settings.Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update _ msg model =
    case msg of
        ListMsg inner ->
            follow model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        ViewsMsg inner ->
            let
                answer =
                    ListViews.update viewsSource inner model.list model.views

                ( next, cmd, effect ) =
                    follow { model | views = answer.views } answer.step
            in
            ( next
            , Cmd.batch [ cmd, Cmd.map ViewsMsg answer.cmd ]
            , if answer.ended then
                Unauthorized

              else
                effect
            )


follow : Model -> ServerList.Step Int Supplier -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( views, viewsCmd ) =
            ListViews.keep viewsSource step.save model.views

        ( state, cmd, effect ) =
            ListKit.followRule
                { path = "suppliers"
                , route = Route.Suppliers
                , params = ListFilters.paramsOf paramSpecs (ServerList.rule step.state)
                , decoder = Api.Suppliers.supplierDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, views = views, asked = model.asked || not (List.isEmpty step.requests) }
    , Cmd.batch [ cmd, Cmd.map ViewsMsg viewsCmd ]
    , effect
    )


exportUrl : Model -> String
exportUrl model =
    ListKit.exportUrl "suppliers" (ListFilters.paramsOf paramSpecs (ServerList.rule model.list)) model.list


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
                [ ListViews.view { label = Words.views, list = ListMsg, views = ViewsMsg } settings model.views model.list
                , Layout.spacer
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
            , ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.settings settings
                ]
                model.list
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
