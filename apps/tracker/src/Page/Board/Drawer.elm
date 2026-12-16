module Page.Board.Drawer exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , isOpen
    , open
    , overlay
    , resized
    , update
    )

{-| The issue drawer of the board: side fields, the description in a `ShowMore` cut at 6 lines and the
last three comments each in a `ShowMore` cut at 4 lines (plan screen 13). The drawer is narrow and
one long text would push the rest out of sight; "Open issue" leads to the full page.
-}

import Api exposing (Comment, Failure, IssueDetail)
import Context exposing (Context)
import Copy
import Copy.Board as T
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.Layout as Layout
import Klar.Markdown as Markdown
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.ShowMore as ShowMore
import Klar.Spinner as Spinner
import Klar.Text as KText
import Klar.Theme as Theme
import Ui


type Event
    = Expired
    | OpenIssue String


type alias Model =
    { drawer : Drawer.State
    , issueId : Maybe Int
    , generation : Int
    , detail : Remote IssueDetail
    , comments : Remote (List Comment)
    , description : ShowMore.State
    , commentStates : Dict Int ShowMore.State
    }


type Msg
    = DrawerMsg Drawer.Msg
    | DetailReply Int (Result Failure IssueDetail)
    | CommentsReply Int (Result Failure (Api.Page Comment))
    | DescriptionMsg ShowMore.Msg
    | CommentMsg Int ShowMore.Msg
    | OpenFull String


init : Model
init =
    { drawer = Drawer.init "board-drawer"
    , issueId = Nothing
    , generation = 0
    , detail = Remote.NotAsked
    , comments = Remote.NotAsked
    , description = ShowMore.init "board-drawer-description"
    , commentStates = Dict.empty
    }


isOpen : Model -> Bool
isOpen model =
    Drawer.isOpen model.drawer


{-| Open the drawer on a card: load the issue and its newest comments.
-}
open : Int -> Model -> ( Model, Cmd Msg )
open id model =
    let
        generation =
            model.generation + 1

        -- klar-lint: verified a card has no opener element of its own; focus returns to the board's card button through Kanban
        ( drawer, cmd ) =
            Drawer.open "" model.drawer
    in
    ( { model
        | drawer = drawer
        , issueId = Just id
        , generation = generation
        , detail = Remote.Loading
        , comments = Remote.Loading
        , description = ShowMore.init "board-drawer-description"
        , commentStates = Dict.empty
      }
    , Cmd.batch
        [ Cmd.map DrawerMsg cmd
        , Api.get ("issues/" ++ String.fromInt id) Api.issueDetailDecoder (DetailReply generation)
        , Api.get (commentsPath id 1) Api.commentPageDecoder (CommentsReply generation)
        ]
    )


commentsPath : Int -> Int -> String
commentsPath id page =
    "issues/" ++ String.fromInt id ++ "/comments?pageSize=100&page=" ++ String.fromInt page


{-| The window changed size: the text may wrap to more or fewer lines.
-}
resized : Model -> Cmd Msg
resized model =
    if isOpen model then
        Cmd.batch
            (Cmd.map DescriptionMsg (ShowMore.measure model.description)
                :: List.map (\( id, state ) -> Cmd.map (CommentMsg id) (ShowMore.measure state)) (Dict.toList model.commentStates)
            )

    else
        Cmd.none


lastThree : List a -> List a
lastThree items =
    List.drop (List.length items - 3) items


expiredOf : Result Failure a -> Maybe Event
expiredOf result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just Expired

            else
                Nothing

        Ok _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update msg model =
    case msg of
        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, Nothing )

        OpenFull key ->
            ( model, Cmd.none, Just (OpenIssue key) )

        DetailReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                ( { model | detail = Remote.settle model.detail (Result.mapError Api.failureProblem result) }
                , Cmd.map DescriptionMsg (ShowMore.measure model.description)
                , expiredOf result
                )

        CommentsReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok page ->
                        if page.total > page.page * page.pageSize then
                            ( model
                            , Api.get (commentsPath (Maybe.withDefault 0 model.issueId) ((page.total + page.pageSize - 1) // page.pageSize)) Api.commentPageDecoder (CommentsReply generation)
                            , Nothing
                            )

                        else
                            let
                                shown =
                                    lastThree page.items

                                states =
                                    shown
                                        |> List.map (\c -> ( c.id, ShowMore.init ("board-drawer-comment-" ++ String.fromInt c.id) ))
                                        |> Dict.fromList
                            in
                            ( { model | comments = Remote.settle model.comments (Ok shown), commentStates = states }
                            , Cmd.batch (List.map (\( id, state ) -> Cmd.map (CommentMsg id) (ShowMore.measure state)) (Dict.toList states))
                            , Nothing
                            )

                    Err _ ->
                        ( { model | comments = Remote.settle model.comments (Result.mapError Api.failureProblem result |> Result.map (always [])) }
                        , Cmd.none
                        , expiredOf result
                        )

        DescriptionMsg inner ->
            let
                ( state, cmd ) =
                    ShowMore.update inner model.description
            in
            ( { model | description = state }, Cmd.map DescriptionMsg cmd, Nothing )

        CommentMsg id inner ->
            case Dict.get id model.commentStates of
                Just current ->
                    let
                        ( state, cmd ) =
                            ShowMore.update inner current
                    in
                    ( { model | commentStates = Dict.insert id state model.commentStates }, Cmd.map (CommentMsg id) cmd, Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )


fields : Context -> IssueDetail -> Html Msg
fields ctx detail =
    let
        l =
            Settings.locale ctx.settings

        issue =
            detail.issue
    in
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
        [ DescriptionList.text (T.fieldStatus l) issue.statusName
        , DescriptionList.text (T.fieldAssignee l)
            (if issue.assigneeName == "" then
                Copy.unassigned l

             else
                issue.assigneeName
            )
        , DescriptionList.text (T.fieldPriority l) (Copy.priorityName l issue.priority)
        , DescriptionList.text (T.fieldType l) (Copy.issueType l issue.issueType)
        , DescriptionList.text (T.fieldEstimate l) (String.fromInt issue.estimate)
        , DescriptionList.maybe (T.fieldSprint l) (Ui.nonEmpty issue.sprintName)
        , DescriptionList.maybe (T.fieldDue l) (Ui.nonEmpty issue.dueDate)
        ]


comment : Context -> Model -> Comment -> Html Msg
comment ctx model c =
    let
        state =
            Dict.get c.id model.commentStates |> Maybe.withDefault (ShowMore.init ("board-drawer-comment-" ++ String.fromInt c.id))
    in
    Layout.stack [ Layout.gap 1 ]
        [ KText.caption (c.authorName ++ " · " ++ Ui.timeText ctx.settings c.createdAt)
        , ShowMore.view (CommentMsg c.id)
            [ ShowMore.lines 4, ShowMore.settings ctx.settings ]
            state
            [ Markdown.view [ Markdown.headingOffset 3, Markdown.settings ctx.settings ] c.bodyLinked ]
        ]


body : Context -> Model -> List (Html Msg)
body ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    case Remote.toMaybe model.detail of
        Just detail ->
            [ Layout.stack [ Layout.gap 4 ]
                [ KText.strong detail.issue.title
                , fields ctx detail
                , Layout.stack [ Layout.gap 1 ]
                    [ KText.subheading (T.descriptionHeading l)
                    , if String.trim detail.descriptionLinked == "" then
                        KText.caption (T.noDescription l)

                      else
                        ShowMore.view DescriptionMsg
                            [ ShowMore.lines 6, ShowMore.settings ctx.settings ]
                            model.description
                            [ Markdown.view [ Markdown.headingOffset 3, Markdown.settings ctx.settings ] detail.descriptionLinked ]
                    ]
                , Layout.stack [ Layout.gap 2 ]
                    (KText.subheading (T.commentsHeading l)
                        :: (case Remote.toMaybe model.comments of
                                Just [] ->
                                    [ KText.caption (T.noComments l) ]

                                Just comments ->
                                    List.map (comment ctx model) comments

                                Nothing ->
                                    [ Spinner.view [ Spinner.label (Copy.loading l) ] ]
                           )
                    )
                ]
            ]

        Nothing ->
            if Remote.isFailed model.detail then
                [ Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] (T.drawerFailed l) ]

            else
                [ Spinner.view [ Spinner.label (Copy.loading l) ] ]


overlay : Context -> Model -> Overlay Msg
overlay ctx model =
    let
        l =
            Settings.locale ctx.settings

        key =
            Remote.toMaybe model.detail |> Maybe.map (.issue >> .key) |> Maybe.withDefault ""
    in
    Drawer.view DrawerMsg
        [ Drawer.settings ctx.settings
        , Drawer.right
        , Drawer.footer
            (if key == "" then
                []

             else
                [ Button.view [ Button.id "board-drawer-open", Button.primary, Button.onClick (OpenFull key), Button.settings ctx.settings ] (T.openFullIssue l) ]
            )
        ]
        model.drawer
        (if key == "" then
            "…"

         else
            T.drawerTitle l key
        )
        (body ctx model)
