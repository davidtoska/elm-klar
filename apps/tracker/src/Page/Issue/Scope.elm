module Page.Issue.Scope exposing (load, update)

{-| The sprint, epic (parent) and labels of an issue: their option lists come from the issue's
project (`/api/sprints?project=KEY`, the project detail, the project's epics), and each choice
saves at once through the same PATCH as the other fields.
-}

import Api exposing (IssueDetail)
import Context exposing (Context)
import Dict
import Json.Encode as E
import Klar.MultiSelect as MultiSelect
import Page.Issue.Send exposing (addCmd, selectStep, send, withDetail)
import Page.Issue.Types exposing (Model, Msg(..))


{-| Ask for the project's sprints, epics and labels, once per project.
-}
load : IssueDetail -> Model -> ( Model, Cmd Msg )
load d model =
    let
        project =
            d.issue.projectId

        key =
            d.issue.projectKey
    in
    if model.scopeFor == Just project then
        ( model, Cmd.none )

    else
        ( { model | scopeFor = Just project, sprints = [], epics = [], projectLabels = [] }
        , Cmd.batch
            [ Api.get ("sprints?project=" ++ key ++ "&pageSize=100") Api.sprintPageDecoder (SprintsReply project)
            , Api.get ("issues?project=" ++ key ++ "&type=epic&pageSize=100") Api.issuePageDecoder (EpicsReply project)
            , Api.get ("projects/" ++ String.fromInt project) Api.projectDetailDecoder (LabelsReply project)
            ]
        )


optionalId : Maybe Int -> E.Value
optionalId chosen =
    Maybe.map E.int chosen |> Maybe.withDefault E.null


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        SprintMsg inner ->
            withDetail model
                (\d ->
                    selectStep SprintMsg
                        inner
                        model.sprint
                        (\s -> { model | sprint = s })
                        (\chosen ->
                            if chosen == d.issue.sprintId then
                                Nothing

                            else
                                Just
                                    { field = "sprintId"
                                    , value = optionalId chosen
                                    , text = chosen |> Maybe.andThen (\id -> List.filter (\s -> s.id == id) model.sprints |> List.head) |> Maybe.map .name |> Maybe.withDefault ""
                                    }
                        )
                        ctx
                        model
                )

        ParentMsg inner ->
            withDetail model
                (\d ->
                    selectStep ParentMsg
                        inner
                        model.parent
                        (\s -> { model | parent = s })
                        (\chosen ->
                            if chosen == d.issue.parentId then
                                Nothing

                            else
                                Just
                                    { field = "parentId"
                                    , value = optionalId chosen
                                    , text = chosen |> Maybe.andThen (\id -> List.filter (\e -> e.id == id) model.epics |> List.head) |> Maybe.map .key |> Maybe.withDefault ""
                                    }
                        )
                        ctx
                        model
                )

        LabelsMsg inner ->
            withDetail model
                (\d ->
                    let
                        ( next, cmd ) =
                            MultiSelect.update inner model.labels

                        moved =
                            { model | labels = next }

                        chosen =
                            MultiSelect.values next
                    in
                    if List.sort chosen /= List.sort d.issue.labels && not (Dict.member "labels" model.saves) then
                        send ctx { field = "labels", value = E.list E.string chosen, text = String.join ", " chosen } moved
                            |> addCmd (Cmd.map LabelsMsg cmd)

                    else
                        ( moved, Cmd.map LabelsMsg cmd )
                )

        SprintsReply project (Ok page) ->
            if model.scopeFor == Just project then
                ( { model | sprints = page.items }, Cmd.none )

            else
                ( model, Cmd.none )

        EpicsReply project (Ok page) ->
            if model.scopeFor == Just project then
                ( { model | epics = page.items }, Cmd.none )

            else
                ( model, Cmd.none )

        LabelsReply project (Ok detail) ->
            if model.scopeFor == Just project then
                ( { model | projectLabels = detail.labels }, Cmd.none )

            else
                ( model, Cmd.none )

        -- A failed list leaves the control with the current value only; the page itself is not blocked.
        _ ->
            ( model, Cmd.none )
