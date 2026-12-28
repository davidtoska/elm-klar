module Page.PolicyForm exposing (Model, Msg, check, failed, focusWrong, init, isChanged, update, view)

{-| The editor of one approval policy (H32): what it applies to, who decides, and the rule in a
`RuleBuilder`. The number of documents the rule would have caught comes from the server, asked for
when the person has stopped changing the rule and it is complete.
-}

import Api
import Api.Policies as Policies exposing (Policies, Policy)
import Context exposing (Context)
import Copy.Admin
import Copy.Policies as T
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.RuleBuilder as RuleBuilder
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Process
import Task


{-| `policy`: the one being edited, nothing for a new one. `asked`: the number of the last question
about the count, so an older answer is dropped.
-}
type alias Model =
    { policy : Maybe Policy
    , title : String
    , target : String
    , role : Select.State String
    , quorum : String
    , rules : RuleBuilder.State
    , count : Remote ( Int, Int )
    , asked : Int
    , errors : Dict String String
    }


type Msg
    = TitleTyped String
    | TargetChosen String
    | RoleMsg (Select.Msg String)
    | QuorumChosen String
    | RulesMsg RuleBuilder.Msg
    | CountDue Int
    | CountCame Int (Result Remote.Problem ( Int, Int ))
    | RetryCount
    | NoOp


init : Context -> (String -> String) -> Policies -> Maybe Policy -> ( Model, Cmd Msg )
init ctx scope policies policy =
    let
        builder =
            RuleBuilder.init "policy-rule"

        model =
            { policy = policy
            , title = policy |> Maybe.map .title |> Maybe.withDefault ""
            , target = policy |> Maybe.map .target |> Maybe.withDefault "quotation"
            , role = Select.init "policy-role" |> Select.setValue (Maybe.map .role policy)
            , quorum = policy |> Maybe.map .quorum |> Maybe.withDefault "any"
            , rules = policy |> Maybe.map (\p -> RuleBuilder.setRule p.rule builder) |> Maybe.withDefault builder
            , count = Remote.Loading
            , asked = 0
            , errors = Dict.empty
            }
    in
    ( model, getCount ctx scope policies model )


isChanged : Model -> Bool
isChanged model =
    case model.policy of
        Just p ->
            model.title /= p.title || Select.value model.role /= Just p.role || model.quorum /= p.quorum || RuleBuilder.rule model.rules /= p.rule

        Nothing ->
            model.title /= "" || Select.value model.role /= Nothing || not (Rule.isEmpty (RuleBuilder.rule model.rules))


{-| The rule as the server reads it.
-}
ruleText : List (Rule.Field ()) -> Model -> String
ruleText fields model =
    RuleBuilder.rule model.rules |> Rule.settled fields |> Rule.encode |> E.encode 0


getCount : Context -> (String -> String) -> Policies -> Model -> Cmd Msg
getCount ctx scope policies model =
    Api.get (scope (Policies.countPath model.target (ruleText (Policies.fields ctx.locale policies model.target) model))) Policies.countDecoder (CountCame model.asked)


update : Context -> (String -> String) -> Policies -> Msg -> Model -> ( Model, Cmd Msg )
update ctx scope policies msg model =
    case msg of
        TitleTyped title ->
            ( { model | title = title, errors = Dict.remove "title" model.errors }, Cmd.none )

        TargetChosen target ->
            -- Another target has other facts, so the conditions start again.
            recount { model | target = target, rules = RuleBuilder.clear model.rules, role = Select.setValue Nothing model.role }

        RoleMsg inner ->
            Select.update inner model.role |> (\( role, cmd ) -> ( { model | role = role }, Cmd.map RoleMsg cmd ))

        QuorumChosen quorum ->
            ( { model | quorum = quorum }, Cmd.none )

        RulesMsg inner ->
            let
                ( rules, cmd ) =
                    RuleBuilder.update inner model.rules

                next =
                    { model | rules = rules }
            in
            if RuleBuilder.rule rules == RuleBuilder.rule model.rules then
                ( next, Cmd.map RulesMsg cmd )

            else
                recount next |> Tuple.mapSecond (\later -> Cmd.batch [ Cmd.map RulesMsg cmd, later ])

        CountDue asked ->
            let
                complete =
                    List.isEmpty (Rule.validate ctx.locale (Policies.fields ctx.locale policies model.target) (RuleBuilder.rule model.rules))
            in
            if asked == model.asked && complete then
                ( { model | count = Remote.refresh model.count }, getCount ctx scope policies model )

            else
                ( model, Cmd.none )

        CountCame asked result ->
            ( if asked == model.asked then
                { model | count = Remote.settle model.count result }

              else
                model
            , Cmd.none
            )

        RetryCount ->
            ( { model | count = Remote.Loading }, getCount ctx scope policies model )

        NoOp ->
            ( model, Cmd.none )


recount : Model -> ( Model, Cmd Msg )
recount model =
    let
        asked =
            model.asked + 1
    in
    ( { model | asked = asked }, Process.sleep 400 |> Task.perform (\_ -> CountDue asked) )


{-| The fields of `create` or `edit`; or the form with its errors, and the focus on the first
field that is wrong, or on the first condition that is not complete.
-}
check : Context -> Policies -> Model -> Result ( Model, Cmd Msg ) (List ( String, String ))
check ctx policies model =
    let
        fields =
            Policies.fields ctx.locale policies model.target

        issues =
            RuleBuilder.issues ctx.locale fields model.rules

        errors =
            List.filterMap identity
                [ wrong (String.trim model.title == "") "title" (T.nameError ctx.locale)
                , wrong (Select.value model.role == Nothing) "role" (T.roleError ctx.locale)
                , wrong (not (List.isEmpty issues)) "rule" (T.ruleError ctx.locale)
                ]
    in
    if List.isEmpty errors then
        Ok
            [ ( "title", String.trim model.title )
            , ( "target", model.target )
            , ( "role", Select.value model.role |> Maybe.withDefault "" )
            , ( "quorum", model.quorum )
            , ( "rule", ruleText fields model )
            ]

    else
        let
            marked =
                { model | errors = Dict.fromList errors, rules = RuleBuilder.showIssues model.rules }
        in
        Err
            ( marked
            , if List.map Tuple.first errors == [ "rule" ] then
                RuleBuilder.focusIssue fields model.rules |> Cmd.map RulesMsg

              else
                focusWrong marked
            )


{-| The focus on the first field with an error, in the order of the form.
-}
focusWrong : Model -> Cmd Msg
focusWrong model =
    if Dict.member "title" model.errors then
        Klar.focus "policy-title" NoOp

    else if Dict.member "role" model.errors then
        Klar.focus "policy-role" NoOp

    else
        Cmd.none


wrong : Bool -> String -> String -> Maybe ( String, String )
wrong is key message =
    if is then
        Just ( key, message )

    else
        Nothing


failed : Locale -> Remote.Problem -> Model -> Model
failed locale failure model =
    if Dict.isEmpty (KlarApi.fields failure) then
        { model | errors = Dict.singleton "" (Api.message locale failure) }

    else
        { model | errors = KlarApi.fields failure }


view : Context -> Policies -> Model -> Html Msg
view ctx policies model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        error key =
            Dict.get key model.errors

        roles =
            List.filter (\( target, _ ) -> target == model.target) policies.roles |> List.concatMap Tuple.second

        counted =
            RuleBuilder.matchCount (Remote.map Tuple.first model.count)
                :: (Remote.toMaybe model.count |> Maybe.map (\( _, total ) -> [ RuleBuilder.totalCount total ]) |> Maybe.withDefault [])
    in
    Layout.stack [ Layout.gap 5 ]
        [ case error "" of
            Just message ->
                Alert.view [ Alert.tone Theme.Danger, Alert.title (T.notChanged locale), Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , TextInput.view
            [ TextInput.id "policy-title"
            , TextInput.label (T.name locale)
            , TextInput.hint (T.nameHint locale)
            , TextInput.value model.title
            , TextInput.onInput TitleTyped
            , TextInput.required
            , TextInput.errorMaybe (error "title")
            , TextInput.settings settings
            ]
        , if model.policy == Nothing then
            SegmentedControl.view
                [ SegmentedControl.id "policy-target"
                , SegmentedControl.label (T.appliesTo locale)
                , SegmentedControl.options (List.map (\t -> SegmentedControl.option t (T.targetName locale t)) Policies.targets)
                , SegmentedControl.selected model.target
                , SegmentedControl.onChange TargetChosen
                , SegmentedControl.settings settings
                ]

          else
            Html.text ""
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignStart ]
            [ Select.view RoleMsg
                [ Select.label (T.role locale)
                , Select.placeholder (T.chooseRole locale)
                , Select.options (List.map (\r -> Select.option r (Copy.Admin.roleName locale r)) roles)
                , Select.required
                , Select.errorMaybe (error "role")
                , Select.settings settings
                ]
                model.role
            , SegmentedControl.view
                [ SegmentedControl.id "policy-quorum"
                , SegmentedControl.label (T.quorum locale)
                , SegmentedControl.options [ SegmentedControl.option "any" (T.anyOne locale), SegmentedControl.option "all" (T.everyone locale) ]
                , SegmentedControl.selected model.quorum
                , SegmentedControl.onChange QuorumChosen
                , SegmentedControl.settings settings
                ]
            ]
        , RuleBuilder.view RulesMsg
            ([ RuleBuilder.fields (Policies.fields locale policies model.target)
             , RuleBuilder.label (T.rule locale)
             , RuleBuilder.hint (T.ruleHint locale)
             , RuleBuilder.emptyText (T.allDocuments locale)
             , RuleBuilder.maxDepth 3
             , RuleBuilder.errorMaybe (error "rule")
             , RuleBuilder.onRetry RetryCount
             , RuleBuilder.settings settings
             ]
                ++ counted
            )
            model.rules
        ]
