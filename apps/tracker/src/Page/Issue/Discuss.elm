module Page.Issue.Discuss exposing (composerId, removeOverlay, update, view)

{-| The comments of an issue on `Klar.CommentThread`: replies, edit and delete of one's own
comments, loading more pages. The draft stays in the thread; one Idempotency-Key belongs to one
unchanged draft, so a retry after a failure or a 401 repeats the same write.
-}

import Api exposing (Comment, IssueDetail)
import Api.Issues
import Browser.Dom as Dom
import Context exposing (Context, Out)
import Copy
import Copy.Discussion as D
import Copy.Failure
import Dict
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.CommentThread as Thread
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Ids as Ids exposing (Ids)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Page.Issue.Send exposing (loadActivity, nextKey)
import Page.Issue.Sync exposing (endedBy)
import Page.Issue.Types exposing (Model, Msg(..))
import Task


ids : Ids Int
ids =
    Ids.int


{-| The id of the thread's box for a new comment (the page key `m` focuses it).
-}
composerId : String
composerId =
    "issue-thread-draft"


pageSize : Int
pageSize =
    100


focusId : String -> Cmd Msg
focusId id =
    Task.attempt (\_ -> NoFocus) (Dom.focus id)


replaceComment : Comment -> Model -> Model
replaceComment changed model =
    { model
        | comments =
            Remote.map
                (\page ->
                    { page
                        | items =
                            List.map
                                (\c ->
                                    if c.id == changed.id then
                                        changed

                                    else
                                        c
                                )
                                page.items
                    }
                )
                model.comments
    }


bumpCount : Int -> Model -> Model
bumpCount by model =
    { model | detail = Remote.map (\d -> { d | commentCount = max 0 (d.commentCount + by) }) model.detail }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        MoreComments ->
            case Remote.toMaybe model.detail of
                Just d ->
                    let
                        loaded =
                            Remote.toMaybe model.comments |> Maybe.map (.items >> List.length) |> Maybe.withDefault 0
                    in
                    ( { model | commentsMore = True }
                    , Api.get (Api.Issues.commentsPath d.issue.id (loaded // pageSize + 1)) Api.commentPageDecoder (MoreCommentsReply model.generation)
                    , []
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        MoreCommentsReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok more ->
                        ( { model
                            | commentsMore = False
                            , comments = Remote.map (\page -> { page | items = page.items ++ more.items, total = more.total }) model.comments
                          }
                        , Cmd.none
                        , []
                        )

                    Err failure ->
                        ( { model | commentsMore = False, comments = Remote.settle model.comments (Err (Api.toProblem failure)) }, Cmd.none, endedBy failure )

        ThreadMsg inner ->
            let
                ( thread, cmd ) =
                    Thread.update inner model.thread
            in
            ( { model | thread = thread }, Cmd.map ThreadMsg cmd, [] )

        PostComment submission ->
            case Remote.toMaybe model.detail of
                Nothing ->
                    ( model, Cmd.none, [] )

                Just detail ->
                    let
                        body =
                            Thread.submissionBody submission

                        parent =
                            Thread.submissionParent submission

                        signature =
                            body ++ "|" ++ (Maybe.map String.fromInt parent |> Maybe.withDefault "")

                        ( key, withKey ) =
                            case model.commentKey of
                                Just ( same, existing ) ->
                                    if same == signature then
                                        ( existing, model )

                                    else
                                        nextKey ctx model

                                Nothing ->
                                    nextKey ctx model
                    in
                    ( { withKey | commentKey = Just ( signature, key ), commentBusy = True, commentProblem = Nothing }
                    , Api.Issues.postComment detail.issue.id key body parent (CommentPosted model.generation submission)
                    , []
                    )

        CommentPosted generation submission (Ok comment) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                let
                    appended =
                        { model
                            | thread = Thread.acknowledge submission model.thread
                            , commentKey = Nothing
                            , commentProblem = Nothing
                            , commentBusy = False
                            , comments =
                                Remote.map
                                    (\page ->
                                        if List.length page.items >= page.total then
                                            { page | items = page.items ++ [ comment ], total = page.total + 1 }

                                        else
                                            { page | total = page.total + 1 }
                                    )
                                    model.comments
                        }
                            |> bumpCount 1
                in
                -- The button that had the focus is disabled now: the next comment starts in the empty box.
                loadActivity appended |> (\( m, cmd ) -> ( m, Cmd.batch [ cmd, focusId composerId ], [] ))

        CommentPosted _ _ (Err failure) ->
            ( { model | commentBusy = False, commentProblem = Just (Dict.get "body" failure.fields |> Maybe.withDefault (Copy.Failure.message (Settings.locale ctx.settings) failure)) }
            , focusId composerId
            , endedBy failure
            )

        StartEdit id ->
            case Remote.toMaybe model.comments |> Maybe.andThen (\page -> List.filter (\c -> c.id == id) page.items |> List.head) of
                Just c ->
                    ( { model | editing = Just { id = id, version = c.version, text = c.body, busy = False, problem = Nothing } }
                    , focusId "edit-comment-text"
                    , []
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        EditInput text ->
            ( { model | editing = Maybe.map (\e -> { e | text = text, problem = Nothing }) model.editing }, Cmd.none, [] )

        CancelEdit ->
            ( { model | editing = Nothing }
            , model.editing |> Maybe.map (\e -> focusId (Thread.commentId ids e.id model.thread)) |> Maybe.withDefault Cmd.none
            , []
            )

        SaveEdit id version text ->
            let
                ( key, keyed ) =
                    nextKey ctx model
            in
            ( { keyed | editing = Maybe.map (\e -> { e | busy = True, problem = Nothing }) model.editing }
            , Api.Issues.editComment id version text key (EditSaved model.generation id)
            , []
            )

        EditSaved generation id (Ok comment) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                ( replaceComment comment { model | editing = Nothing }, focusId (Thread.commentId ids id model.thread), [] )

        EditSaved generation _ (Err failure) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                ( { model | editing = Maybe.map (\e -> { e | busy = False, problem = Just (Dict.get "body" failure.fields |> Maybe.withDefault (Copy.Failure.message (Settings.locale ctx.settings) failure)) }) model.editing }
                , focusId "edit-comment-text"
                , endedBy failure
                )

        AskRemove id ->
            case Remote.toMaybe model.comments |> Maybe.andThen (\page -> List.filter (\c -> c.id == id) page.items |> List.head) of
                Just c ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.open (Thread.commentId ids id model.thread) (ConfirmDialog.clearFailure model.removeDialog)
                    in
                    ( { model | removing = Just { id = id, version = c.version }, removeDialog = dialog }, Cmd.map RemoveDialogMsg cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        RemoveDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.removeDialog
            in
            ( { model | removeDialog = dialog }, Cmd.map RemoveDialogMsg cmd, [] )

        ConfirmRemove ->
            case model.removing of
                Just r ->
                    let
                        ( key, keyed ) =
                            nextKey ctx model
                    in
                    ( { keyed | removeDialog = ConfirmDialog.setBusy model.removeDialog }
                    , Api.Issues.deleteComment r.id r.version key (Removed model.generation)
                    , []
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        Removed generation (Ok comment) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.removeDialog
                in
                ( replaceComment comment { model | removeDialog = dialog, removing = Nothing } |> bumpCount -1
                , Cmd.map RemoveDialogMsg cmd
                , []
                )

        Removed generation (Err failure) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                ( { model | removeDialog = ConfirmDialog.setFailed (Api.toProblem failure) model.removeDialog }, Cmd.none, endedBy failure )

        _ ->
            ( model, Cmd.none, [] )


toThread : Comment -> Thread.Comment Int
toThread c =
    let
        base =
            Thread.comment { id = c.id, author = c.authorName, body = c.bodyLinked, at = c.createdAt }

        replied =
            case c.parentId of
                Just parent ->
                    Thread.replyTo parent base

                Nothing ->
                    base

        edited =
            case c.editedAt of
                Just at ->
                    Thread.edited at replied

                Nothing ->
                    replied
    in
    if c.removed then
        Thread.removed edited

    else
        edited


view : Context -> Model -> IssueDetail -> Html Msg
view ctx model detail =
    let
        l =
            Settings.locale ctx.settings

        loaded =
            Remote.toMaybe model.comments |> Maybe.map .items |> Maybe.withDefault []

        total =
            Remote.toMaybe model.comments |> Maybe.map .total |> Maybe.withDefault 0

        mayComment =
            ctx.can "issue.comment" && not detail.archived

        actionsFor id =
            case List.filter (\c -> c.id == id) loaded |> List.head of
                Just c ->
                    if c.removed then
                        []

                    else
                        (if c.authorId == ctx.me && mayComment then
                            [ Button.view
                                [ Button.id ("comment-edit-" ++ String.fromInt id)
                                , Button.small
                                , Button.onClick (StartEdit id)
                                , Button.settings ctx.settings
                                ]
                                (D.editComment l)
                            ]

                         else
                            []
                        )
                            ++ (if not detail.archived && (c.authorId == ctx.me || ctx.can "audit.read") then
                                    [ Button.view
                                        [ Button.id ("comment-delete-" ++ String.fromInt id)
                                        , Button.small
                                        , Button.onClick (AskRemove id)
                                        , Button.settings ctx.settings
                                        ]
                                        (D.deleteComment l)
                                    ]

                                else
                                    []
                               )

                Nothing ->
                    []

        editing =
            model.editing
                |> Maybe.map
                    (\e ->
                        { id = e.id
                        , editor =
                            TextArea.view
                                [ TextArea.id "edit-comment-text"
                                , TextArea.label (D.editCommentLabel l)
                                , TextArea.labelHidden
                                , TextArea.value e.text
                                , TextArea.onInput EditInput
                                , TextArea.rows 4
                                , TextArea.settings ctx.settings
                                ]
                        , onSave = SaveEdit e.id e.version e.text
                        , onCancel = CancelEdit
                        , saving = e.busy
                        , error = e.problem
                        }
                    )
    in
    Card.view [ Card.title (Copy.comments l ++ " (" ++ String.fromInt detail.commentCount ++ ")") ]
        [ Thread.view ThreadMsg
            ([ Thread.settings ctx.settings
             , Thread.maxLength 10000
             , Thread.sending model.commentBusy
             , Thread.errorMaybe model.commentProblem
             , Thread.actions actionsFor
             , Thread.editing editing
             , Thread.onRetry Refresh
             ]
                ++ (if mayComment then
                        [ Thread.onSubmit PostComment ]

                    else
                        []
                   )
                ++ (if List.length loaded < total then
                        [ Thread.onLoadMore MoreComments ]

                    else
                        []
                   )
            )
            { label = D.commentsLabel l
            , ids = ids
            , comments = Remote.map (.items >> List.map toThread) model.comments
            }
            model.thread
        ]


{-| The confirmation of a comment's deletion, an overlay of the page.
-}
removeOverlay : Context -> Model -> Overlay Msg
removeOverlay ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    ConfirmDialog.view RemoveDialogMsg
        [ ConfirmDialog.message (D.deleteConsequence l)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.confirmLabel (D.deleteComment l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.onConfirm ConfirmRemove
        , ConfirmDialog.settings ctx.settings
        ]
        model.removeDialog
        (D.deleteQuestion l)
