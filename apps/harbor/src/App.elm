module App exposing (Model, Msg(..), authenticationFailure, context, currentActor, currentUser, customersDid, get, onSameRoute, orderDid, ordersDid, scoped, settleReply)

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
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.Customer
import Page.CustomerForm
import Page.Customers as Customers
import Page.Order
import Page.Orders as Orders
import Page.SignIn as SignIn
import Route exposing (Route)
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
