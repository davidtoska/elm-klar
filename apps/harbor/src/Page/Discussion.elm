module Page.Discussion exposing (Model, Msg, count, enter, init, isDirty, overlays, update, view)

{-| The discussion of an order or an offer (H26): internal notes and comments shared with the customer
as two threads, beside each other in the workspace; in the portal the customer has the shared one. The
first shared comment of a session asks before it is posted, with the customer's name. One model
serves the four pages, so the answer to that question counts for all of them.
-}

import Api exposing (Failure)
import Api.Work as Work exposing (Comment, Comments)
import Context exposing (Context)
import Copy.Work as T
import Html exposing (Html)
import Klar.Card as Card
import Klar.CommentThread as Thread
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Text as Text
import Time


type alias Model =
    { path : String
    , comments : Remote Comments
    , internal : Thread.State
    , shared : Thread.State
    , sending : Maybe Post
    , failed : Maybe ( Bool, String )
    , dialog : ConfirmDialog.State
    , asking : Maybe Post
    , confirmed : Bool
    , sequence : Int
    }


type alias Post =
    { shared : Bool, submission : Thread.Submission Int }


type Msg
    = ThreadMsg Bool Thread.Msg
    | Got String (Result Failure Comments)
    | Submit Bool (Thread.Submission Int)
    | Confirmed
    | Cancelled
    | DialogMsg ConfirmDialog.Msg
    | Posted String Post (Result Failure Comment)
    | Retry


init : Model
init =
    { path = ""
    , comments = Remote.NotAsked
    , internal = Thread.init "discussion-internal"
    , shared = Thread.init "discussion-shared"
    , sending = Nothing
    , failed = Nothing
    , dialog = ConfirmDialog.init "discussion-share"
    , asking = Nothing
    , confirmed = False
    , sequence = 0
    }


{-| The page shows the discussion of a record (`Just "orders/harbor-O1"`) or none. The same record again
only asks for the comments: what is being written stays.
-}
enter : (String -> String) -> Maybe String -> Model -> ( Model, Cmd Msg )
enter scope path model =
    case path of
        Nothing ->
            ( if model.path == "" then
                model

              else
                { init | confirmed = model.confirmed, sequence = model.sequence }
            , Cmd.none
            )

        Just record ->
            let
                here =
                    if record == model.path then
                        { model | comments = Remote.refresh model.comments }

                    else
                        { init | path = record, comments = Remote.Loading, confirmed = model.confirmed, sequence = model.sequence }
            in
            ( here, load scope record )


load : (String -> String) -> String -> Cmd Msg
load scope path =
    Api.get (scope (path ++ "/comments")) Work.commentsDecoder (Got path)


{-| Something is written and not posted.
-}
isDirty : Model -> Bool
isDirty model =
    List.any (Thread.draft >> String.trim >> (/=) "") [ model.internal, model.shared ]


count : Model -> Int
count model =
    Remote.toMaybe model.comments |> Maybe.map (.items >> List.length) |> Maybe.withDefault 0


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Maybe Failure )
update ctx scope msg model =
    case msg of
        ThreadMsg shared inner ->
            let
                ( thread, cmd ) =
                    Thread.update inner (threadOf shared model)
            in
            ( putThread shared thread model, Cmd.map (ThreadMsg shared) cmd, Nothing )

        Got path result ->
            if path /= model.path then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok comments ->
                        ( { model | comments = Remote.Loaded comments }, Cmd.none, Nothing )

                    Err failure ->
                        ( { model | comments = Remote.settle model.comments (Err (Api.failureProblem failure)) }, Cmd.none, ended failure )

        Submit shared submission ->
            let
                post =
                    { shared = shared, submission = submission }
            in
            if shared && not model.confirmed && ctx.user.actor.role /= "customer" then
                ConfirmDialog.open "" model.dialog
                    |> (\( dialog, cmd ) -> ( { model | dialog = dialog, asking = Just post }, Cmd.map DialogMsg cmd, Nothing ))

            else
                send ctx scope post model

        Confirmed ->
            case model.asking of
                Just post ->
                    let
                        ( dialog, dialogCmd ) =
                            ConfirmDialog.close model.dialog

                        ( next, cmd, failure ) =
                            send ctx scope post { model | dialog = dialog, asking = Nothing, confirmed = True }
                    in
                    ( next, Cmd.batch [ Cmd.map DialogMsg dialogCmd, cmd ], failure )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Cancelled ->
            ConfirmDialog.close model.dialog
                |> (\( dialog, cmd ) -> ( { model | dialog = dialog, asking = Nothing }, Cmd.map DialogMsg cmd, Nothing ))

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog
                |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Nothing ))

        Posted path post result ->
            if path /= model.path then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok comment ->
                        ( { model
                            | sending = Nothing
                            , failed = Nothing
                            , sequence = model.sequence + 1
                            , comments = Remote.map (\c -> { c | items = List.filter (\i -> i.id /= comment.id) c.items ++ [ comment ] }) model.comments
                          }
                            |> putThread post.shared (Thread.acknowledge post.submission (threadOf post.shared model))
                        , Cmd.none
                        , Nothing
                        )

                    Err failure ->
                        ( { model
                            | sending = Nothing
                            , failed = Just ( post.shared, Api.message ctx.locale failure )
                            , sequence =
                                -- No answer: the next try keeps the id, so it cannot be posted twice.
                                if failure.status == 0 then
                                    model.sequence

                                else
                                    model.sequence + 1
                          }
                        , Cmd.none
                        , ended failure
                        )

        Retry ->
            ( { model | comments = Remote.refresh model.comments }, load scope model.path, Nothing )


ended : Failure -> Maybe Failure
ended failure =
    if failure.status == 401 then
        Just failure

    else
        Nothing


send : Context -> (String -> String) -> Post -> Model -> ( Model, Cmd Msg, Maybe Failure )
send ctx scope post model =
    ( { model | sending = Just post, failed = Nothing }
    , Work.postComment
        (String.join "-" [ ctx.keySeed, "comment", ctx.user.actor.id, String.replace "/" "-" model.path, String.fromInt (count model), String.fromInt model.sequence ])
        (scope (model.path ++ "/comments"))
        { shared = post.shared, parent = Thread.submissionParent post.submission, body = Thread.submissionBody post.submission }
        (Posted model.path post)
    , Nothing
    )


threadOf : Bool -> Model -> Thread.State
threadOf shared model =
    if shared then
        model.shared

    else
        model.internal


putThread : Bool -> Thread.State -> Model -> Model
putThread shared thread model =
    if shared then
        { model | shared = thread }

    else
        { model | internal = thread }


view : Context -> Model -> Html Msg
view ctx model =
    let
        locale =
            ctx.locale

        customer =
            customerOf model
    in
    if ctx.user.actor.role == "customer" then
        Card.view [ Card.title (T.messages locale), Card.id "discussion" ] [ threadView ctx (T.messages locale) True model ]

    else
        Layout.grid [ Layout.minColumn 320, Layout.gap 6 ]
            [ Card.view [ Card.title (T.internal locale), Card.id "discussion-internal-card" ]
                [ Layout.stack [ Layout.gap 3 ] [ Text.caption (T.internalHint locale), threadView ctx (T.internal locale) False model ] ]
            , Card.view [ Card.title (T.shared locale), Card.id "discussion-shared-card" ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ if customer == "" then
                        Html.text ""

                      else
                        Text.caption (T.sharedHint locale customer)
                    , threadView ctx (T.shared locale) True model
                    ]
                ]
            ]


customerOf : Model -> String
customerOf model =
    Remote.toMaybe model.comments |> Maybe.map .customer |> Maybe.withDefault ""


threadView : Context -> String -> Bool -> Model -> Html Msg
threadView ctx label shared model =
    Thread.view (ThreadMsg shared)
        ([ Thread.onRetry Retry
         , Thread.maxLength 4000
         , Thread.sending (model.sending |> Maybe.map (.shared >> (==) shared) |> Maybe.withDefault False)
         , Thread.errorMaybe (model.failed |> Maybe.andThen (whenThread shared))
         , Thread.settings ctx.settings
         ]
            ++ (if ctx.can "comments.write" then
                    [ Thread.onSubmit (Submit shared) ]

                else
                    []
               )
        )
        { label = label
        , ids = Ids.int
        , comments = Remote.map (.items >> List.filter (\c -> c.shared == shared) >> List.map toComment) model.comments
        }
        (threadOf shared model)


whenThread : Bool -> ( Bool, String ) -> Maybe String
whenThread shared ( failed, message ) =
    if failed == shared then
        Just message

    else
        Nothing


toComment : Comment -> Thread.Comment Int
toComment comment =
    Thread.comment
        { id = comment.id
        , author = comment.authorName
        , body = comment.body
        , at = Date.posixFromIso comment.at |> Maybe.withDefault (Time.millisToPosix 0)
        }
        |> (if comment.parent == 0 then
                identity

            else
                Thread.replyTo comment.parent
           )


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        customer =
            customerOf model
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.message (T.shareMessage ctx.locale customer)
        , ConfirmDialog.confirmLabel (T.shareConfirm ctx.locale)
        , ConfirmDialog.onConfirm Confirmed
        , ConfirmDialog.onCancel Cancelled
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (T.shareTitle ctx.locale customer)
    ]
