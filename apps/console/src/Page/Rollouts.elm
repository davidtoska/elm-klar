module Page.Rollouts exposing (Model, Msg, enter, init, overlays, update, view)

{-| The rollouts board (screen 44): staged rollouts of a flag, one column per stage. A card moves one
stage at a time: the same column is ignored, a skip is not sent (an `Alert` says why), and the next
stage is applied at once and saved, the columns put back with the server's text when it refuses
(soak time not over, rollout paused). A card opens a `Drawer` with the exposure, the health of the
tenants that have the rollout against those that do not, and pause, resume and roll back.
-}

import Api
import Api.Rollouts as Rollouts exposing (Detail, Health, Rollout)
import Context exposing (Context, Out(..))
import Copy.Rollouts as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attributes
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Kanban as Kanban
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.RolloutParts as Parts
import Time
import Ui


type alias Columns =
    List (Kanban.Column Int Rollout)


type alias Model =
    { data : Remote ()
    , items : List Rollout
    , columns : Columns
    , before : Columns
    , pending : Maybe (Kanban.Move Int Int)
    , moveSave : Remote ()
    , round : Int
    , board : Kanban.State
    , notice : Maybe String
    , drawer : Drawer.State
    , open : Maybe Rollout
    , detail : Remote Detail
    , acting : Bool
    , confirm : ConfirmDialog.State
    , dialog : Modal.State
    , flagKey : String
    , env : Select.State String
    , variation : String
    , errors : Dict String String
    , busy : Bool
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure (List Rollout))
    | Retry
    | BoardMsg Kanban.Msg
    | Moved Int (Result Api.Failure Rollout)
    | RetryMove Int
    | Open Int
    | GotDetail Int (Result Api.Failure Detail)
    | DrawerMsg Drawer.Msg
    | CloseDrawer
    | Act String
    | Acted String (Result Api.Failure Rollout)
    | AskRollback
    | ConfirmMsg ConfirmDialog.Msg
    | ConfirmRollback
    | CancelRollback
    | OpenCreate
    | DialogMsg Modal.Msg
    | CloseCreate
    | KeyInput String
    | EnvMsg (Select.Msg String)
    | VariationInput String
    | Create
    | Created (Result Api.Failure Rollout)


cardIds : Ids.Ids Int
cardIds =
    Ids.int


columnIds : Ids.Ids Int
columnIds =
    Ids.int


init : Model
init =
    { data = Remote.NotAsked
    , items = []
    , columns = []
    , before = []
    , pending = Nothing
    , moveSave = Remote.NotAsked
    , round = 0
    , board = Kanban.init "rollouts-board"
    , notice = Nothing
    , drawer = Drawer.init "rollout-drawer"
    , open = Nothing
    , detail = Remote.NotAsked
    , acting = False
    , confirm = ConfirmDialog.init "rollout-rollback-dialog"
    , dialog = Modal.init "rollout-create-dialog"
    , flagKey = ""
    , env = Select.init "rollout-env" |> Select.setValue (Just "staging")
    , variation = "on"
    , errors = Dict.empty
    , busy = False
    , keys = Api.initKeys
    }


columnList : List Int
columnList =
    List.range -1 5


{-| The columns of a list of rollouts, each in the order the server sent them (oldest stage first).
The labels are put on by `labelled` on every render, in the language of the moment.
-}
columnsOf : List Rollout -> Columns
columnsOf items =
    List.map (\id -> Kanban.column id "" (List.filter (\r -> Rollouts.column r == id) items)) columnList


labelled : Locale -> Columns -> Columns
labelled locale columns =
    List.map2 (\id column -> Kanban.column id (Texts.columnName locale id) (Kanban.cards column)) columnList columns


fetch : Context -> Cmd Msg
fetch context =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/rollouts"
        , key = ""
        , body = Nothing
        , decoder = Rollouts.listDecoder
        , toMsg = Got
        }


enter : Context -> Model -> ( Model, Cmd Msg, List Out )
enter context model =
    ( { model | data = Remote.refresh model.data, keys = Api.initKeys }, fetch context, [] )


failed : Api.Failure -> List Out
failed failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger failure.message ]


replace : Rollout -> List Rollout -> List Rollout
replace next =
    List.map
        (\r ->
            if r.id == next.id then
                next

            else
                r
        )


write : Context -> Model -> String -> Encode.Value -> Decode.Decoder a -> (Result Api.Failure a -> Msg) -> ( Model, Cmd Msg )
write context model path body decoder toMsg =
    let
        ( key, keys ) =
            Api.takeKey context.keySeed model.keys
    in
    ( { model | keys = keys }
    , Api.request
        { locale = Settings.locale context.settings
        , method = "POST"
        , path = path
        , key = key
        , body = Just body
        , decoder = decoder
        , toMsg = toMsg
        }
    )


answer : Decode.Decoder Rollout
answer =
    Decode.field "rollout" Rollouts.rolloutDecoder


stepPath : Rollout -> String -> String
stepPath rollout action =
    "/api/rollouts/" ++ String.fromInt rollout.id ++ "/" ++ action


versionBody : Rollout -> Encode.Value
versionBody rollout =
    Encode.object [ ( "version", Encode.int rollout.version ) ]


fetchDetail : Context -> Int -> Cmd Msg
fetchDetail context id =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/rollouts/" ++ String.fromInt id
        , key = ""
        , body = Nothing
        , decoder = Rollouts.detailDecoder
        , toMsg = GotDetail id
        }


{-| Someone else moved the rollout first: the board and the drawer show it as it is now, and the next step carries its version.
-}
changedFirst : Rollout -> Model -> Model
changedFirst latest model =
    let
        items =
            replace latest model.items
    in
    { model | items = items, columns = columnsOf items, open = Maybe.map (shownAs latest) model.open, pending = Nothing, moveSave = Remote.NotAsked }


{-| The open rollout as the answer has it, when the answer is about that one.
-}
shownAs : Rollout -> Rollout -> Rollout
shownAs latest open =
    if open.id == latest.id then
        latest

    else
        open


{-| The buttons of the drawer change with the rollout, and the pressed one may be gone.
-}
focusOf : String -> Rollout -> Model -> List Out
focusOf pressed latest model =
    if Maybe.map .id model.open == Just latest.id then
        Parts.focusAfter pressed latest |> Maybe.map (FocusOn >> List.singleton) |> Maybe.withDefault []

    else
        []


{-| Send the step a move asks for: the next stage, or "complete" out of the last one.
-}
sendMove : Context -> Model -> Kanban.Move Int Int -> Rollout -> ( Model, Cmd Msg )
sendMove context model change rollout =
    let
        action =
            if Kanban.target change == 5 then
                "complete"

            else
                "advance"
    in
    write context { model | round = model.round + 1 } (stepPath rollout action) (versionBody rollout) answer (Moved (model.round + 1))


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        Got result ->
            case result of
                Ok items ->
                    ( { model | data = Remote.settle model.data (Ok ()), items = items, columns = columnsOf items, pending = Nothing, moveSave = Remote.NotAsked }, Cmd.none, [] )

                Err failure ->
                    ( { model | data = Remote.settle model.data (Err (Api.toProblem failure)) }, Cmd.none, failed failure )

        Retry ->
            ( { model | data = Remote.refresh model.data }, fetch context, [] )

        BoardMsg inner ->
            let
                ( board, cmd ) =
                    Kanban.update inner model.board

                next =
                    { model | board = board }
            in
            case Kanban.move cardIds columnIds model.board board of
                Nothing ->
                    ( next, Cmd.map BoardMsg cmd, [] )

                Just change ->
                    let
                        found =
                            List.filter (\r -> r.id == Kanban.cardId change) model.items |> List.head
                    in
                    case found of
                        Nothing ->
                            ( next, Cmd.map BoardMsg cmd, [] )

                        Just rollout ->
                            if Kanban.source change == Kanban.target change then
                                ( { next | notice = Nothing }, Cmd.map BoardMsg cmd, [] )

                            else if Kanban.target change /= Kanban.source change + 1 then
                                ( { next | notice = Just (Texts.alertOneStage locale) }, Cmd.map BoardMsg cmd, [] )

                            else
                                case Kanban.applyMove cardIds columnIds .id change model.columns of
                                    Ok columns ->
                                        sendMove context
                                            { next | columns = columns, before = model.columns, pending = Just change, moveSave = Remote.Loading, notice = Nothing }
                                            change
                                            rollout
                                            |> (\( sent, send ) -> ( sent, Cmd.batch [ Cmd.map BoardMsg cmd, send ], [] ))

                                    Err problem ->
                                        ( { next | notice = Just (Kanban.problemText locale problem), pending = Nothing, moveSave = Remote.NotAsked }
                                        , Cmd.map BoardMsg cmd
                                        , []
                                        )

        Moved round answered ->
            if round /= model.round then
                ( model, Cmd.none, [] )

            else
                let
                    settled =
                        { model | keys = Api.settleKey answered model.keys }
                in
                case Parts.inLocalTime context answered of
                    Ok rollout ->
                        ( { settled
                            | columns = Kanban.replaceCard cardIds .id rollout model.columns
                            , items = replace rollout model.items
                            , moveSave = Remote.settle model.moveSave (Ok ())
                          }
                        , Cmd.none
                        , []
                        )

                    Err failure ->
                        ( case Api.changedMeanwhile Rollouts.rolloutDecoder failure of
                            Just latest ->
                                changedFirst latest { settled | notice = Just failure.message }

                            Nothing ->
                                { settled | columns = model.before, moveSave = Remote.settle model.moveSave (Err (Api.toProblem failure)) }
                        , case model.pending of
                            Just change ->
                                Cmd.map BoardMsg (Kanban.focusCard cardIds (Kanban.cardId change) model.board)

                            Nothing ->
                                Cmd.none
                        , if failure.status == 401 then
                            [ SessionEnded ]

                          else
                            []
                        )

        RetryMove _ ->
            case model.pending of
                Just change ->
                    case ( Kanban.applyMove cardIds columnIds .id change model.columns, List.filter (\r -> r.id == Kanban.cardId change) model.items |> List.head ) of
                        ( Ok columns, Just rollout ) ->
                            sendMove context { model | columns = columns, moveSave = Remote.refresh model.moveSave } change rollout
                                |> (\( sent, send ) -> ( sent, send, [] ))

                        _ ->
                            ( { model | pending = Nothing, moveSave = Remote.NotAsked }, fetch context, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Open id ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model
                | drawer = drawer
                , open = List.filter (\r -> r.id == id) model.items |> List.head
                , detail = Remote.Loading
              }
            , Cmd.batch [ Cmd.map DrawerMsg cmd, fetchDetail context id ]
            , []
            )

        GotDetail id result ->
            if Maybe.map .id model.open /= Just id then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        ( { model | detail = Remote.settle model.detail (Ok detail), open = Just detail.rollout }, Cmd.none, [] )

                    Err failure ->
                        ( { model | detail = Remote.settle model.detail (Err (Api.toProblem failure)) }, Cmd.none, failed failure )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] )

        CloseDrawer ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer, open = Nothing, detail = Remote.NotAsked }, Cmd.map DrawerMsg cmd, [] )

        Act action ->
            case model.open of
                Just rollout ->
                    if model.acting then
                        ( model, Cmd.none, [] )

                    else
                        write context { model | acting = True } (stepPath rollout action) (versionBody rollout) answer (Acted action)
                            |> (\( next, cmd ) -> ( next, cmd, [] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        Acted action answered ->
            let
                settled =
                    { model | keys = Api.settleKey answered model.keys, acting = False }
            in
            case Parts.inLocalTime context answered of
                Ok rollout ->
                    let
                        items =
                            replace rollout model.items

                        ( confirm, confirmCmd ) =
                            ConfirmDialog.close settled.confirm
                    in
                    ( { settled | items = items, columns = columnsOf items, open = Maybe.map (shownAs rollout) model.open, confirm = confirm, pending = Nothing, moveSave = Remote.NotAsked }
                    , Cmd.batch [ fetchDetail context rollout.id, Cmd.map ConfirmMsg confirmCmd ]
                    , focusOf action rollout model
                    )

                Err failure ->
                    let
                        asked =
                            { settled | confirm = ConfirmDialog.clearFailure settled.confirm }
                    in
                    case Api.changedMeanwhile Rollouts.rolloutDecoder failure of
                        Just latest ->
                            let
                                -- a rollout that has ended meanwhile cannot be rolled back: the question goes
                                ( confirm, confirmCmd ) =
                                    if List.member "rollback" (Parts.steps latest) then
                                        ( asked.confirm, Cmd.none )

                                    else
                                        ConfirmDialog.close asked.confirm
                            in
                            ( changedFirst latest { asked | confirm = confirm }
                            , Cmd.batch [ fetchDetail context latest.id, Cmd.map ConfirmMsg confirmCmd ]
                            , failed failure
                                ++ (if ConfirmDialog.isOpen confirm then
                                        []

                                    else
                                        focusOf action latest model
                                   )
                            )

                        Nothing ->
                            ( asked
                            , if failure.status == 409 then
                                fetch context

                              else
                                Cmd.none
                            , failed failure
                            )

        AskRollback ->
            ConfirmDialog.open "" model.confirm
                |> (\( confirm, cmd ) -> ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] ))

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm
                |> (\( confirm, cmd ) -> ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] ))

        ConfirmRollback ->
            case model.open of
                Just rollout ->
                    write context { model | acting = True, confirm = ConfirmDialog.setBusy model.confirm } (stepPath rollout "rollback") (versionBody rollout) answer (Acted "rollback")
                        |> (\( next, cmd ) -> ( next, cmd, [] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        CancelRollback ->
            ConfirmDialog.close model.confirm
                |> (\( confirm, cmd ) -> ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] ))

        OpenCreate ->
            Modal.open "rollout-new" model.dialog
                |> (\( dialog, cmd ) ->
                        ( { model | dialog = dialog, flagKey = "", variation = "on", errors = Dict.empty, busy = False }, Cmd.map DialogMsg cmd, [] )
                   )

        DialogMsg inner ->
            Modal.update inner model.dialog
                |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] ))

        CloseCreate ->
            Modal.close model.dialog
                |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] ))

        KeyInput text ->
            ( { model | flagKey = text, errors = Dict.remove "flagKey" model.errors }, Cmd.none, [] )

        VariationInput text ->
            ( { model | variation = text, errors = Dict.remove "variation" model.errors }, Cmd.none, [] )

        EnvMsg inner ->
            Select.update inner model.env
                |> (\( env, cmd ) -> ( { model | env = env }, Cmd.map EnvMsg cmd, [] ))

        Create ->
            if String.isEmpty (String.trim model.flagKey) then
                ( { model | errors = Dict.singleton "flagKey" (Texts.createFailedKey locale) }, Cmd.none, [ FocusOn "rollout-flag" ] )

            else if model.busy then
                ( model, Cmd.none, [] )

            else
                write context
                    { model | busy = True, errors = Dict.empty }
                    "/api/rollouts"
                    (Encode.object
                        [ ( "flagKey", Encode.string (String.trim model.flagKey) )
                        , ( "env", Encode.string (Maybe.withDefault "staging" (Select.value model.env)) )
                        , ( "variation", Encode.string (String.trim model.variation) )
                        ]
                    )
                    answer
                    Created
                    |> (\( next, cmd ) -> ( next, cmd, [] ))

        Created result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, busy = False }
            in
            case result of
                Ok rollout ->
                    let
                        items =
                            model.items ++ [ rollout ]

                        ( dialog, cmd ) =
                            Modal.close settled.dialog
                    in
                    ( { settled | dialog = dialog, items = items, columns = columnsOf items }, Cmd.map DialogMsg cmd, [] )

                Err failure ->
                    if failure.status == 422 then
                        ( { settled | errors = failure.fields }, Cmd.none, Context.refused [ ( "flagKey", "rollout-flag" ), ( "variation", "rollout-variation" ) ] failure )

                    else if failure.status == 409 then
                        ( { settled | errors = Dict.singleton "flagKey" failure.message }, Cmd.none, [ FocusOn "rollout-flag" ] )

                    else
                        ( settled, Cmd.none, failed failure )


canWrite : Context -> Bool
canWrite context =
    Context.can context "flag.write"



-- VIEW


drawerButtons : Context -> Model -> Rollout -> List (Html Msg)
drawerButtons context model rollout =
    let
        locale =
            Settings.locale context.settings

        button name attrs label =
            Button.view ([ Button.id ("rollout-" ++ name), Button.ariaDisabled model.acting, Button.settings context.settings ] ++ attrs) label

        step name =
            case name of
                "pause" ->
                    button name [ Button.secondary, Button.onClick (Act name) ] (Texts.pauseButton locale)

                "resume" ->
                    button name [ Button.primary, Button.onClick (Act name) ] (Texts.resumeButton locale)

                "complete" ->
                    button name [ Button.primary, Button.onClick (Act name) ] (Texts.completeButton locale)

                "rollback" ->
                    button name [ Button.danger, Button.onClick AskRollback ] (Texts.rollbackButton locale)

                _ ->
                    button name [ Button.primary, Button.onClick (Act name) ] (Texts.advanceButton locale rollout.status)
    in
    if canWrite context then
        List.map step (Parts.steps rollout)

    else
        []


footerButtons : Context -> Model -> List (Html Msg)
footerButtons context model =
    (model.open |> Maybe.map (drawerButtons context model) |> Maybe.withDefault [])
        ++ [ Button.view [ Button.secondary, Button.id "rollout-close", Button.onClick CloseDrawer, Button.settings context.settings ] (Texts.close (Settings.locale context.settings)) ]


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseDrawer
        , Drawer.footer (footerButtons context model)
        , Drawer.settings context.settings
        ]
        model.drawer
        (Texts.drawerLabel locale)
        (case model.open of
            Just rollout ->
                Parts.drawerBody context model.detail rollout

            Nothing ->
                []
        )
    , ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (Texts.rollbackMessage locale)
        , ConfirmDialog.confirmLabel (Texts.rollbackButton locale)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.onConfirm ConfirmRollback
        , ConfirmDialog.onCancel CancelRollback
        , ConfirmDialog.settings context.settings
        ]
        model.confirm
        (Texts.rollbackQuestion locale (Maybe.map .flagKey model.open |> Maybe.withDefault ""))
    , Modal.view DialogMsg
        [ Modal.small
        , Modal.onRequestClose CloseCreate
        , Modal.busy model.busy
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "rollout-create-cancel", Button.onClick CloseCreate, Button.settings context.settings ] (Texts.cancel locale)
            , Button.view [ Button.primary, Button.id "rollout-create-save", Button.loading model.busy, Button.onClick Create, Button.settings context.settings ] (Texts.create locale)
            ]
        , Modal.settings context.settings
        ]
        model.dialog
        (Texts.createTitle locale)
        [ Layout.stack [ Layout.gap 3 ]
            [ TextInput.view
                [ TextInput.id "rollout-flag"
                , TextInput.label (Texts.flagKeyLabel locale)
                , TextInput.value model.flagKey
                , TextInput.onInput KeyInput
                , TextInput.errorMaybe (Dict.get "flagKey" model.errors)
                , TextInput.settings context.settings
                ]
            , Select.view EnvMsg
                [ Select.options [ Select.option "staging" (Texts.envName locale "staging"), Select.option "production" (Texts.envName locale "production") ]
                , Select.label (Texts.envLabel locale)
                , Select.settings context.settings
                ]
                model.env
            , TextInput.view
                [ TextInput.id "rollout-variation"
                , TextInput.label (Texts.variationLabel locale)
                , TextInput.value model.variation
                , TextInput.onInput VariationInput
                , TextInput.errorMaybe (Dict.get "variation" model.errors)
                , TextInput.settings context.settings
                ]
            ]
        ]
    ]


boardView : Context -> Model -> List (Html Msg)
boardView context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ Layout.stack [ Layout.gap 3 ]
        ((case model.notice of
            Just text ->
                [ Alert.view [ Alert.tone Theme.Warning, Alert.id "rollouts-notice", Alert.settings context.settings ] text ]

            Nothing ->
                []
         )
            ++ (if canWrite context then
                    []

                else
                    [ Text.caption (Texts.readOnly locale) ]
               )
            ++ [ Html.div [ Attributes.id "rollouts-board-wrap" ]
                    [ Kanban.view BoardMsg
                        [ Kanban.onOpen Open
                        , Kanban.saves
                            (\id ->
                                if Maybe.map Kanban.cardId model.pending == Just id then
                                    model.moveSave

                                else
                                    Remote.NotAsked
                            )
                        , Kanban.onRetrySave RetryMove
                        , Kanban.disabled (not (canWrite context))
                        , Kanban.settings context.settings
                        ]
                        { label = Texts.boardLabel locale
                        , columns = Remote.Loaded (labelled locale model.columns)
                        , columnIds = columnIds
                        , cardIds = cardIds
                        , cardId = .id
                        , title = .flagName
                        , content = Parts.cardContent context
                        }
                        model.board
                    ]
               ]
        )
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        actions =
            if canWrite context then
                [ Button.view [ Button.primary, Button.id "rollout-new", Button.icon Icon.plus, Button.onClick OpenCreate, Button.settings context.settings ] (Texts.newRollout locale) ]

            else
                []
    in
    { header = Ui.pageHeader { title = Texts.rolloutsTitle locale, subtitle = Texts.intro locale, actions = actions }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ] (Remote.map (\_ -> model.items) model.data) (\_ -> boardView context model))
    }
