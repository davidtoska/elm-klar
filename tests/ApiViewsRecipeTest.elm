module ApiViewsRecipeTest exposing (suite)

{-| The example "Saved views" in the documentation of `Klar.Api`, copied, with an adapter that
sends nothing: no answer takes away a change that the person made.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Klar.Api as Api
import Klar.ErrorState as ErrorState
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


{-| The adapter: what is sent is seen in the model, and the answers are messages of the test.
-}
send : Locale -> Api.Request answer -> (answer -> msg) -> Cmd msg
send _ _ _ =
    Cmd.none



-- THE EXAMPLE


type alias Order =
    { id : Int, status : String }


builtIn : Locale -> List SavedView
builtIn locale =
    [ SavedViews.savedView (Locale.pick locale { en = "Open", nb = "Åpne" }) (Rule.is "status" "open")
        |> SavedViews.withKey "open"
        |> SavedViews.asLocked
    ]


type alias Model =
    { locale : Locale
    , keys : Api.Keys
    , orders : ServerList.State Int Order
    , storedViews : Remote (List SavedView)
    , viewsSave : Remote () -- the latest save; Loaded () from the start
    , viewsTurn : Int -- the number of the latest read or save
    , readViewsLater : Bool
    }


type Msg
    = OrdersMsg (ServerList.Msg Order)
    | LoadViews
    | GotViews Int (Result Remote.Problem (List SavedView))
    | SaveViewsAgain
    | ViewsSaved Int (Api.Reply ())



-- at the start, for LoadViews, and when the language has changed


loadViews : Model -> ( Model, Cmd Msg )
loadViews model =
    let
        turn =
            model.viewsTurn + 1
    in
    case model.viewsSave of
        Remote.Loaded () ->
            ( { model | storedViews = Remote.Loading, viewsTurn = turn, readViewsLater = False }
            , send model.locale (Api.views "orders" (builtIn model.locale)) (GotViews turn)
            )

        _ ->
            ( { model | readViewsLater = True }, Cmd.none )



-- the `save` of a step


saveViews : List SavedView -> Model -> ( Model, Cmd Msg )
saveViews all model =
    let
        turn =
            model.viewsTurn + 1

        ( newKeys, request ) =
            Api.saveViews "orders" all model.keys
    in
    ( { model | keys = newKeys, viewsSave = Remote.Loading, viewsTurn = turn }
    , send model.locale request (ViewsSaved turn)
    )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        OrdersMsg inner ->
            follow model (ServerList.update inner model.orders)

        LoadViews ->
            loadViews model

        GotViews turn result ->
            let
                next =
                    { model | storedViews = Remote.settle model.storedViews result }
            in
            if turn /= model.viewsTurn then
                ( model, Cmd.none )

            else
                case result of
                    Ok list ->
                        follow next (ServerList.setViews list next.orders)

                    Err _ ->
                        ( next, Cmd.none )

        SaveViewsAgain ->
            saveViews (ServerList.savedViews model.orders) model

        ViewsSaved turn reply ->
            let
                ( newKeys, result ) =
                    Api.settle reply model.keys

                next =
                    { model | keys = newKeys }
            in
            if turn /= model.viewsTurn then
                ( next, Cmd.none )

            else
                case result of
                    Ok () ->
                        if model.readViewsLater then
                            loadViews { next | viewsSave = Remote.Loaded () }

                        else
                            ( { next | viewsSave = Remote.Loaded () }, Cmd.none )

                    Err problem ->
                        ( { next | viewsSave = Remote.Failed problem }, Cmd.none )



-- the one place that turns a step into commands; send `step.requests` here too


follow : Model -> ServerList.Step Int Order -> ( Model, Cmd Msg )
follow model step =
    let
        ( next, saving ) =
            case step.save of
                Just all ->
                    saveViews all model

                Nothing ->
                    ( model, Cmd.none )
    in
    ( { next | orders = step.state }, Cmd.batch [ Cmd.map OrdersMsg step.cmd, saving ] )


viewViews : Model -> Html Msg
viewViews model =
    Html.div []
        [ ServerList.viewSavedViews OrdersMsg
            [ SavedViews.remote model.storedViews, SavedViews.onRetry LoadViews ]
            model.orders
        , case model.viewsSave of
            Remote.Failed problem ->
                ErrorState.view [ ErrorState.compact, ErrorState.onRetry SaveViewsAgain ] problem

            _ ->
                Html.text ""
        ]



-- THE TESTS


start : Model
start =
    { locale = Locale.en
    , keys = Api.keys "visit"
    , orders = (ServerList.init "orders" []).state
    , storedViews = Remote.NotAsked
    , viewsSave = Remote.Loaded ()
    , viewsTurn = 0
    , readViewsLater = False
    }


named : String -> SavedView
named name =
    SavedViews.savedView name (Rule.is "status" name)


stored : List SavedView
stored =
    [ named "A", named "B" ]


run : Msg -> Model -> Model
run msg model =
    Tuple.first (update msg model)


loaded : Model
loaded =
    start |> run LoadViews |> run (GotViews 1 (Ok stored))


click : List Selector -> Model -> Result String Model
click selectors model =
    viewViews model
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate Event.click
        |> Event.toResult
        |> Result.map (\msg -> run msg model)


{-| The person opens the list and makes B the default.
-}
chooseB : Model -> Result String Model
chooseB model =
    click [ Selector.id "orders-views-trigger" ] model
        |> Result.andThen (click [ Selector.tag "button", Selector.attribute (Attr.attribute "aria-label" "Default view: B") ])


answered : Model -> Api.Answer -> Api.Reply ()
answered model answer =
    (Tuple.second (Api.saveViews "orders" (ServerList.savedViews model.orders) model.keys)).read answer


defaults : Model -> List String
defaults model =
    ServerList.savedViews model.orders |> List.filter .isDefault |> List.map .name


suite : Test
suite =
    describe "the saved views example of Klar.Api"
        [ test "a change is sent, and is the default on the screen" <|
            \_ ->
                chooseB loaded
                    |> Result.map (\model -> ( defaults model, model.viewsSave, model.viewsTurn ))
                    |> Expect.equal (Ok ( [ "B" ], Remote.Loading, 2 ))
        , test "no change can be made while the views are read again" <|
            \_ -> loaded |> run LoadViews |> chooseB |> Expect.err
        , test "an answer from before the change does not take it away" <|
            \_ ->
                chooseB loaded
                    |> Result.map (run (GotViews 1 (Ok stored)) >> defaults)
                    |> Expect.equal (Ok [ "B" ])
        , test "the views are not read while a save is on its way, and are when it went well" <|
            \_ ->
                chooseB loaded
                    |> Result.map
                        (\changed ->
                            let
                                waiting =
                                    run LoadViews changed

                                after =
                                    run (ViewsSaved 2 (answered waiting (Api.Answered 200 "{}"))) waiting
                            in
                            [ ( waiting.viewsTurn, waiting.storedViews == Remote.Loading ), ( after.viewsTurn, after.storedViews == Remote.Loading ) ]
                        )
                    |> Expect.equal (Ok [ ( 2, False ), ( 3, True ) ])
        , test "a save that failed is said, keeps the change, and is sent again" <|
            \_ ->
                chooseB loaded
                    |> Result.andThen
                        (\changed ->
                            let
                                failed =
                                    run (ViewsSaved 2 (answered changed Api.NoAnswer)) changed
                            in
                            click [ Selector.tag "button", Selector.containing [ Selector.text "Try again" ] ] failed
                                |> Result.map
                                    (\again ->
                                        ( defaults (run LoadViews failed)
                                        , again.viewsSave
                                        , (run (ViewsSaved 3 (answered again (Api.Answered 200 "{}"))) again).viewsSave
                                        )
                                    )
                        )
                    |> Expect.equal (Ok ( [ "B" ], Remote.Loading, Remote.Loaded () ))
        , test "the late answer to an older save does not count" <|
            \_ ->
                chooseB loaded
                    |> Result.map (\changed -> (run (ViewsSaved 1 (answered changed Api.NoAnswer)) changed).viewsSave)
                    |> Expect.equal (Ok Remote.Loading)
        ]
