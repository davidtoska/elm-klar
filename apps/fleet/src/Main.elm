port module Main exposing (main)

import Api exposing (DemoUser, Failure, Order, Paged, Tiles, User, Vehicle)
import Browser
import Browser.Navigation as Nav
import Copy exposing (Key(..))
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.SideNav as SideNav
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route exposing (Route)
import Task
import Time
import Ui
import Url exposing (Url)


port savePreferences : String -> Cmd msg



-- MODEL


{-| A server list: its table (query, selection), the last answer and the ticket of the
request that may still answer. A reply with another ticket is ignored.
-}
type alias ListState a =
    { table : Table.State Int
    , data : Remote (Paged a)
    , ticket : Int
    , status : Select.State String
    }


{-| The page of the current route that keeps state of its own. The two lists
(orders, vehicles) are in the model because they keep their query when the user returns.
No screen has state of its own after F1: the detail, form, board, exception and audit
pages return in F8-F10, F23 and later slices.
-}
type Page
    = Blank


type alias Model =
    { key : Nav.Key
    , seed : String
    , counter : Int
    , page : Page
    , route : Route
    , shell : AppShell.State String
    , settings : Settings.Settings
    , session : Remote User
    , email : String
    , password : PasswordInput.State
    , signInFailure : Maybe Failure
    , demoUsers : Remote (List DemoUser)
    , tiles : Remote Tiles
    , orders : ListState Order
    , vehicles : ListState Vehicle
    }


type Msg
    = ShellMsg AppShell.Msg
    | GotSession (Result Failure User)
    | GotDemoUsers (Result Failure (List DemoUser))
    | EmailChanged String
    | PickDemoUser String
    | PasswordMsg PasswordInput.Msg
    | SubmitSignIn
    | SignedIn (Result Failure User)
    | RequestSignOut
    | SignedOut (Result Failure ())
    | GotTiles (Result Failure Tiles)
    | OrdersTable Table.Msg
    | OrdersStatus (Select.Msg String)
    | GotOrders Int (Result Failure (Paged Order))
    | VehiclesTable Table.Msg
    | VehiclesStatus (Select.Msg String)
    | GotVehicles Int (Result Failure (Paged Vehicle))
    | Reload
    | SetLocale Locale.Locale
    | SetMode Theme.Mode
    | SetDensity Theme.Density
    | Tick Time.Posix


main : Program D.Value Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
        , subscriptions = subscriptions
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : D.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init flags url key =
    let
        route =
            Route.fromUrl url
    in
    ( { key = key
      , seed = D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "s"
      , counter = 0
      , page = Blank
      , route = route
      , shell = AppShell.init { id = "fleet-shell", key = key, url = url }
      , settings = savedSettings flags
      , session = Remote.Loading
      , email = ""
      , password = PasswordInput.init "sign-in-password"
      , signInFailure = Nothing
      , demoUsers = Remote.Loading
      , tiles = Remote.NotAsked
      , orders = initList "orders"
      , vehicles = initList "vehicles"
      }
    , Cmd.batch
        [ Api.get "/api/session" Api.userDecoder GotSession
        , Api.get "/api/demo-users" Api.demoUsersDecoder GotDemoUsers
        , Task.perform Tick Time.now
        ]
    )


initList : String -> ListState a
initList name =
    { table = Table.init (name ++ "-table")
    , data = Remote.NotAsked
    , ticket = 0
    , status = Select.init (name ++ "-status")
    }



-- PREFERENCES


{-| The flags are `{ seed, language, preferences }` (`boot.js`): `preferences` is the text
`encodePreferences` wrote last time, or null on a first visit, when the browser's language
chooses between Norwegian and English. The decoder never fails.
-}
savedSettings : D.Value -> Settings.Settings
savedSettings flags =
    let
        language =
            D.decodeValue (D.field "language" D.string) flags |> Result.withDefault "en"

        locale =
            if List.any (\prefix -> String.startsWith prefix (String.toLower language)) [ "nb", "no", "nn" ] then
                Locale.nb

            else
                Locale.default

        base =
            Settings.default |> Settings.withTheme Theme.teal |> Settings.withLocale locale
    in
    case D.decodeValue (D.field "preferences" (D.nullable D.string)) flags of
        Ok (Just text) ->
            D.decodeString (Settings.preferencesDecoder base) text |> Result.withDefault base

        _ ->
            base


{-| What the session answer sets: the server's zone and clock, and the person's saved
preferences (an object without the keys leaves the settings as they are).
-}
withSession : User -> Settings.Settings -> Settings.Settings
withSession user settings =
    let
        zoned =
            settings |> Settings.withZone user.zone |> Settings.withNow user.now
    in
    D.decodeValue (Settings.preferencesDecoder zoned) user.preferences |> Result.withDefault zoned


remember : Model -> ( Model, Cmd Msg )
remember model =
    ( model, savePreferences (E.encode 0 (Settings.encodePreferences model.settings)) )


t : Model -> Key -> String
t model =
    Copy.text (Settings.locale model.settings)



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        ShellMsg inner ->
            let
                ( shell, cmd, address ) =
                    AppShell.update inner model.shell
            in
            case address of
                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

                Just url ->
                    let
                        route =
                            Route.fromUrl url

                        ( entered, load ) =
                            enter { model | route = route, shell = AppShell.setPage (navigation model) (Route.key route) shell }
                    in
                    ( entered, Cmd.batch [ Cmd.map ShellMsg cmd, load ] )

        GotSession (Ok user) ->
            signedIn user model

        GotSession (Err failure) ->
            ( { model | session = Remote.Failed (Api.failureProblem failure) }, Cmd.none )

        GotDemoUsers result ->
            -- Without --demo the server has no such list (404): the sign-in page then has none.
            ( { model | demoUsers = Remote.Loaded (Result.withDefault [] result) }, Cmd.none )

        EmailChanged email ->
            ( { model | email = email }, Cmd.none )

        PickDemoUser email ->
            ( { model | email = email }, Klar.focus "sign-in-password" Reload )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd )

        SubmitSignIn ->
            ( { model | session = Remote.Loading, signInFailure = Nothing }
            , Api.send "POST"
                "/api/session"
                Nothing
                (Just (E.object [ ( "email", E.string model.email ), ( "password", E.string (PasswordInput.value model.password) ) ]))
                Api.userDecoder
                SignedIn
            )

        SignedIn (Ok user) ->
            signedIn user { model | password = PasswordInput.clear model.password }

        SignedIn (Err failure) ->
            ( { model | session = Remote.Failed (Api.failureProblem failure), signInFailure = Just failure }, Cmd.none )

        RequestSignOut ->
            ( model, Api.send "DELETE" "/api/session" Nothing Nothing (D.succeed ()) SignedOut )

        SignedOut _ ->
            ( { model
                | session = Remote.NotAsked
                , tiles = Remote.NotAsked
                , orders = initList "orders"
                , vehicles = initList "vehicles"
                , page = Blank
                , signInFailure = Nothing
              }
            , Cmd.none
            )

        GotTiles result ->
            ( { model | tiles = Remote.settle model.tiles (Result.mapError Api.failureProblem result) }
                |> expireOn result
            , Cmd.none
            )

        OrdersTable inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.orders.table

                changed =
                    Table.query table /= Table.query model.orders.table

                orders =
                    model.orders

                next =
                    { model | orders = { orders | table = table } }

                ( loaded, load ) =
                    if changed then
                        loadOrders next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map OrdersTable cmd, load ] )

        OrdersStatus inner ->
            let
                ( status, cmd ) =
                    Select.update inner model.orders.status

                orders =
                    model.orders

                next =
                    { model | orders = { orders | status = status, table = Table.setPage 1 orders.table } }

                ( loaded, load ) =
                    if Select.value status /= Select.value orders.status then
                        loadOrders next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map OrdersStatus cmd, load ] )

        GotOrders ticket result ->
            if ticket /= model.orders.ticket then
                ( model, Cmd.none )

            else
                let
                    orders =
                        model.orders
                in
                ( { model | orders = { orders | data = Remote.settle orders.data (Result.mapError Api.failureProblem result) } }
                    |> expireOn result
                , Cmd.none
                )

        VehiclesTable inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.vehicles.table

                changed =
                    Table.query table /= Table.query model.vehicles.table

                vehicles =
                    model.vehicles

                next =
                    { model | vehicles = { vehicles | table = table } }

                ( loaded, load ) =
                    if changed then
                        loadVehicles next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map VehiclesTable cmd, load ] )

        VehiclesStatus inner ->
            let
                ( status, cmd ) =
                    Select.update inner model.vehicles.status

                vehicles =
                    model.vehicles

                next =
                    { model | vehicles = { vehicles | status = status, table = Table.setPage 1 vehicles.table } }

                ( loaded, load ) =
                    if Select.value status /= Select.value vehicles.status then
                        loadVehicles next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map VehiclesStatus cmd, load ] )

        GotVehicles ticket result ->
            if ticket /= model.vehicles.ticket then
                ( model, Cmd.none )

            else
                let
                    vehicles =
                        model.vehicles
                in
                ( { model | vehicles = { vehicles | data = Remote.settle vehicles.data (Result.mapError Api.failureProblem result) } }
                    |> expireOn result
                , Cmd.none
                )

        Reload ->
            enter model

        SetLocale locale ->
            remember { model | settings = Settings.withLocale locale model.settings }

        SetMode mode ->
            remember { model | settings = Settings.withMode mode model.settings }

        SetDensity density ->
            remember { model | settings = Settings.withDensity density model.settings }

        Tick now ->
            ( { model | settings = Settings.withNow now model.settings }, Cmd.none )


{-| A 401 from any request ends the session in the client too.
-}
expireOn : Result Failure a -> Model -> Model
expireOn result model =
    case result of
        Err failure ->
            expireFailure (Just failure) model

        Ok _ ->
            model


expireFailure : Maybe Failure -> Model -> Model
expireFailure maybe model =
    case maybe of
        Just failure ->
            if failure.status == 401 then
                { model | session = Remote.Failed (Api.failureProblem failure), signInFailure = Just failure }

            else
                model

        Nothing ->
            model


signedIn : User -> Model -> ( Model, Cmd Msg )
signedIn user model =
    let
        home =
            if user.role == "driver" && model.route == Route.Dashboard then
                Route.Orders

            else
                model.route

        next =
            { model | session = Remote.Loaded user, signInFailure = Nothing, route = home, settings = withSession user model.settings }

        ( entered, load ) =
            enter { next | shell = AppShell.setPage (navigation next) (Route.key home) next.shell }
    in
    ( entered
    , Cmd.batch
        [ load
        , if home /= model.route then
            Nav.replaceUrl model.key (Route.toPath home)

          else
            Cmd.none
        ]
    )


{-| Load what the current route shows. Every entry starts a fresh request.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case Remote.toMaybe model.session of
        Nothing ->
            ( model, Cmd.none )

        Just user ->
            let
                blank =
                    { model | page = Blank, counter = model.counter + 1 }

                staff =
                    user.role /= "driver"
            in
            case model.route of
                Route.Dashboard ->
                    if staff then
                        ( { blank | tiles = Remote.refresh model.tiles }
                        , Api.get "/api/dashboard?days=30" Api.dashboardDecoder GotTiles
                        )

                    else
                        ( blank, Cmd.none )

                Route.Orders ->
                    loadOrders blank

                Route.Vehicles ->
                    if staff then
                        loadVehicles blank

                    else
                        ( blank, Cmd.none )

                Route.Settings ->
                    ( blank, Cmd.none )

                Route.NotFound ->
                    ( blank, Cmd.none )


statusFilter : Select.State String -> List ( String, String )
statusFilter select =
    case Select.value select of
        Just value ->
            [ ( "status", value ) ]

        Nothing ->
            []


apiQuery : String -> Select.State String -> Table.State Int -> Api.Query
apiQuery defaultSort select table =
    let
        query =
            Table.query table

        ( sort, descending ) =
            case query.sort of
                ( column, direction ) :: _ ->
                    ( Table.columnName column, direction == Table.Descending )

                [] ->
                    ( defaultSort, False )
    in
    { page = query.page
    , size = query.pageSize
    , sort = sort
    , descending = descending
    , search = query.search
    , filters = statusFilter select
    }


loadOrders : Model -> ( Model, Cmd Msg )
loadOrders model =
    let
        list =
            model.orders

        ticket =
            list.ticket + 1
    in
    ( { model | orders = { list | ticket = ticket, data = Remote.refresh list.data } }
    , Api.get (Api.listPath "orders" (apiQuery "window" list.status list.table)) (Api.pagedDecoder Api.orderDecoder) (GotOrders ticket)
    )


loadVehicles : Model -> ( Model, Cmd Msg )
loadVehicles model =
    let
        list =
            model.vehicles

        ticket =
            list.ticket + 1
    in
    ( { model | vehicles = { list | ticket = ticket, data = Remote.refresh list.data } }
    , Api.get (Api.listPath "vehicles" (apiQuery "plate" list.status list.table)) (Api.pagedDecoder Api.vehicleDecoder) (GotVehicles ticket)
    )



-- SUBSCRIPTIONS


subscriptions : Model -> Sub Msg
subscriptions _ =
    Time.every 30000 Tick



-- NAVIGATION


navigation : Model -> List (SideNav.Entry String Msg)
navigation model =
    let
        role =
            Remote.toMaybe model.session |> Maybe.map .role |> Maybe.withDefault ""

        item route label icon =
            SideNav.item Ids.string { key = Route.key route, label = label, href = Route.toPath route }
                |> SideNav.withIcon icon
    in
    if role == "driver" then
        [ SideNav.section (t model Operations) [ item Route.Orders (t model Orders) Icon.package ]
        , SideNav.section (t model Administration) [ item Route.Settings (t model SettingsTitle) Icon.settings ]
        ]

    else
        [ SideNav.section (t model Operations)
            [ item Route.Dashboard (t model Dashboard) Icon.home
            , item Route.Orders (t model Orders) Icon.package
            , item Route.Vehicles (t model Vehicles) Icon.truck
            ]
        , SideNav.section (t model Administration) [ item Route.Settings (t model SettingsTitle) Icon.settings ]
        ]



-- VIEW


view : Model -> Browser.Document Msg
view model =
    { title = pageName model ++ " · Fleet"
    , body =
        [ Klar.stylesheetFor model.settings
        , case model.session of
            Remote.Loaded user ->
                appFrame model user

            Remote.Kept _ ->
                signInView model

            _ ->
                signInView model
        ]
    }


pageName : Model -> String
pageName model =
    case model.route of
        Route.Dashboard ->
            t model Dashboard

        Route.Orders ->
            t model Orders

        Route.Vehicles ->
            t model Vehicles

        Route.Settings ->
            t model SettingsTitle

        Route.NotFound ->
            t model NotFoundTitle


appFrame : Model -> User -> Html Msg
appFrame model user =
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand (AppShell.brandLink { name = t model AppName, href = Route.toPath Route.Dashboard, logo = Just (Icon.sized Icon.Large Icon.truck) })
        , AppShell.userName user.name
        , AppShell.userRole (Copy.role (Settings.locale model.settings) user.role)
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model), SideNav.settings model.settings ] model.shell)
        , AppShell.pageTitle (pageName model)
        , AppShell.banner (Text.caption (t model DemoSynthetic))
        , AppShell.contentMaxWidth 1600
        , AppShell.actions
            [ Button.view [ Button.ghost, Button.small, Button.icon Icon.logOut, Button.onClick RequestSignOut, Button.settings model.settings ] (t model SignOut)
            ]
        ]
        [ pageView model user ]


pageView : Model -> User -> Html Msg
pageView model user =
    let
        staff =
            user.role /= "driver"

        only allowed body =
            if allowed then
                body

            else
                restricted model
    in
    case model.route of
        Route.Dashboard ->
            only staff (dashboardView model user)

        Route.Orders ->
            ordersView model

        Route.Vehicles ->
            only staff (vehiclesView model)

        Route.Settings ->
            settingsView model

        Route.NotFound ->
            Layout.stack [ Layout.gap 4 ]
                [ PageHeader.view [ PageHeader.title (t model NotFoundTitle) ]
                , EmptyState.view [ EmptyState.title (t model NotFoundTitle), EmptyState.description (t model NotFoundBody), EmptyState.settings model.settings ]
                ]


restricted : Model -> Html Msg
restricted model =
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (pageName model) ]
        , Alert.view [ Alert.tone Theme.Warning, Alert.settings model.settings ] (t model OnlyForRole)
        ]


signInView : Model -> Html Msg
signInView model =
    let
        problem field =
            model.signInFailure |> Maybe.andThen (\failure -> Dict.get field failure.fields)

        generalProblem =
            case model.signInFailure of
                Just failure ->
                    if Dict.isEmpty failure.fields then
                        Just
                            (if failure.status == 401 && failure.code == "badCredentials" then
                                t model WrongCredentials

                             else if failure.status == 401 then
                                t model SessionExpired

                             else
                                failure.message
                            )

                    else
                        Nothing

                Nothing ->
                    Nothing
    in
    Settings.scope model.settings
        [ Layout.container [ Layout.maxWidth 720, Layout.padding 10 ]
            [ Layout.stack [ Layout.gap 6 ]
                [ Layout.row [ Layout.gap 3, Layout.alignCenter ] [ Icon.sized Icon.Huge Icon.truck, Text.title (t model AppName) ]
                , Text.lead (t model SignInIntro)
                , Card.view [ Card.title (t model SignInTitle), Card.subtitle (t model DemoSynthetic) ]
                    [ Layout.stack [ Layout.gap 4 ]
                        [ case generalProblem of
                            Just message ->
                                Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.settings model.settings ] message

                            Nothing ->
                                Html.text ""
                        , TextInput.view
                            [ TextInput.id "sign-in-email"
                            , TextInput.label (t model Email)
                            , TextInput.email
                            , TextInput.value model.email
                            , TextInput.onInput EmailChanged
                            , TextInput.autocomplete "username"
                            , TextInput.errorMaybe (problem "email")
                            , TextInput.settings model.settings
                            ]
                        , PasswordInput.view PasswordMsg
                            [ PasswordInput.label (t model Password)
                            , PasswordInput.currentPassword
                            , PasswordInput.onEnter SubmitSignIn
                            , PasswordInput.errorMaybe (problem "password")
                            , PasswordInput.settings model.settings
                            ]
                            model.password
                        , Button.view [ Button.primary, Button.id "sign-in", Button.submit, Button.onClick SubmitSignIn, Button.loading (Remote.isLoading model.session), Button.settings model.settings ] (t model SignIn)
                        ]
                    ]
                , if Remote.toMaybe model.demoUsers == Just [] then
                    Html.text ""

                  else
                    Card.view [ Card.title (t model DemoUsers), Card.subtitle (t model DemoUsersHint), Card.headingLevel 2 ]
                        (RemoteView.view [ RemoteView.id "demo-users", RemoteView.settings model.settings ]
                            model.demoUsers
                            (\users ->
                                [ Layout.row [ Layout.gap 2, Layout.wrap ]
                                    (List.map
                                        (\demo ->
                                            Button.view [ Button.secondary, Button.small, Button.onClick (PickDemoUser demo.email), Button.settings model.settings ]
                                                (demo.name ++ " · " ++ Copy.role (Settings.locale model.settings) demo.role)
                                        )
                                        users
                                    )
                                ]
                            )
                        )
                ]
            ]
        ]



-- DASHBOARD


dashboardView : Model -> User -> Html Msg
dashboardView model user =
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t model Dashboard)
            , PageHeader.subtitle (t model (WelcomeBack user.name))
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings model.settings ] (t model Refresh) ]
            ]
        , Layout.stack []
            (RemoteView.view [ RemoteView.id "dashboard-tiles", RemoteView.onRetry Reload, RemoteView.settings model.settings ]
                model.tiles
                (\tiles ->
                    [ Stat.row
                        [ stat model OpenOrders tiles.openOrders
                        , stat model OpenExceptions tiles.openExceptions
                        , stat model RoutesToday tiles.todayRoutes
                        , stat model VehiclesAvailable tiles.vehiclesAvailable
                        , stat model VehiclesInMaintenance tiles.vehiclesInMaintenance
                        , stat model ServiceDueSoon tiles.serviceDueSoon
                        , Stat.view [ Stat.label (t model OnTimeRate), Stat.decimal 1 (tiles.onTimeRate * 100), Stat.unit "%", Stat.settings model.settings ]
                        ]
                    ]
                )
            )
        ]


stat : Model -> Key -> Int -> Html Msg
stat model label value =
    Stat.view [ Stat.label (t model label), Stat.int value, Stat.settings model.settings ]



-- ORDERS


statusOptions : Locale.Locale -> List String -> List (Select.Option String)
statusOptions locale values =
    List.map (\value -> Select.option value (Copy.status locale value)) values


ordersView : Model -> Html Msg
ordersView model =
    let
        locale =
            Settings.locale model.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (t model Orders)
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings model.settings ] (t model Refresh) ]
            ]
        , Select.view OrdersStatus
            [ Select.label (t model StatusFilter)
            , Select.placeholder (t model AllStatuses)
            , Select.clearable
            , Select.options (statusOptions locale [ "new", "planned", "dispatched", "out", "delivered", "failed", "returned", "on_hold", "cancelled" ])
            , Select.settings model.settings
            ]
            model.orders.status
        , windowLine model
        , Table.view OrdersTable
            [ Table.rowId Ids.int .id
            , Table.rowLabel .number
            , Table.remote (Remote.map .items model.orders.data)
            , Table.server { total = Remote.toMaybe model.orders.data |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "number") (t model Number) .number [ Table.minWidth 110 ]
                , Table.text (Table.columnId "customer") (t model Customer) .customer [ Table.minWidth 180 ]
                , Table.text (Table.columnId "city") (t model City) .city []
                , Table.text (Table.columnId "depot") (t model Depot) .depotName []
                , Table.text (Table.columnId "window") (t model Window) (\o -> Ui.dateText model.settings o.dueOn ++ " " ++ Ui.windowMinutes o.windowFromMin o.windowToMin) [ Table.minWidth 190 ]
                , Table.int (Table.columnId "weight") (t model Weight) (\o -> o.weightG // 1000) [ Table.alignRight ]
                , Table.badge (Table.columnId "priority") (t model Priority) (\o -> ( Ui.priorityTone o.priority, Copy.priority locale o.priority )) []
                , Table.status (Table.columnId "status") (t model Status) (\o -> ( Ui.orderTone o.status, Copy.status locale o.status )) []
                ]
            , Table.searchable
            , Table.searchPlaceholder (t model SearchOrders)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (t model Orders)
            , Table.settings model.settings
            , Table.onRetry Reload
            , Table.onRefresh Reload
            , Table.emptyState [ EmptyState.title (t model NoOrders), EmptyState.description (t model TryAnotherSearch) ]
            ]
            model.orders.table
        ]


{-| The orders list says how it was cut (plan 6.2): F5 turns this into `Ui.windowLine` with
the "All dates" link.
-}
windowLine : Model -> Html Msg
windowLine model =
    case Remote.toMaybe model.orders.data of
        Just { windowDays, windowFrom } ->
            case windowFrom of
                Just from ->
                    Text.caption (t model (WindowLine windowDays (Ui.dateText model.settings from)))

                Nothing ->
                    Layout.stack [] []

        Nothing ->
            Layout.stack [] []



-- VEHICLES


vehiclesView : Model -> Html Msg
vehiclesView model =
    let
        locale =
            Settings.locale model.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (t model Vehicles)
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings model.settings ] (t model Refresh) ]
            ]
        , Select.view VehiclesStatus
            [ Select.label (t model StatusFilter)
            , Select.placeholder (t model AllStatuses)
            , Select.clearable
            , Select.options (statusOptions locale [ "in_service", "workshop", "retired" ])
            , Select.settings model.settings
            ]
            model.vehicles.status
        , Table.view VehiclesTable
            [ Table.rowId Ids.int .id
            , Table.rowLabel .plate
            , Table.remote (Remote.map .items model.vehicles.data)
            , Table.server { total = Remote.toMaybe model.vehicles.data |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "plate") (t model Plate) .plate [ Table.minWidth 120 ]
                , Table.text (Table.columnId "depot") (t model Depot) .depotName []
                , Table.text (Table.columnId "kind") (t model Kind) (\v -> Copy.status locale v.kind) []
                , Table.int (Table.columnId "capacity") (t model Capacity) (\v -> v.capacityG // 1000) [ Table.alignRight ]
                , Table.int (Table.columnId "odometer") (t model Odometer) .odometerKm [ Table.alignRight ]
                , Table.text (Table.columnId "service") (t model NextService) (\v -> v.nextDueOn |> Maybe.map (Ui.dateText model.settings) |> Maybe.withDefault "") []
                , Table.status (Table.columnId "status") (t model Status) (\v -> ( Ui.vehicleTone v.status, Copy.status locale v.status )) []
                ]
            , Table.searchable
            , Table.searchPlaceholder (t model SearchVehicles)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (t model Vehicles)
            , Table.settings model.settings
            , Table.onRetry Reload
            , Table.onRefresh Reload
            , Table.emptyState [ EmptyState.title (t model NoVehicles), EmptyState.description (t model TryAnotherSearch) ]
            ]
            model.vehicles.table
        ]



-- SETTINGS


settingsView : Model -> Html Msg
settingsView model =
    let
        locale =
            Settings.locale model.settings

        choice label pressed msg =
            Button.view [ Button.secondary, Button.pressed pressed, Button.onClick msg, Button.settings model.settings ] label
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (t model SettingsTitle) ]
        , Card.view [ Card.title (t model Language), Card.subtitle (t model LanguageHint), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice "English" (locale == Locale.en) (SetLocale Locale.en)
                , choice "Norsk" (locale == Locale.nb) (SetLocale Locale.nb)
                ]
            ]
        , Card.view [ Card.title (t model ThemeMode), Card.subtitle (t model ThemeModeHint), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice (t model Light) (Settings.mode model.settings == Theme.Light) (SetMode Theme.Light)
                , choice (t model Dark) (Settings.mode model.settings == Theme.Dark) (SetMode Theme.Dark)
                , choice "System" (Settings.mode model.settings == Theme.System) (SetMode Theme.System)
                ]
            ]
        , Card.view [ Card.title (t model Density), Card.subtitle (t model DensityHint), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice (t model Compact) (Settings.density model.settings == Theme.Compact) (SetDensity Theme.Compact)
                , choice (t model Normal) (Settings.density model.settings == Theme.Normal) (SetDensity Theme.Normal)
                , choice (t model Comfortable) (Settings.density model.settings == Theme.Comfortable) (SetDensity Theme.Comfortable)
                ]
            ]
        ]
