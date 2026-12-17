module Page.Exceptions.Views exposing (Model, Msg, failure, init, load, statusParam, update, view)

{-| The saved views of the exception queue: a plain `SavedViews` beside the `WorkQueue` (the
WorkQueue docs, "Saved views"), with no `ServerList` behind it. The queue's one filter is the
status, kept as a rule (`StatusRule`) that the status control sets and an applied view replaces;
the queue asks for the statuses the rule names. The server keeps the views per user under
`/api/views/exceptions`.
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
import Klar.Rule as Rule exposing (Rule)
import Klar.SavedViews as SavedViews
import Klar.Select as Select
import StatusRule
import Time


type alias Model =
    { views : SavedViews.State
    , rule : Rule
    , remote : Remote ()
    , status : Select.State String
    , saves : Int
    }


type Msg
    = ViewsMsg SavedViews.Msg
    | Status (Select.Msg String)
    | Got (Result Failure (List SavedViews.SavedView))
    | Retry
    | Saved (Result Failure ())


init : Model
init =
    { views = SavedViews.init "exceptions-views"
    , rule = Rule.emptyGroup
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
    case StatusRule.params model.rule of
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
        ViewsMsg inner ->
            let
                ( views, cmd ) =
                    SavedViews.update inner model.views

                stored =
                    not (List.isEmpty (SavedViews.changes (SavedViews.views model.views) (SavedViews.views views)))

                next =
                    if SavedViews.revision views /= SavedViews.revision model.views then
                        -- a view was applied (or reset): its rule is the queue's filter now
                        let
                            rule =
                                SavedViews.active views |> Maybe.map .rule |> Maybe.withDefault Rule.emptyGroup
                        in
                        { model | views = views, rule = rule, status = Select.setValue (StatusRule.status rule) model.status }

                    else
                        { model | views = views }

                saved =
                    if stored then
                        save ctx model.saves (SavedViews.views views)

                    else
                        Cmd.none
            in
            ( { next
                | saves =
                    if stored then
                        next.saves + 1

                    else
                        next.saves
              }
            , Cmd.batch [ Cmd.map ViewsMsg cmd, saved ]
            , statusParam next /= statusParam model
            )

        Status inner ->
            let
                ( status, cmd ) =
                    Select.update inner model.status

                changed =
                    Select.value status /= Select.value model.status

                next =
                    if changed then
                        { model | status = status, rule = StatusRule.withStatus (Select.value status) model.rule }

                    else
                        { model | status = status }
            in
            ( next, Cmd.map Status cmd, changed )

        Retry ->
            let
                ( next, cmd ) =
                    load { model | remote = Remote.NotAsked }
            in
            ( next, cmd, False )

        Got (Ok views) ->
            ( { model | remote = Remote.Loaded (), views = SavedViews.setViews views model.views }, Cmd.none, False )

        Got (Err f) ->
            ( { model | remote = Remote.Failed (Api.failureProblem f) }, Cmd.none, False )

        Saved (Err f) ->
            ( { model | remote = Remote.Failed (Api.failureProblem f) }, Cmd.none, False )

        Saved (Ok ()) ->
            ( model, Cmd.none, False )


save : Context -> Int -> List SavedViews.SavedView -> Cmd Msg
save ctx n views =
    Api.send "PUT" "/api/views/exceptions" (Just ("exceptions-views-" ++ String.fromInt (Time.posixToMillis ctx.now) ++ "-" ++ String.fromInt n)) (Just (E.list SavedViews.encode views)) (D.succeed ()) Saved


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
        [ SavedViews.view ViewsMsg
            [ SavedViews.label (BulkWords.viewsLabel locale)
            , SavedViews.currentRule model.rule
            , SavedViews.remote (Remote.map (\_ -> []) model.remote)
            , SavedViews.onRetry Retry
            , SavedViews.settings settings
            ]
            model.views
        , Select.view Status
            [ Select.label (Words.word locale "statusFilter")
            , Select.placeholder (Words.word locale "unresolved")
            , Select.clearable
            , Select.options (List.map (\value -> Select.option value (Words.status locale value)) [ "open", "acknowledged", "resolved" ])
            , Select.settings settings
            ]
            model.status
        ]
