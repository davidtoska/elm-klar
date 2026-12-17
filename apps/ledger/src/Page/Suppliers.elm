module Page.Suppliers exposing (Model, Msg, enter, init, update, view)

{-| The suppliers (screen 31): a `ServerList` with a filter bar and saved views, kept per person
on the server like the customers'. The filters are the bar's rule in the address
(`/suppliers?rule=...`); an address of the old kind (`/suppliers?active=true`) still works. The CSV
link is the server's file of everything that matches the filters and the search.
-}

import Api
import Api.Suppliers exposing (Supplier)
import Context exposing (Context)
import Copy.Customers as Words
import Copy.Lists as Lists
import Copy.Suppliers as S
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Button as Button
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListFilters as ListFilters
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { list : ServerList.State Int Supplier
    , asked : Bool
    , viewsLoad : Remote ()
    , keys : Api.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Supplier)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Supplier))
    | GotViews (Result Api.Failure (List SavedViews.SavedView))
    | ReloadViews
    | ViewsStored (Result Api.Failure ())


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "suppliers" []).state
    , asked = False
    , viewsLoad = Remote.NotAsked
    , keys = Api.initKeys ""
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


enter : String -> String -> Model -> ( Model, Cmd Msg, Effect )
enter seed query start =
    let
        model =
            if start.keys.seed == "" then
                { start | keys = Api.initKeys seed }

            else
                start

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

        ( withViews, viewsCmd ) =
            case model.viewsLoad of
                Remote.NotAsked ->
                    ( { model | viewsLoad = Remote.refresh Remote.NotAsked }, loadViews )

                _ ->
                    ( model, Cmd.none )

        ( next, cmd, effect ) =
            follow withViews
                (if List.isEmpty step.requests && not model.asked then
                    ServerList.refresh step.state

                 else
                    step
                )
    in
    ( next, Cmd.batch [ cmd, viewsCmd ], effect )


loadViews : Cmd Msg
loadViews =
    Ui.get "/api/views/suppliers" (Decode.field "views" (Decode.oneOf [ Decode.list SavedViews.decoder, Decode.null [] ])) GotViews


storeViews : List SavedViews.SavedView -> Model -> ( Model, Cmd Msg )
storeViews views model =
    let
        ( key, keys ) =
            Api.takeKey model.keys
    in
    ( { model | keys = keys }
    , Api.request
        { method = "PUT"
        , path = "/api/views/suppliers"
        , key = key
        , body = Just (Encode.object [ ( "views", Encode.list SavedViews.encode views ) ])
        , decoder = Decode.succeed ()
        , toMsg = ViewsStored
        }
    )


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

        GotViews result ->
            case result of
                Ok views ->
                    follow { model | viewsLoad = Remote.Loaded () } (ServerList.setViews views model.list)

                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Unauthorized )

                    else
                        ( { model | viewsLoad = Remote.settle model.viewsLoad (Err (Api.toProblem failure)) }, Cmd.none, NoEffect )

        ReloadViews ->
            ( { model | viewsLoad = Remote.refresh model.viewsLoad }, loadViews, NoEffect )

        ViewsStored result ->
            if failureStatus result == 401 then
                ( model, Cmd.none, Unauthorized )

            else
                ( { model | keys = Api.settleKey result model.keys }, Cmd.none, NoEffect )


failureStatus : Result Api.Failure a -> Int
failureStatus result =
    case result of
        Err failure ->
            failure.status

        Ok _ ->
            0


follow : Model -> ServerList.Step Int Supplier -> ( Model, Cmd Msg, Effect )
follow start step =
    let
        ( model, storeCmd ) =
            case step.save of
                Just views ->
                    storeViews views start

                Nothing ->
                    ( start, Cmd.none )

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
    ( { model | list = state, asked = model.asked || not (List.isEmpty step.requests) }
    , Cmd.batch [ cmd, storeCmd ]
    , effect
    )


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
    Url.Builder.absolute [ "api", "suppliers", "export.csv" ]
        (sort ++ search ++ List.map (\( name, value ) -> Url.Builder.string name value) (ListFilters.paramsOf paramSpecs (ServerList.rule model.list)))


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
                [ ServerList.viewSavedViews ListMsg
                    [ SavedViews.label (Words.views locale)
                    , SavedViews.remote model.viewsLoad
                    , SavedViews.onRetry ReloadViews
                    , SavedViews.settings settings
                    ]
                    model.list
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
