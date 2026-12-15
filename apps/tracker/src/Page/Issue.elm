module Page.Issue exposing
    ( Model
    , Msg
    , init
    , update
    , view
    )

{-| One issue: its fields, a status control, children of an epic, comments and history.
-}

import Api exposing (Activity, Comment, Failure, IssueDetail, Page)
import Api.Issues
import Context exposing (Context, Out(..))
import Copy
import Dict
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Markdown as Markdown
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextArea as TextArea
import Ui


type alias Model =
    { issueKey : String
    , generation : Int
    , sequence : Int
    , detail : Remote IssueDetail
    , comments : Remote (Page Comment)
    , activity : Remote (Page Activity)
    , commentDraft : String
    , commentKey : Maybe String
    , commentProblem : Maybe String
    , commentBusy : Bool
    , statusSelect : Select.State String
    , statusProblem : Maybe String
    }


type Msg
    = Refresh
    | DetailReply Int (Result Failure IssueDetail)
    | CommentsReply Int (Result Failure (Page Comment))
    | ActivityReply Int (Result Failure (Page Activity))
    | CommentInput String
    | SubmitComment
    | CommentReply Int (Result Failure Comment)
    | StatusMsg (Select.Msg String)
    | StatusReply Int (Result Failure IssueDetail)


init : Context -> String -> ( Model, Cmd Msg )
init _ issueKey =
    ( { issueKey = issueKey
      , generation = 1
      , sequence = 0
      , detail = Remote.Loading
      , comments = Remote.NotAsked
      , activity = Remote.NotAsked
      , commentDraft = ""
      , commentKey = Nothing
      , commentProblem = Nothing
      , commentBusy = False
      , statusSelect = Select.init "issue-status"
      , statusProblem = Nothing
      }
    , Api.Issues.detailByKey issueKey (DetailReply 1)
    )


reload : Model -> ( Model, Cmd Msg )
reload model =
    let
        generation =
            model.generation + 1
    in
    ( { model
        | generation = generation
        , detail = Remote.refresh model.detail
        , comments = Remote.NotAsked
        , activity = Remote.NotAsked
        , statusProblem = Nothing
        , commentProblem = Nothing
      }
    , Api.Issues.detailByKey model.issueKey (DetailReply generation)
    )


loadDiscussion : Int -> Model -> ( Model, Cmd Msg )
loadDiscussion issueId model =
    ( { model | comments = Remote.refresh model.comments, activity = Remote.refresh model.activity }
    , Cmd.batch
        [ Api.get (Api.Issues.commentsPath issueId) Api.commentPageDecoder (CommentsReply model.generation)
        , Api.get (Api.Issues.activityPath issueId) Api.activityPageDecoder (ActivityReply model.generation)
        ]
    )


nextKey : Context -> Model -> ( String, Model )
nextKey ctx model =
    ( ctx.keySeed ++ "i" ++ String.fromInt model.sequence, { model | sequence = model.sequence + 1 } )


problem : Result Failure a -> Result Remote.Problem a
problem =
    Result.mapError Api.toProblem


endedBy : Failure -> List Out
endedBy failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Refresh ->
            withNone (reload model)

        DetailReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        loadDiscussion detail.issue.id
                            { model
                                | detail = Remote.settle model.detail (Ok detail)
                                , statusSelect = Select.setValue (Just detail.issue.status) model.statusSelect
                            }
                            |> withNone

                    Err failure ->
                        ( { model | detail = Remote.settle model.detail (problem result) }, Cmd.none, endedBy failure )

        CommentsReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                ( { model | comments = Remote.settle model.comments (problem result) }, Cmd.none, [] )

        ActivityReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                ( { model | activity = Remote.settle model.activity (problem result) }, Cmd.none, [] )

        CommentInput value ->
            -- A changed text is another comment, so it gets another Idempotency-Key.
            ( { model | commentDraft = value, commentKey = Nothing, commentProblem = Nothing }, Cmd.none, [] )

        SubmitComment ->
            case Remote.toMaybe model.detail of
                Nothing ->
                    ( model, Cmd.none, [] )

                Just detail ->
                    let
                        ( key, withKey ) =
                            case model.commentKey of
                                Just existing ->
                                    ( existing, model )

                                Nothing ->
                                    nextKey ctx model
                    in
                    ( { withKey | commentKey = Just key, commentBusy = True, commentProblem = Nothing }
                    , Api.Issues.postComment detail.issue.id key model.commentDraft (CommentReply model.generation)
                    , []
                    )

        CommentReply generation (Ok _) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                case Remote.toMaybe model.detail of
                    Just detail ->
                        loadDiscussion detail.issue.id { model | commentDraft = "", commentKey = Nothing, commentProblem = Nothing, commentBusy = False }
                            |> withNone

                    Nothing ->
                        ( model, Cmd.none, [] )

        CommentReply _ (Err failure) ->
            ( { model | commentBusy = False, commentProblem = Just (Dict.get "body" failure.fields |> Maybe.withDefault failure.message) }
            , Cmd.none
            , endedBy failure
            )

        StatusMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.statusSelect

                moved =
                    { model | statusSelect = select }
            in
            case ( Select.value select, Select.value model.statusSelect, Remote.toMaybe model.detail ) of
                ( Just status, previous, Just detail ) ->
                    if Just status /= previous && status /= detail.issue.status then
                        let
                            ( key, withKey ) =
                                nextKey ctx moved
                        in
                        ( { withKey | statusProblem = Nothing }
                        , Cmd.batch [ Cmd.map StatusMsg cmd, Api.Issues.putStatus detail status key (StatusReply model.generation) ]
                        , []
                        )

                    else
                        ( moved, Cmd.map StatusMsg cmd, [] )

                _ ->
                    ( moved, Cmd.map StatusMsg cmd, [] )

        StatusReply generation (Ok detail) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                loadDiscussion detail.issue.id { model | detail = Remote.settle model.detail (Ok detail) }
                    |> withNone

        StatusReply _ (Err failure) ->
            let
                reset =
                    case Remote.toMaybe model.detail of
                        Just detail ->
                            Select.setValue (Just detail.issue.status) model.statusSelect

                        Nothing ->
                            model.statusSelect

                failed =
                    { model | statusSelect = reset, statusProblem = Just (Dict.get "status" failure.fields |> Maybe.withDefault failure.message) }
            in
            ( failed
            , if failure.status == 409 then
                Api.Issues.detailByKey model.issueKey (DetailReply model.generation)

              else
                Cmd.none
            , endedBy failure
            )


withNone : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
withNone ( model, cmd ) =
    ( model, cmd, [] )


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        subtitle =
            Remote.toMaybe model.detail |> Maybe.map (.issue >> .title) |> Maybe.withDefault ""
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view
            [ PageHeader.title model.issueKey
            , PageHeader.subtitle subtitle
            , PageHeader.backLink { href = "/issues", label = Copy.backlog l }
            , PageHeader.actions
                (if ctx.can "issue.edit" then
                    [ Button.view [ Button.id "edit-issue", Button.href (Link.internal ("/issues/" ++ model.issueKey ++ "/edit")), Button.settings ctx.settings ] (Copy.edit l) ]

                 else
                    []
                )
            ]
            :: RemoteView.view [ RemoteView.id "issue-detail", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ] model.detail (detailBody ctx model)
        )


detailBody : Context -> Model -> IssueDetail -> List (Html Msg)
detailBody ctx model detail =
    let
        l =
            Settings.locale ctx.settings

        issue =
            detail.issue
    in
    [ Layout.grid [ Layout.columns 2, Layout.gap 4, Layout.minColumn 420 ]
        [ Card.view [ Card.title (Copy.description l) ]
            [ if detail.description == "" then
                Text.muted "-"

              else
                Markdown.view [ Markdown.headingOffset 2, Markdown.settings ctx.settings ] detail.description
            ]
        , Card.view [ Card.title "Details" ]
            [ Layout.stack [ Layout.gap 4 ]
                [ Select.view StatusMsg
                    [ Select.label (Copy.status l)
                    , Select.options (List.map (\s -> Select.option s.key s.name) detail.workflow)
                    , Select.errorMaybe model.statusProblem
                    , Select.settings ctx.settings
                    ]
                    model.statusSelect
                , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                    [ DescriptionList.text "Type" (Copy.issueType l issue.issueType)
                    , DescriptionList.html (Copy.priority l) (Badge.status (Ui.priorityTone issue.priority) (Copy.priorityName l issue.priority))
                    , DescriptionList.text (Copy.estimate l) (String.fromInt issue.estimate)
                    , DescriptionList.text (Copy.assignee l) (Ui.assigneeText l issue.assigneeName)
                    , DescriptionList.text (Copy.reporter l) detail.reporterName
                    , DescriptionList.maybe (Copy.sprint l) (Ui.nonEmpty issue.sprintName)
                    , DescriptionList.maybe (Copy.parent l) (Ui.nonEmpty issue.parentKey)
                    , DescriptionList.maybe (Copy.dueDate l) (Ui.nonEmpty issue.dueDate)
                    , DescriptionList.maybe (Copy.labelsLabel l) (Ui.nonEmpty (String.join ", " issue.labels))
                    , DescriptionList.text (Copy.updated l) (Ui.timeText ctx.settings issue.updatedAt)
                    ]
                ]
            ]
        ]
    , if issue.issueType == "epic" then
        Card.view [ Card.title (Copy.children l) ]
            [ if List.isEmpty detail.children then
                Text.muted (Copy.noChildren l)

              else
                Layout.stack [ Layout.gap 2 ]
                    (List.map
                        (\child ->
                            Layout.row [ Layout.gap 3, Layout.alignCenter ]
                                [ Link.view [ Link.settings ctx.settings ] (Link.internal ("/issues/" ++ child.key)) child.key
                                , Text.text child.title
                                , Ui.statusBadge child
                                ]
                        )
                        detail.children
                    )
            ]

      else
        Html.text ""
    , Card.view [ Card.title (Copy.comments l ++ " (" ++ String.fromInt detail.commentCount ++ ")") ]
        [ Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "issue-comments", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ]
                model.comments
                (\page ->
                    if List.isEmpty page.items then
                        [ Text.muted (Copy.noComments l) ]

                    else
                        List.map (commentView ctx.settings) page.items
                )
                ++ [ TextArea.view
                        [ TextArea.id "comment-body"
                        , TextArea.label (Copy.comment l)
                        , TextArea.placeholder (Copy.commentPlaceholder l)
                        , TextArea.hint (Copy.commentMarkdown l)
                        , TextArea.value model.commentDraft
                        , TextArea.onInput CommentInput
                        , TextArea.onCtrlEnter SubmitComment
                        , TextArea.errorMaybe model.commentProblem
                        , TextArea.rows 3
                        , TextArea.settings ctx.settings
                        ]
                   , Layout.row [] [ Button.view [ Button.primary, Button.onClick SubmitComment, Button.disabled (String.trim model.commentDraft == ""), Button.loading model.commentBusy, Button.settings ctx.settings ] (Copy.saveComment l) ]
                   ]
            )
        ]
    , Card.view [ Card.title (Copy.history l) ]
        (RemoteView.view [ RemoteView.id "issue-history", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ]
            model.activity
            (\page ->
                if List.isEmpty page.items then
                    [ Text.muted (Copy.noActivity l) ]

                else
                    [ Layout.stack [ Layout.gap 2 ] (List.map (activityView ctx.settings) page.items) ]
            )
        )
    ]


commentView : Settings -> Comment -> Html Msg
commentView settings c =
    Layout.stack [ Layout.gap 1 ]
        [ Layout.row [ Layout.gap 2, Layout.alignBaseline ]
            [ Text.strong c.authorName
            , Text.caption (Ui.timeText settings c.createdAt)
            ]
        , Markdown.view [ Markdown.headingOffset 3, Markdown.settings settings ] c.body
        ]


activityView : Settings -> Activity -> Html Msg
activityView settings a =
    Layout.row [ Layout.gap 3, Layout.alignBaseline ]
        [ Text.caption (Ui.timeText settings a.at)
        , Text.text (Copy.activityLine (Settings.locale settings) { actor = a.actorName, kind = a.kind, field = a.field, old = a.oldValue, new = a.newValue })
        ]
