module Page.IssueFields exposing (Data, choice, fieldsFor, hasScoped, pills, singleProject, withoutScoped)

{-| The fields of the filter bar of the issue list: the ones that need no project, and the status,
sprint and label of the one project the rule names, once its data is here.
-}

import Api exposing (Issue, Project, ProjectDetail, Sprint, User)
import Api.Issues
import Api.Releases exposing (Release)
import Context exposing (Context)
import Copy
import Copy.Issues as Text
import Copy.Releases as CopyReleases
import Dict exposing (Dict)
import Klar.Rule as Rule exposing (Operator(..))
import Klar.Settings as Settings


{-| What the fields are made of: the lists the page has loaded, the fields to leave out and the rule now.
-}
type alias Data =
    { projects : List Project
    , users : List User
    , details : Dict String ProjectDetail
    , sprints : Dict String (List Sprint)
    , releases : Dict String (List Release)
    , hidden : List String
    , rule : Rule.Rule
    }


choice : String -> String -> Rule.Choice
choice value label =
    { value = value, label = label }


choiceField : String -> String -> List Rule.Choice -> List Operator -> Rule.Field Issue
choiceField id label choices operators =
    Rule.bareField id label (Rule.choiceKind choices)
        |> Rule.withOperators operators


multi : List Operator
multi =
    [ Is, IsAnyOf, IsNot, IsNoneOf ]


{-| The fields that need no project, and those of the one project the rule names (status,
sprint, label), once its data is here.
-}
fieldsFor : Context -> Data -> List (Rule.Field Issue)
fieldsFor ctx data =
    let
        l =
            Settings.locale ctx.settings

        base =
            [ choiceField "project" (Copy.project l) (List.map (\p -> choice p.key (p.key ++ " · " ++ p.name)) data.projects) [ Is, IsAnyOf ]
            , choiceField "type" "Type" (List.map (\t -> choice t (Copy.issueType l t)) [ "epic", "story", "task", "bug" ]) multi
            , choiceField "priority" (Copy.priority l) (List.map (\p -> choice p (Copy.priorityName l p)) [ "urgent", "high", "medium", "low" ]) multi
            , choiceField "assignee"
                (Text.assigned l)
                (choice "me" (Text.me l) :: List.map (\u -> choice (String.fromInt u.id) u.name) data.users)
                (multi ++ [ IsEmpty ])
            , choiceField "category" (Text.category l) (List.map (\c -> choice c (Text.categoryName l c)) [ "todo", "doing", "done" ] ++ [ choice "open" (Text.pillOpen l) ]) [ Is ]
            , Rule.bareField "due" (Text.dueDate l) Rule.dateKind
                |> Rule.withOperators [ OnOrAfter, OnOrBefore, Between, InLastDays, InNextDays ]
            , Rule.bareField "blocked" (Text.blocked l) Rule.booleanKind |> Rule.withOperators [ IsTrue, IsFalse ]
            , Rule.bareField "overdue" (Text.overdue l) Rule.booleanKind |> Rule.withOperators [ IsTrue, IsFalse ]
            , Rule.bareField "triaged" (Text.triaged l) Rule.booleanKind |> Rule.withOperators [ IsTrue, IsFalse ]
            ]
    in
    List.filter (\f -> not (List.member (Rule.fieldId f) data.hidden)) <|
        case singleProject base data.rule of
            Just key ->
                base
                    ++ List.filterMap identity
                        [ Dict.get key data.details
                            |> Maybe.map (\d -> choiceField "status" (Copy.status l) (List.map (\s -> choice s.key s.name) d.workflow) multi)
                        , Dict.get key data.sprints
                            |> Maybe.map
                                (\sprints ->
                                    choiceField "sprint"
                                        (Text.sprint l)
                                        (choice "active" (Text.sprintActive l) :: List.map (\s -> choice (String.fromInt s.id) s.name) sprints)
                                        (multi ++ [ IsEmpty ])
                                )
                        , Dict.get key data.releases
                            |> Maybe.map (\releases -> choiceField "release" (CopyReleases.release l) (List.map (\r -> choice (String.fromInt r.id) r.name) releases) [ Is, IsAnyOf, IsEmpty ])
                        , Dict.get key data.details
                            |> Maybe.map (\d -> choiceField "label" (Text.label l) (List.map (\x -> choice x.name x.name) d.labels) multi)
                        ]

            Nothing ->
                -- "In no sprint" is a question for every project; the sprints themselves are not.
                base ++ [ choiceField "sprint" (Text.sprint l) [] [ IsEmpty ] ]


singleProject : List (Rule.Field Issue) -> Rule.Rule -> Maybe String
singleProject fields rule =
    case Rule.valuesOf fields "project" rule of
        Just [ key ] ->
            Just key

        _ ->
            Nothing


{-| The fields that belong to one project. "In no sprint" is the exception.
-}
scopedIds : List String
scopedIds =
    [ "status", "sprint", "release", "label" ]


withoutScoped : Rule.Rule -> Rule.Rule
withoutScoped rule =
    let
        scoped =
            if List.any (\c -> c.field == "sprint" && c.operator == IsEmpty) (Api.Issues.conditions rule) then
                List.filter ((/=) "sprint") scopedIds

            else
                scopedIds
    in
    List.foldl (\id r -> Rule.setConditionOn id Nothing r) rule scoped


hasScoped : Rule.Rule -> Bool
hasScoped rule =
    withoutScoped rule /= rule


pills : Context -> Bool -> List ( String, Rule.Rule )
pills ctx includeMine =
    let
        l =
            Settings.locale ctx.settings
    in
    [ ( Text.pillOpen l, Rule.is "category" "open" )
    , ( Text.pillOverdue l, Rule.when "overdue" IsTrue [] )
    ]
        ++ (if includeMine then
                [ ( Text.pillMine l, Rule.is "assignee" "me" ) ]

            else
                []
           )
