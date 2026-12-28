module Page.Issue.Discuss exposing (composerId, removeOverlay, update, view)

{-| The comments of an issue on `Klar.CommentThread`: replies, edit and delete of one's own
comments, loading more pages. The draft stays in the thread, and posting it again unchanged after a
lost answer is the same write.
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
import Klar.Api as KlarApi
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
import Page.Issue.Send exposing (answered, loadActivity)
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

                    Err problem ->
                        ( { model | commentsMore = False, comments = Remote.settle model.comments (Err problem) }, Cmd.none, endedBy problem )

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

                        ( posting, cmd ) =
                            { model | commentBusy = True, commentProblem = Nothing }
                                |> Api.Issues.postComment detail.issue.id body (Thread.submissionParent submission) (CommentPosted model.generation submission)
                    in
                    ( posting, cmd, [] )

        CommentPosted generation submission reply ->
            answered reply model (posted generation submission) (notPosted ctx)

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
                ( saving, cmd ) =
                    { model | editing = Maybe.map (\e -> { e | busy = True, problem = Nothing }) model.editing }
                        |> Api.Issues.editComment id version text (EditSaved model.generation id)
            in
            ( saving, cmd, [] )

        EditSaved generation id reply ->
            answered reply model (edited generation id) (notEdited ctx generation)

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
                        ( removing, cmd ) =
                            { model | removeDialog = ConfirmDialog.setBusy model.removeDialog }
                                |> Api.Issues.deleteComment r.id r.version (Removed model.generation)
                    in
                    ( removing, cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Removed generation reply ->
            answered reply model (removed generation) (notRemoved generation)

        _ ->
            ( model, Cmd.none, [] )


posted : Int -> Thread.Submission Int -> Comment -> Model -> ( Model, Cmd Msg, List Out )
posted generation submission comment model =
    if generation /= model.generation then
        -- The page was read again meanwhile. The comment is there, so its text leaves the box: posted
        -- once more it would be a second comment.
        ( { model | thread = Thread.acknowledge submission model.thread }, Cmd.none, [] )

    else
        let
            appended =
                { model
                    | thread = Thread.acknowledge submission model.thread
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


notPosted : Context -> Remote.Problem -> Model -> ( Model, Cmd Msg, List Out )
notPosted ctx problem model =
    ( { model | commentBusy = False, commentProblem = Just (bodyProblem ctx problem) }
    , focusId composerId
    , endedBy problem
    )


{-| What is wrong with the text of a comment, or why it was not saved.
-}
bodyProblem : Context -> Remote.Problem -> String
bodyProblem ctx problem =
    Dict.get "body" (KlarApi.fields problem) |> Maybe.withDefault (Copy.Failure.message (Settings.locale ctx.settings) problem)


edited : Int -> Int -> Comment -> Model -> ( Model, Cmd Msg, List Out )
edited generation id comment model =
    if generation /= model.generation then
        ( model, Cmd.none, [] )

    else
        ( replaceComment comment { model | editing = Nothing }, focusId (Thread.commentId ids id model.thread), [] )


notEdited : Context -> Int -> Remote.Problem -> Model -> ( Model, Cmd Msg, List Out )
notEdited ctx generation problem model =
    if generation /= model.generation then
        ( model, Cmd.none, [] )

    else
        ( { model | editing = Maybe.map (\e -> { e | busy = False, problem = Just (bodyProblem ctx problem) }) model.editing }
        , focusId "edit-comment-text"
        , endedBy problem
        )


removed : Int -> Comment -> Model -> ( Model, Cmd Msg, List Out )
removed generation comment model =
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


notRemoved : Int -> Remote.Problem -> Model -> ( Model, Cmd Msg, List Out )
notRemoved generation problem model =
    if generation /= model.generation then
        ( model, Cmd.none, [] )

    else
        ( { model | removeDialog = ConfirmDialog.setFailed problem model.removeDialog }, Cmd.none, endedBy problem )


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

        dated =
            case c.editedAt of
                Just at ->
                    Thread.edited at replied

                Nothing ->
                    replied
    in
    if c.removed then
        Thread.removed dated

    else
        dated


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
