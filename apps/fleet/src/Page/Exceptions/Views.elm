module Page.Exceptions.Views exposing (Model, Msg(..), failure, init, load, statusParam, update, view)

{-| The saved views of the exception queue: a plain `SavedViews` beside the `WorkQueue` (the
WorkQueue docs, "Saved views"), with no `ServerList` behind it. The queue's one filter is the
status, kept as a rule (`StatusRule`) that the status control sets and an applied view replaces;
the queue asks for the statuses the rule names. The server keeps the views per user
(`Klar.Api.views` and `saveViews`, the list `exceptions`), under the same rules as
`Page.ListViews`: a save writes the whole list, so nothing is saved before the views have come,
they are not read while a save is on its way or has failed, and only the answer to the latest
question counts.
-}

import Api
import Context exposing (Context)
import Copy.Bulk as BulkWords
import Copy.Exceptions as Words
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.ErrorState as ErrorState
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule exposing (Rule)
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.Select as Select
import StatusRule
import Transport
import Ui


{-| `saving` is the latest save (`Loaded ()` from the start) and `turn` the number of the latest question.
-}
type alias Model =
    { views : SavedViews.State
    , rule : Rule
    , stored : Remote (List SavedView)
    , saving : Remote ()
    , turn : Int
    , keys : KlarApi.Keys
    , status : Select.State String
    }


type Msg
    = ViewsMsg SavedViews.Msg
    | Status (Select.Msg String)
    | Got Int (Result Remote.Problem (List SavedView))
    | Retry
    | SaveAgain
    | Saved Int (KlarApi.Reply ())


{-| The seed is the page's.
-}
init : String -> Model
init seed =
    { views = SavedViews.init "exceptions-views"
    , rule = Rule.emptyGroup
    , stored = Remote.NotAsked
    , saving = Remote.Loaded ()
    , turn = 0
    , keys = KlarApi.keys (seed ++ "-views")
    , status = Select.init "exceptions-status"
    }


{-| The failure that may end the session (a 401 is handled by Main).
-}
failure : Msg -> Maybe Remote.Problem
failure msg =
    case msg of
        Got _ (Err f) ->
            Just f

        Saved _ reply ->
            Ui.errorOf (KlarApi.result reply)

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


{-| Asks for the person's views the first time, and after a failure.
-}
load : Context -> Model -> ( Model, Cmd Msg )
load ctx model =
    if model.stored == Remote.NotAsked || Remote.isFailed model.stored then
        read ctx model

    else
        ( model, Cmd.none )


read : Context -> Model -> ( Model, Cmd Msg )
read ctx model =
    let
        turn =
            model.turn + 1
    in
    ( { model | stored = Remote.Loading, turn = turn }
    , Transport.send ctx.locale (KlarApi.views "exceptions" []) (Got turn)
    )


{-| Stores the whole list, unless the person's views have not come: the list would take their place.
-}
save : Context -> List SavedView -> Model -> ( Model, Cmd Msg )
save ctx all model =
    case model.stored of
        Remote.Loaded _ ->
            let
                turn =
                    model.turn + 1

                ( keys, request ) =
                    KlarApi.saveViews "exceptions" all model.keys
            in
            ( { model | keys = keys, saving = Remote.Loading, turn = turn }
            , Transport.send ctx.locale request (Saved turn)
            )

        _ ->
            ( model, Cmd.none )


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

                ( stored, saving ) =
                    if List.isEmpty (SavedViews.changes (SavedViews.views model.views) (SavedViews.views views)) then
                        ( next, Cmd.none )

                    else
                        save ctx (SavedViews.views views) next
            in
            ( stored
            , Cmd.batch [ Cmd.map ViewsMsg cmd, saving ]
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
            read ctx model |> quiet

        Got turn result ->
            ( if turn == model.turn then
                { model
                    | stored = Remote.settle model.stored result
                    , views = result |> Result.map (\views -> SavedViews.setViews views model.views) |> Result.withDefault model.views
                }

              else
                model
            , Cmd.none
            , False
            )

        SaveAgain ->
            save ctx (SavedViews.views model.views) model |> quiet

        Saved turn reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            ( { model
                | keys = keys
                , saving =
                    if turn == model.turn then
                        Remote.settle Remote.Loading result

                    else
                        model.saving
              }
            , Cmd.none
            , False
            )


quiet : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Bool )
quiet ( model, cmd ) =
    ( model, cmd, False )


{-| The views button and the status control, and while the last save has failed what happened and a retry.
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
            , SavedViews.remote model.stored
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
        , case model.saving of
            Remote.Failed problem ->
                ErrorState.view
                    [ ErrorState.compact, ErrorState.onRetry SaveAgain, ErrorState.settings settings ]
                    (Remote.withTitle (BulkWords.viewsNotSaved locale) problem)

            _ ->
                Html.text ""
        ]
