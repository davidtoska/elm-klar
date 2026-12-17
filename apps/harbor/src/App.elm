module App exposing (Model, Msg(..), authenticationFailure, commandEnv, context, currentActor, currentUser, customersDid, get, onSameRoute, orderDid, ordersDid, persistPreferences, quotationMsg, quotationsDid, scoped, settleReply, shortcutMsg, shortcuts)

{-| Main's model, its messages and the small helpers every part of Main uses: the session, the
scoped path, a reply for the current generation. Main keeps `init`, `update` and the port;
`View` draws. Split out of Main in H10 (Main was 792 lines, the limit is 600).
-}

import Api exposing (Actor, DemoUser, Failure, User)
import Api.Records exposing (Detail, Outcome, Page, Workspace)
import Browser
import Browser.Navigation as Nav
import Command
import Context exposing (Context)
import Dict
import File exposing (File)
import Json.Decode as D
import Json.Encode as E
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Table as Table
import Klar.Theme as Theme
import Page.Customer
import Page.CustomerForm
import Page.Customers as Customers
import Page.Order
import Page.Orders as Orders
import Page.Quotation
import Page.Quotations as Quotations
import Page.SignIn as SignIn
import Route exposing (Route)
import Task
import Time


type alias Model =
    { key : Nav.Key
    , nonce : String
    , route : Route
    , shell : AppShell.State String
    , guard : LeaveGuard.Guard String Route
    , settings : Settings.Settings
    , session : Remote User
    , previousActor : Maybe Actor
    , signIn : SignIn.Model
    , userMenu : Menu.State
    , workspace : Remote Workspace
    , page : Remote Page
    , detail : Remote Detail
    , table : Table.State String
    , command : Command.State
    , generation : Int
    , notice : Maybe ( Theme.Tone, String )
    , uploading : Bool
    , customers : Customers.Model
    , query : String
    , customer : Page.Customer.Model
    , customerForm : Maybe Page.CustomerForm.Model
    , orders : Orders.Model
    , order : Page.Order.Model
    , quotation : Page.Quotation.Model
    , quotations : Quotations.Model
    , shortcuts : Shortcut.State
    }


type Msg
    = ShellMsg AppShell.Msg
    | GuardMsg LeaveGuard.Msg
    | LinkClicked Browser.UrlRequest
    | SessionReply Int (Result Failure User)
    | WorkspaceReply Int (Result Failure Workspace)
    | PageReply Int (Result Failure Page)
    | DetailReply Int (Result Failure Detail)
    | SignInMsg SignIn.Msg
    | UserMenuMsg Menu.Msg
    | SwitchDemoUser DemoUser
    | DemoSwitched (Result Failure User)
    | Logout
    | LoggedOut (Result Failure Bool)
    | TableMsg Table.Msg
    | CommandMsg Command.Msg
    | Refresh
    | Tick Time.Posix
    | ToggleLocale
    | SetLocale Locale.Locale
    | SetMode Theme.Mode
    | SetDensity Theme.Density
    | DismissNotice
    | ChooseFile
    | FileChosen File
    | FileUploaded Int (Result Failure Outcome)
    | CustomersMsg Customers.Msg
    | CustomerMsg Page.Customer.Msg
    | CustomerFormMsg Page.CustomerForm.Msg
    | OrdersMsg Orders.Msg
    | OrderMsg Page.Order.Msg
    | QuotationMsg Page.Quotation.Msg
    | QuotationsMsg Quotations.Msg
    | ShortcutMsg Shortcut.Msg
    | NoOp


currentUser : Model -> Maybe User
currentUser model =
    Remote.toMaybe model.session


currentActor : Model -> Maybe Actor
currentActor model =
    currentUser model |> Maybe.map .actor


context : Model -> User -> Context
context model user =
    Context.init model.settings user model.nonce


scoped : Model -> String -> String
scoped model =
    Api.scoped (currentActor model)


get : Model -> String -> D.Decoder a -> (Result Failure a -> Msg) -> Cmd Msg
get model path decoder toMsg =
    Api.get (scoped model path) decoder toMsg


{-| A page's state is kept while the route stays the same, and fresh on another route.
-}
onSameRoute : Route -> Model -> (Model -> a) -> a -> a
onSameRoute route model read fresh =
    if route == model.route then
        read model

    else
        fresh


{-| A step of the customer list: its commands, and the address it says the list is at now.
-}
customersDid : Model -> ( Customers.Model, Cmd Customers.Msg, Customers.Out ) -> ( Model, Cmd Msg )
customersDid model ( customers, cmd, out ) =
    listDid { model | customers = customers } (Cmd.map CustomersMsg cmd) out


{-| A step of the order list (H12), as `customersDid`.
-}
ordersDid : Model -> ( Orders.Model, Cmd Orders.Msg, Orders.Out ) -> ( Model, Cmd Msg )
ordersDid model ( orders, cmd, out ) =
    listDid { model | orders = orders } (Cmd.map OrdersMsg cmd) out


quotationsDid : Model -> ( Quotations.Model, Cmd Quotations.Msg, Quotations.Out ) -> ( Model, Cmd Msg )
quotationsDid model ( quotations, cmd, out ) =
    listDid { model | quotations = quotations } (Cmd.map QuotationsMsg cmd) out


listDid : Model -> Cmd Msg -> Result () (Maybe String) -> ( Model, Cmd Msg )
listDid next cmd out =
    case out of
        Err () ->
            ( authenticationFailure (Failure 401 "unauthenticated" "" Dict.empty) next, cmd )

        Ok (Just query) ->
            ( { next | query = query }
            , Cmd.batch
                [ cmd
                , if query == next.query then
                    Cmd.none

                  else
                    Nav.replaceUrl next.key (Route.href next.route ++ Route.withQuery query)
                ]
            )

        Ok Nothing ->
            ( next, cmd )


{-| A step of the order workspace: a 401 ends the session.
-}
orderDid : Model -> ( Page.Order.Model, Cmd Page.Order.Msg, Page.Order.Out ) -> ( Model, Cmd Msg )
orderDid model ( order, cmd, out ) =
    case out of
        Page.Order.SignedOut failure ->
            ( authenticationFailure failure { model | order = order }, Cmd.map OrderMsg cmd )

        Page.Order.Stay ->
            ( { model | order = order }, Cmd.map OrderMsg cmd )


{-| A step of the quotation workspace: a 401 ends the session.
-}
quotationDid : Model -> ( Page.Quotation.Model, Cmd Page.Quotation.Msg, Page.Quotation.Out ) -> ( Model, Cmd Msg )
quotationDid model ( quotation, cmd, out ) =
    case out of
        Page.Quotation.SignedOut failure ->
            ( authenticationFailure failure { model | quotation = quotation }, Cmd.map QuotationMsg cmd )

        Page.Quotation.Stay ->
            ( { model | quotation = quotation }, Cmd.map QuotationMsg cmd )

        Page.Quotation.Review submit ->
            -- "Save and request review": the saved revision's own `submit` form opens.
            ( { model | quotation = quotation }, Cmd.batch [ Cmd.map QuotationMsg cmd, Task.perform (\_ -> CommandMsg (Command.OpenAction submit)) (Task.succeed ()) ] )


{-| The root list of keyboard shortcuts (Klar.Shortcut: one list at the root, built from the
route): `Mod+S` saves the lines of the quotation workspace, also from inside a grid cell.
-}
shortcuts : Model -> List (Shortcut.Shortcut Msg)
shortcuts model =
    if Route.kind model.route == "quotations" && Route.record model.route /= "" then
        [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 's')) "Quotation" "Save" (QuotationMsg Page.Quotation.save) |> Shortcut.inInputs ]

    else
        []


shortcutMsg : Shortcut.Msg -> Model -> ( Model, Cmd Msg )
shortcutMsg inner model =
    case Shortcut.update (shortcuts model) inner model.shortcuts of
        ( state, Just (QuotationMsg fired) ) ->
            quotationMsg fired { model | shortcuts = state }

        ( state, _ ) ->
            ( { model | shortcuts = state }, Cmd.none )


commandEnv : Model -> Command.Env
commandEnv model =
    { nonce = model.nonce
    , scope = scoped model
    , locale = Settings.locale model.settings
    , kind = Route.kind model.route
    , record = Route.record model.route
    , revision =
        -- The record page, the order or the quotation workspace: whichever holds the record of the address.
        [ Remote.toMaybe model.detail, Remote.toMaybe model.quotation.quote |> Maybe.map Tuple.first, Remote.toMaybe model.order.order |> Maybe.map Tuple.first ]
            |> List.filterMap identity
            |> List.filter (\d -> d.record.id == Route.record model.route)
            |> List.head
            |> Maybe.map (.record >> .revision)
            |> Maybe.withDefault 0
    , zone = Settings.zone model.settings
    }


{-| A message of the quotation workspace, which needs the context (its grid reads the locale).
-}
quotationMsg : Page.Quotation.Msg -> Model -> ( Model, Cmd Msg )
quotationMsg inner model =
    case currentUser model of
        Just user ->
            Page.Quotation.update (context model user) (scoped model) inner model.quotation |> quotationDid model

        Nothing ->
            ( model, Cmd.none )


authenticationFailure : Failure -> Model -> Model
authenticationFailure failure model =
    if failure.status == 401 || failure.status == 403 then
        { model
            | session = Remote.Failed (Api.failureProblem failure)
            , previousActor = currentActor model |> Maybe.map Just |> Maybe.withDefault model.previousActor
            , workspace = Remote.NotAsked
            , page = Remote.NotAsked
            , detail = Remote.NotAsked
            , generation = model.generation + 1
        }

    else
        model


{-| A reply for the current generation: a 401 or 403 ends the session, and the data is
settled unless the session ended.
-}
settleReply : Int -> Result Failure a -> Model -> (Remote a -> Model -> Model) -> (Result Failure a -> Remote a) -> ( Model, Cmd Msg )
settleReply generation result model set settled =
    if generation /= model.generation then
        ( model, Cmd.none )

    else
        let
            next =
                case result of
                    Err failure ->
                        authenticationFailure failure model

                    Ok _ ->
                        model
        in
        if currentActor next == Nothing then
            ( set Remote.NotAsked next, Cmd.none )

        else
            ( set (settled result) next, Cmd.none )


{-| The person's choices go to the browser (the port Main gives) and, signed in, to the server.
-}
persistPreferences : (String -> Cmd Msg) -> Model -> ( Model, Cmd Msg )
persistPreferences savePreferences model =
    let
        encoded =
            Settings.encodePreferences model.settings

        ( sequence, command ) =
            Command.takeSequence model.command
    in
    ( { model | command = command }
    , Cmd.batch
        [ savePreferences (E.encode 0 encoded)
        , case currentActor model of
            Just _ ->
                Api.change (model.nonce ++ "-preferences-" ++ String.fromInt sequence) "PUT" (scoped model "preferences") (Just encoded) (D.field "locale" D.string) (\_ -> NoOp)

            Nothing ->
                Cmd.none
        ]
    )
