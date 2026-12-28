# A starter application

One complete `Main.elm` that compiles against Klar: `Browser.application` with the
`AppShell` frame, `Settings` (language and light/dark mode), two routed pages, the overlay
host, one `Table` over a fake remote list and one small `Form`. Copy it, then replace the
fake list and the fake save with your own requests. Each part has a longer recipe in
[RECIPES.md](RECIPES.md): routing is recipe 10, the list with a drawer is 1, the form is 2,
settings is 4.

Setup: an Elm 0.19.3 application with `elm/browser`, `elm/core`, `elm/html`, `elm/json`,
`elm/time`, `elm/url` and `elm/file` as direct dependencies, and the Klar `src` directory in
`source-directories`. The pages use paths (`/orders`, `/settings`), so the server must answer
every path that is no file with this `index.html` (recipe 10; klar-go does it by itself):

```html
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Starter</title>
</head>
<body>
  <script src="/main.js"></script>
  <script src="/start.js"></script>
</body>
</html>
```

and `start.js` beside it, which starts the program:

```js
Elm.Main.init();
```

(A program with a klar-go server also gives it flags: [HTTP.md](HTTP.md#the-idempotency-key-of-a-write) has that file.)

- `charset`: without it the arrows, ellipses and dashes of Klar show as garbage.
- `viewport`: without it a phone lays the page out 980 px wide and shows it small.
- `start.js` is a file because a server that sends the policy `script-src 'self'` (klar-go does)
  has inline scripts blocked, and the page is then blank.
- The paths are absolute (`/main.js`), so a reload of `/orders/10482` finds them too. An app that is opened
  as a static file has `src="main.js"` and `src="start.js"`, and `#/` routes.

With a plain static server, open `/` and follow the links. `elm reactor` does not serve this page:
it makes a page of its own, with no viewport line.

```elm
module Main exposing (main)

import Browser
import Browser.Navigation as Nav
import Html exposing (Html)
import Klar
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Card as Card
import Klar.Drawer as Drawer
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Validate as Validate
import Process
import Task
import Time
import Url exposing (Url)
import Url.Parser as Parser



-- ROUTES


type Page
    = Orders
    | SettingsPage
    | NotFound


pageFromUrl : Url -> Page
pageFromUrl url =
    Parser.parse
        (Parser.oneOf
            [ Parser.map Orders Parser.top
            , Parser.map Orders (Parser.s "orders")
            , Parser.map SettingsPage (Parser.s "settings")
            ]
        )
        url
        |> Maybe.withDefault NotFound


pageToString : Page -> String
pageToString page =
    case page of
        Orders ->
            "orders"

        SettingsPage ->
            "settings"

        NotFound ->
            "not-found"


pageIds : Ids Page
pageIds =
    Ids.list pageToString [ Orders, SettingsPage ]


navigation : List (SideNav.Entry Page msg)
navigation =
    [ SideNav.item pageIds { key = Orders, label = "Orders", href = "/orders" }
    , SideNav.item pageIds { key = SettingsPage, label = "Settings", href = "/settings" }
    ]



-- A FORM: the display name of the user


type alias Fields =
    { name : Form.Field String }


type alias Values =
    { name : String }


profileForm : Form.Form () Fields Values
profileForm =
    Spec.define "profile" Fields Values
        |> Spec.with (Spec.text "Display name" |> Spec.required |> Spec.rules [ Validate.maxLength 40 ])
        |> Spec.build


profileFields : Fields
profileFields =
    Form.fields profileForm



-- DATA: a fake list that arrives after a short wait


type alias Order =
    { id : Int, customer : String, total : Int, status : String }


fakeOrders : List Order
fakeOrders =
    [ { id = 10482, customer = "Nordic Freight", total = 12900, status = "Open" }
    , { id = 10483, customer = "Fjord Trading", total = 4550, status = "Shipped" }
    , { id = 10484, customer = "Aurora Supply", total = 870, status = "Open" }
    ]


loadOrders : Cmd Msg
loadOrders =
    Process.sleep 400
        |> Task.map (\_ -> Ok fakeOrders)
        |> Task.perform GotOrders



-- MODEL


type alias Model =
    { page : Page
    , shell : AppShell.State Page
    , settings : Settings
    , orders : Remote (List Order)
    , table : Table.State Int
    , drawer : Drawer.State
    , opened : Maybe Order
    , profile : Form.State ()
    }


type Msg
    = ShellMsg AppShell.Msg
    | GotZone Time.Zone
    | GotNow Time.Posix
    | GotOrders (Result Remote.Problem (List Order))
    | ReloadOrders
    | TableMsg Table.Msg
    | Opened Order
    | DrawerMsg Drawer.Msg
    | SetLocale String
    | SetMode Theme.Mode
    | FormMsg Form.Msg
    | Save
    | Replied Submission.Ticket (Result Submission.Error String)


main : Program () Model Msg
main =
    Browser.application
        { init = init
        , view = view
        , update = update
        , subscriptions = \_ -> Time.every 60000 GotNow
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : () -> Url -> Nav.Key -> ( Model, Cmd Msg )
init _ url key =
    let
        page =
            pageFromUrl url
    in
    ( { page = page
      , shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage navigation page
      , settings = Settings.default
      , orders = Remote.refresh Remote.NotAsked
      , table = Table.init "orders"
      , drawer = Drawer.init "order-drawer"
      , opened = Nothing
      , profile = Form.init profileForm
      }
    , Cmd.batch [ loadOrders, Task.perform GotZone Time.here, Task.perform GotNow Time.now ]
    )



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
                Just url ->
                    let
                        page =
                            pageFromUrl url
                    in
                    ( { model | page = page, shell = AppShell.setPage navigation page shell }, Cmd.map ShellMsg cmd )

                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

        GotZone zone ->
            ( { model | settings = Settings.withZone zone model.settings }, Cmd.none )

        GotNow now ->
            ( { model | settings = Settings.withNow now model.settings }, Cmd.none )

        GotOrders result ->
            ( { model | orders = Remote.settle model.orders result }, Cmd.none )

        ReloadOrders ->
            ( { model | orders = Remote.refresh model.orders }, loadOrders )

        TableMsg inner ->
            Table.update inner model.table
                |> Tuple.mapBoth (\table -> { model | table = table }) (Cmd.map TableMsg)

        Opened order ->
            -- "" for a table row: focus returns to the row when the drawer closes
            Drawer.open "" model.drawer
                |> Tuple.mapBoth (\drawer -> { model | drawer = drawer, opened = Just order }) (Cmd.map DrawerMsg)

        DrawerMsg inner ->
            Drawer.update inner model.drawer
                |> Tuple.mapBoth (\drawer -> { model | drawer = drawer }) (Cmd.map DrawerMsg)

        SetLocale code ->
            case Locale.fromCode code of
                Just locale ->
                    -- keep it between visits in your own port or API call
                    ( { model | settings = Settings.withLocale locale model.settings }, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        SetMode mode ->
            ( { model | settings = Settings.withMode mode model.settings }, Cmd.none )

        FormMsg inner ->
            Form.update profileForm inner model.profile
                |> Tuple.mapBoth (\state -> { model | profile = state }) (Cmd.map FormMsg)

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale model.settings) profileForm model.profile
            in
            ( { model | profile = attempt.state }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , attempt.request
                    |> Maybe.map (\request -> fakeSave request.ticket)
                    |> Maybe.withDefault Cmd.none
                ]
            )

        Replied ticket result ->
            Form.finish ticket result profileForm model.profile
                |> Tuple.mapBoth (\state -> { model | profile = state }) (Cmd.map FormMsg)


-- your request to the server; here it just succeeds after a wait
fakeSave : Submission.Ticket -> Cmd Msg
fakeSave ticket =
    Process.sleep 400
        |> Task.perform (\_ -> Replied ticket (Ok ""))



-- VIEW


view : Model -> Browser.Document Msg
view model =
    { title = pageTitle model.page
    , body =
        [ Klar.stylesheetFor model.settings
        , AppShell.view
            [ AppShell.state ShellMsg model.shell
            , AppShell.settings model.settings

            -- The name of the application is a link, not a heading: the page's title is the one h1.
            , AppShell.brand (AppShell.brandLink { name = "Starter", href = "/", logo = Nothing })
            , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries navigation ] model.shell)
            , AppShell.pageTitle (pageTitle model.page)

            -- Every page has its own key: a switch replaces the page's elements, so a
            -- blur on the old page never reaches the new page's update.
            , AppShell.pageKey (pageToString model.page)
            , AppShell.overlays (overlays model)
            ]
            [ viewPage model ]
        ]
    }


pageTitle : Page -> String
pageTitle page =
    case page of
        Orders ->
            "Orders"

        SettingsPage ->
            "Settings"

        NotFound ->
            "Page not found"


viewPage : Model -> Html Msg
viewPage model =
    case model.page of
        Orders ->
            viewOrders model

        SettingsPage ->
            viewSettings model

        NotFound ->
            Text.title "Page not found"


orderIds : Ids Int
orderIds =
    Ids.int


viewOrders : Model -> Html Msg
viewOrders model =
    Layout.stack [ Layout.gap 4 ]
        [ Text.title "Orders"
        , Table.view TableMsg
            [ Table.columns
                [ Table.int (Table.columnId "id") "Order" .id []
                , Table.text (Table.columnId "customer") "Customer" .customer [ Table.filterText ]
                , Table.int (Table.columnId "total") "Total (minor units)" .total []
                , Table.status (Table.columnId "status") "Status" (\o -> ( statusTone o.status, o.status )) [ Table.filterSelect ]
                ]
            , Table.rowId orderIds .id
            , Table.remote model.orders
            , Table.onRowClick Opened
            , Table.onRetry ReloadOrders
            , Table.ariaLabel "Orders"
            , Table.settings model.settings
            ]
            model.table
        ]


statusTone : String -> Theme.Tone
statusTone status =
    if status == "Shipped" then
        Theme.Success

    else
        Theme.Info


{-| Every overlay goes to the shell, also while closed. -}
overlays : Model -> List (Overlay Msg)
overlays model =
    let
        -- the title of a drawer is its heading, so the body has no Text.title of its own
        ( title, content ) =
            case model.opened of
                Just order ->
                    ( "Order " ++ String.fromInt order.id, [ Html.text order.customer ] )

                Nothing ->
                    ( "Order", [] )
    in
    [ Drawer.view DrawerMsg [ Drawer.settings model.settings ] model.drawer title content ]


viewSettings : Model -> Html Msg
viewSettings model =
    let
        locale =
            Settings.locale model.settings

        v =
            Form.bind locale FormMsg profileForm model.profile

        saving =
            Submission.status (Form.submission model.profile) == FormLayout.Submitting
    in
    Layout.stack [ Layout.gap 4 ]
        [ Text.title (Locale.pick locale { nb = "Innstillinger", en = "Settings" })
        , Card.view [ Card.title (Locale.pick locale { nb = "Språk og visning", en = "Language and appearance" }) ]
            [ Layout.stack [ Layout.gap 3 ]
                [ SegmentedControl.view
                    [ SegmentedControl.label (Locale.pick locale { nb = "Språk", en = "Language" })
                    , SegmentedControl.options (List.map (\l -> SegmentedControl.option (Locale.toCode l) (Locale.name l)) Locale.all)
                    , SegmentedControl.selected (Locale.toCode locale)
                    , SegmentedControl.onChange SetLocale
                    ]
                , SegmentedControl.view
                    [ SegmentedControl.label (Locale.pick locale { nb = "Modus", en = "Mode" })
                    , SegmentedControl.options (List.map (\m -> SegmentedControl.option m (Theme.modeName locale m)) Theme.modes)
                    , SegmentedControl.selected (Settings.mode model.settings)
                    , SegmentedControl.onChange SetMode
                    ]
                ]
            ]
        , Card.view [ Card.title "Profile" ]
            [ FormLayout.view [ FormLayout.id "profile", FormLayout.onSubmit Save, FormLayout.saving saving ]
                [ Form.summary v
                , Form.textInput v profileFields.name []
                , FormLayout.unsavedFlag [ FormLayout.settings model.settings ] (Form.isDirty model.profile)
                , FormLayout.actions
                    [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings model.settings ] (Form.submission model.profile)
                    , Layout.spacer
                    , Button.view [ Button.primary, Button.submit, Button.loading saving ] "Save"
                    ]
                ]
            ]
        ]
```

Build it with `elm make src/Main.elm --optimize --output=main.js` and serve the file compressed. A
large application with most of Klar in it is a `main.js` of 6 to 8 MB, and 1.0 to 1.3 MB on the wire with gzip:
Elm writes long names, and they compress well. klar-go sends its files gzipped by itself; for another
server turn on gzip (or brotli) for `.js` and look for `Content-Encoding` in the browser's network
panel. Judge the size by what is transferred, and add no minifier for it.

Replace `fakeOrders` with a request that maps its failure with `Remote.Problem`
(recipe 1), and `fakeSave` with one that answers `Replied ticket (Ok "")` or
`Err` (recipe 2). With a klar-go server both requests come from `Klar.Api`: copy the module `Transport` of
[HTTP.md, "The adapter"](HTTP.md#the-adapter), and add the package it needs, which is not in the list
above: `elm install elm/http`. Put `Klar.stylesheetFor model.settings` once, as above, and
nothing else is needed for the theme: do not add CSS of your own.
