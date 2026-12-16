module Page.Exceptions.Views exposing (Model, Msg, failure, init, load, statusParam, update, view)

{-| The saved views of the exception queue. The queue is a `WorkQueue`, not a `ServerList`, so a
hidden `ServerList` state holds the views and the rule (its only condition is the status, as in
`StatusRule`); the queue asks for the statuses the rule names. The server keeps the views per
user under `/api/views/exceptions`.
-}

import Api exposing (Failure)
import Context exposing (Context)
import Copy.Bulk as BulkWords
import Copy.Exceptions as Words
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.SavedViews as SavedViews
import Klar.Select as Select
import Klar.ServerList as ServerList
import StatusRule
import Time


type alias Model =
    { list : ServerList.State Int ()
    , remote : Remote ()
    , status : Select.State String
    , saves : Int
    }


type Msg
    = Table (ServerList.Msg ())
    | Status (Select.Msg String)
    | Got (Result Failure (List SavedViews.SavedView))
    | Retry
    | Saved (Result Failure ())


init : Model
init =
    { list = (ServerList.init "exceptions" []).state
    , remote = Remote.NotAsked
    , status = Select.init "exceptions-status"
    , saves = 0
    }


{-| The failure that may end the session (a 401 is handled by Main).
-}
failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got (Err f) ->
            Just f

        Saved (Err f) ->
            Just f

        _ ->
            Nothing


{-| The statuses the queue asks for: the rule's, else the unresolved ones.
-}
statusParam : Model -> String
statusParam model =
    case StatusRule.params (ServerList.rule model.list) of
        ( _, value ) :: _ ->
            value

        [] ->
            "open,acknowledged"


{-| Asks for the user's views once.
-}
load : Model -> ( Model, Cmd Msg )
load model =
    if Remote.isLoaded model.remote || Remote.isLoading model.remote then
        ( model, Cmd.none )

    else
        ( { model | remote = Remote.Loading }
        , Api.get "/api/views/exceptions" (D.list (D.oneOf [ D.map Just SavedViews.decoder, D.succeed Nothing ]) |> D.map (List.filterMap identity)) Got
        )


{-| A step of the views, and whether the status the queue asks for changed (the page then reads
its rows again).
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        Table inner ->
            follow ctx model (ServerList.update inner model.list)

        Status inner ->
            let
                ( status, cmd ) =
                    Select.update inner model.status

                ( next, more, changed ) =
                    if Select.value status /= Select.value model.status then
                        follow ctx { model | status = status } (ServerList.setRule (StatusRule.withStatus (Select.value status) (ServerList.rule model.list)) model.list)

                    else
                        ( { model | status = status }, Cmd.none, False )
            in
            ( next, Cmd.batch [ Cmd.map Status cmd, more ], changed )

        Retry ->
            let
                ( next, cmd ) =
                    load { model | remote = Remote.NotAsked }
            in
            ( next, cmd, False )

        Got (Ok views) ->
            follow ctx { model | remote = Remote.Loaded () } (ServerList.setViews views model.list)

        Got (Err f) ->
            ( { model | remote = Remote.Failed (Api.failureProblem f) }, Cmd.none, False )

        Saved (Err f) ->
            ( { model | remote = Remote.Failed (Api.failureProblem f) }, Cmd.none, False )

        Saved (Ok ()) ->
            ( model, Cmd.none, False )


follow : Context -> Model -> ServerList.Step Int () -> ( Model, Cmd Msg, Bool )
follow ctx model step =
    let
        before =
            statusParam model

        next =
            { model
                | list = step.state
                , status = Select.setValue (StatusRule.status (ServerList.rule step.state)) model.status
                , saves =
                    if step.save == Nothing then
                        model.saves

                    else
                        model.saves + 1
            }

        save =
            case step.save of
                Just views ->
                    Api.send "PUT" "/api/views/exceptions" (Just ("exceptions-views-" ++ String.fromInt (Time.posixToMillis ctx.now) ++ "-" ++ String.fromInt model.saves)) (Just (E.list SavedViews.encode views)) (D.succeed ()) Saved

                Nothing ->
                    Cmd.none
    in
    ( next, Cmd.batch [ Cmd.map Table step.cmd, save ], statusParam next /= before )


{-| The views button and the status control.
-}
view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        locale =
            ctx.locale
    in
    Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
        [ ServerList.viewSavedViews Table
            [ SavedViews.label (BulkWords.viewsLabel locale)
            , SavedViews.remote (Remote.map (\_ -> []) model.remote)
            , SavedViews.onRetry Retry
            , SavedViews.settings settings
            ]
            model.list
        , Select.view Status
            [ Select.label (Words.word locale "statusFilter")
            , Select.placeholder (Words.word locale "unresolved")
            , Select.clearable
            , Select.options (List.map (\value -> Select.option value (Words.status locale value)) [ "open", "acknowledged", "resolved" ])
            , Select.settings settings
            ]
            model.status
        ]
