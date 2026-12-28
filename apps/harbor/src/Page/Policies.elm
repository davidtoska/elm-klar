module Page.Policies exposing (Model, Msg, Out(..), enter, init, isDirty, leavePage, overlays, update, view)

{-| Screen 50, the approval policies (H32): one card for each kind of document with its policies in
the order of the steps. The administrator turns them on and off, moves them and edits the rule; the
manager and the auditor read the same page.
-}

import Api
import Api.Policies as Policies exposing (Policies, Policy)
import Api.Records exposing (Outcome)
import Context exposing (Context)
import Copy.Admin
import Copy.Policies as T
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.Sortable as Sortable
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Page.PolicyForm as PolicyForm
import Wish exposing (Wish)


type alias Model =
    { policies : Remote Policies
    , orders : Dict String (Sortable.State String)
    , modal : Modal.State
    , form : Maybe PolicyForm.Model
    , busy : Bool
    , wish : Wish
    , toast : Toast.State Msg
    }


type Msg
    = Loaded (Result Remote.Problem Policies)
    | Retry
    | SortMsg String Sortable.Msg
    | Turn Policy Bool
    | New
    | Edit Policy
    | FormMsg PolicyForm.Msg
    | ModalMsg Modal.Msg
    | Close
    | Save
    | Answered Bool (Result Remote.Problem Outcome)
    | ToastMsg Toast.Msg


type Out
    = Stay
    | SignedOut Remote.Problem


init : Model
init =
    { policies = Remote.NotAsked
    , orders = Dict.empty
    , modal = Modal.init "policy-dialog"
    , form = Nothing
    , busy = False
    , wish = Wish.first
    , toast = Toast.init "policies-toast"
    }


leavePage : Model -> Model
leavePage model =
    { model | modal = init.modal, form = Nothing, busy = False }


isDirty : Model -> Bool
isDirty model =
    model.form |> Maybe.map PolicyForm.isChanged |> Maybe.withDefault False


enter : (String -> String) -> Model -> ( Model, Cmd Msg )
enter scope model =
    ( { model | policies = Remote.refresh model.policies }, load scope )


load : (String -> String) -> Cmd Msg
load scope =
    Api.get (scope "policies/rules") Policies.policiesDecoder Loaded


sortable : String -> Model -> Sortable.State String
sortable target model =
    Dict.get target model.orders |> Maybe.withDefault (Sortable.init ("policies-" ++ String.replace " " "-" target))


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx scope msg model =
    case msg of
        Loaded result ->
            case result of
                Err failure ->
                    ( { model | policies = Remote.settle model.policies (Err failure) }, Cmd.none, leave failure )

                Ok policies ->
                    ( { model | policies = Remote.Loaded policies }, Cmd.none, Stay )

        Retry ->
            ( { model | policies = Remote.Loading }, load scope, Stay )

        SortMsg target inner ->
            let
                before =
                    sortable target model

                ( after, cmd ) =
                    Sortable.update inner before

                mine =
                    Remote.toMaybe model.policies |> Maybe.map .items |> Maybe.withDefault [] |> List.filter (\p -> p.target == target)

                moved =
                    Sortable.reorder Ids.string .id before after mine

                next =
                    { model | orders = Dict.insert target after model.orders }
            in
            if model.busy || List.map .id moved == List.map .id mine then
                ( next, Cmd.map (SortMsg target) cmd, Stay )

            else
                let
                    -- The policy that was moved is the one whose neighbours stay in order without it.
                    ( place, policy ) =
                        movedOne (List.map .id mine) moved

                    ( sent, request ) =
                        case policy of
                            Just p ->
                                command ctx scope p "reorder" [ ( "position", String.fromInt place ) ] next

                            Nothing ->
                                ( next, Cmd.none )
                in
                ( { sent | policies = Remote.map (\all -> { all | items = List.filter (\p -> p.target /= target) all.items ++ moved }) sent.policies }
                , Cmd.batch [ Cmd.map (SortMsg target) cmd, request ]
                , Stay
                )

        Turn policy on ->
            if model.busy then
                ( model, Cmd.none, Stay )

            else
                command ctx
                    scope
                    policy
                    (if on then
                        "enable"

                     else
                        "disable"
                    )
                    []
                    model
                    |> (\( next, cmd ) -> ( next, cmd, Stay ))

        New ->
            open ctx scope "policy-new" Nothing model

        Edit policy ->
            open ctx scope ("policy-edit-" ++ policy.id) (Just policy) model

        FormMsg inner ->
            case ( model.form, Remote.toMaybe model.policies ) of
                ( Just form, Just policies ) ->
                    PolicyForm.update ctx scope policies inner form |> (\( next, cmd ) -> ( { model | form = Just next }, Cmd.map FormMsg cmd, Stay ))

                _ ->
                    ( model, Cmd.none, Stay )

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay ))

        Close ->
            if model.busy then
                ( model, Cmd.none, Stay )

            else
                close model |> (\( next, cmd ) -> ( next, cmd, Stay ))

        Save ->
            case ( model.busy, model.form, Remote.toMaybe model.policies ) of
                ( False, Just form, Just policies ) ->
                    case PolicyForm.check ctx policies form of
                        Err ( wrong, cmd ) ->
                            -- The form moves the focus to the first thing that is wrong.
                            ( { model | form = Just wrong }, Cmd.map FormMsg cmd, Stay )

                        Ok fields ->
                            ( { model | busy = True }
                            , Policies.send scope
                                (case form.policy of
                                    Just p ->
                                        -- The revision of the list as it is now: it is loaded again after a 409.
                                        { key = key ctx model, id = p.id, action = "edit", revision = List.filter (\x -> x.id == p.id) policies.items |> List.head |> Maybe.map .revision |> Maybe.withDefault p.revision, fields = List.filter (\( name, _ ) -> name /= "target") fields }

                                    Nothing ->
                                        { key = key ctx model, id = "", action = "create", revision = 0, fields = fields }
                                )
                                (Answered True)
                            , Stay
                            )

                _ ->
                    ( model, Cmd.none, Stay )

        Answered fromDialog result ->
            answered ctx scope fromDialog result { model | busy = False, wish = Wish.settle result model.wish }

        ToastMsg inner ->
            Toast.update inner model.toast |> (\( toast, cmd ) -> ( { model | toast = toast }, Cmd.map ToastMsg cmd, Stay ))


leave : Remote.Problem -> Out
leave failure =
    if Api.endsSession failure then
        SignedOut failure

    else
        Stay


key : Context -> Model -> String
key ctx model =
    ctx.keySeed ++ "-policy-" ++ Wish.number model.wish


command : Context -> (String -> String) -> Policy -> String -> List ( String, String ) -> Model -> ( Model, Cmd Msg )
command ctx scope policy action fields model =
    ( { model | busy = True }
    , Policies.send scope { key = key ctx model, id = policy.id, action = action, revision = policy.revision, fields = fields } (Answered False)
    )


{-| Which policy a drop moved, and its new place counted from one.
-}
movedOne : List String -> List Policy -> ( Int, Maybe Policy )
movedOne before after =
    let
        without id =
            List.filter ((/=) id)

        ids =
            List.map .id after
    in
    List.indexedMap (\i p -> ( i + 1, p )) after
        |> List.filter (\( i, p ) -> without p.id ids == without p.id before && (List.drop (i - 1) before |> List.head) /= Just p.id)
        |> List.head
        |> Maybe.map (Tuple.mapSecond Just)
        |> Maybe.withDefault ( 0, Nothing )


open : Context -> (String -> String) -> String -> Maybe Policy -> Model -> ( Model, Cmd Msg, Out )
open ctx scope from policy model =
    case Remote.toMaybe model.policies of
        Just policies ->
            let
                ( form, formCmd ) =
                    PolicyForm.init ctx scope policies policy

                ( modal, cmd ) =
                    Modal.open from model.modal
            in
            ( { model | form = Just form, modal = modal, wish = Wish.next model.wish }, Cmd.batch [ Cmd.map FormMsg formCmd, Cmd.map ModalMsg cmd ], Stay )

        Nothing ->
            ( model, Cmd.none, Stay )


close : Model -> ( Model, Cmd Msg )
close model =
    Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal, form = Nothing }, Cmd.map ModalMsg cmd ))


answered : Context -> (String -> String) -> Bool -> Result Remote.Problem Outcome -> Model -> ( Model, Cmd Msg, Out )
answered ctx scope fromDialog result model =
    let
        toast attributes from =
            Toast.push (Toast.settings ctx.settings :: attributes) from.toast |> (\( state, cmd ) -> ( { from | toast = state }, Cmd.map ToastMsg cmd ))
    in
    case result of
        Ok _ ->
            let
                ( closed, closeCmd ) =
                    if fromDialog then
                        close model

                    else
                        ( model, Cmd.none )

                ( next, cmd ) =
                    toast [ Toast.message (T.saved ctx.locale), Toast.tone Theme.Success, Toast.key "saved" ] closed
            in
            ( next, Cmd.batch [ closeCmd, cmd, load scope ], Stay )

        Err failure ->
            let
                said =
                    if Remote.kind failure == Remote.conflict then
                        Api.problem Remote.conflict { code = "conflict", message = T.changed ctx.locale, fields = Dict.empty }

                    else
                        failure
            in
            if fromDialog then
                let
                    failed =
                        Maybe.map (PolicyForm.failed ctx.locale said) model.form
                in
                ( { model | form = failed }, Cmd.batch [ load scope, failed |> Maybe.map (PolicyForm.focusWrong >> Cmd.map FormMsg) |> Maybe.withDefault Cmd.none ], leave failure )

            else
                -- The list is drawn again as the server has it.
                toast [ Toast.title (T.notChanged ctx.locale), Toast.message (Api.message ctx.locale said), Toast.tone Theme.Danger, Toast.key "refused" ] model
                    |> (\( next, cmd ) -> ( next, Cmd.batch [ cmd, load scope ], leave failure ))



-- VIEW


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        button attributes =
            Button.view (Button.settings ctx.settings :: attributes)
    in
    [ Modal.view ModalMsg
        [ Modal.settings ctx.settings
        , Modal.busy model.busy
        , Modal.large
        , Modal.onRequestClose Close
        , Modal.footer
            [ button [ Button.secondary, Button.disabled model.busy, Button.onClick Close ] (T.cancel ctx.locale)
            , button [ Button.primary, Button.id "policy-save", Button.loading model.busy, Button.onClick Save ] (T.save ctx.locale)
            ]
        ]
        model.modal
        (if Maybe.andThen .policy model.form == Nothing then
            T.newPolicy ctx.locale

         else
            T.editPolicy ctx.locale
        )
        [ Maybe.map2 (PolicyForm.view ctx) (Remote.toMaybe model.policies) model.form |> Maybe.map (Html.map FormMsg) |> Maybe.withDefault (Html.text "") ]
    , Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toast
    ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        locale =
            ctx.locale

        manages =
            ctx.can "policies.edit"
    in
    Layout.stack [ Layout.gap 5 ]
        (PageHeader.view
            [ PageHeader.title (T.policies locale)
            , PageHeader.subtitle
                (if manages then
                    T.intro locale

                 else
                    T.introRead locale
                )
            , PageHeader.actions
                (if manages then
                    [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "policy-new", Button.disabled (Remote.toMaybe model.policies == Nothing), Button.onClick New, Button.settings ctx.settings ] (T.newPolicy locale) ]

                 else
                    []
                )
            ]
            :: RemoteView.view [ RemoteView.id "policies", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.policies
                (\policies -> List.map (targetCard ctx manages model policies) Policies.targets)
        )


targetCard : Context -> Bool -> Model -> Policies -> String -> Html Msg
targetCard ctx manages model policies target =
    let
        locale =
            ctx.locale

        mine =
            List.filter (\p -> p.target == target) policies.items
    in
    Card.view [ Card.title (T.targetName locale target) ]
        [ if List.isEmpty mine then
            Text.paragraph (T.none locale)

          else if manages then
            Sortable.view (SortMsg target)
                [ Sortable.ariaLabel (T.targetName locale target), Sortable.moveButtons, Sortable.settings ctx.settings ]
                (sortable target model)
                (List.map (\p -> Sortable.item Ids.string p.id p.title (policyRow ctx manages policies p)) mine)

          else
            Layout.stack [ Layout.gap 4 ] (List.map (policyRow ctx manages policies) mine)
        ]


policyRow : Context -> Bool -> Policies -> Policy -> Html Msg
policyRow ctx manages policies policy =
    let
        locale =
            ctx.locale

        when =
            if Rule.isEmpty policy.rule then
                T.allDocuments locale

            else
                Rule.describe locale (Policies.fields locale policies policy.target) policy.rule

        who =
            Copy.Admin.roleName locale policy.role
                ++ " · "
                ++ (if policy.quorum == "all" then
                        T.everyone locale

                    else
                        T.anyOne locale
                   )
    in
    Layout.row [ Layout.gap 4, Layout.wrap, Layout.justifyBetween ]
        [ Layout.stack [ Layout.gap 1 ]
            [ Text.strong policy.title
            , Text.caption when
            , Text.caption who
            ]
        , if manages then
            Layout.row [ Layout.gap 3 ]
                [ Switch.view
                    [ Switch.id ("policy-on-" ++ policy.id)
                    , Switch.ariaLabel (T.onNamed locale policy.title)
                    , Switch.checked policy.enabled
                    , Switch.onCheck (Turn policy)
                    , Switch.settings ctx.settings
                    ]
                , Button.view [ Button.secondary, Button.small, Button.id ("policy-edit-" ++ policy.id), Button.ariaLabel (T.editNamed locale policy.title), Button.onClick (Edit policy), Button.settings ctx.settings ] (T.edit locale)
                ]

          else
            Text.caption
                (if policy.enabled then
                    T.on locale

                 else
                    T.off locale
                )
        ]
