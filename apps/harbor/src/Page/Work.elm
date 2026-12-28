module Page.Work exposing (Model, Msg, Out(..), decided, enter, init, overlays, target, update, view)

{-| Screen 38, My work (H26): what waits for the person as a work queue. `a` approves the selected item,
`r` opens the form that returns it, `o` opens the record. An item that another person decided
meanwhile stays on screen and says who decided it. Several approvals of one kind can be ticked
(the checkboxes, or `x`) and approved together.
-}

import Api
import Api.Finance as Finance
import Api.Records exposing (Action)
import Api.Work as Work exposing (Item, Outcome)
import Command
import Context exposing (Context)
import Copy
import Copy.Work as T
import Date.Text
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.BulkBar as BulkBar
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toolbar as Toolbar
import Klar.WorkQueue as WorkQueue
import Page.Approval
import Page.InvoiceParts as Parts
import Route
import Set
import Wish exposing (Wish)


type alias Model =
    { items : Remote (List Item)
    , more : Bool
    , queue : WorkQueue.State
    , held : Bool
    , busy : Maybe String
    , done : Maybe String
    , failed : Maybe String
    , outcomes : Dict String Outcome
    , dialog : ConfirmDialog.State
    , results : List Work.BulkLine
    , wish : Wish
    }


type Msg
    = QueueMsg WorkQueue.Msg
    | Got (Result Remote.Problem Work.Answer)
    | Approve String
    | Approved Item (Result Remote.Problem ())
    | GotOutcome String (Result Remote.Problem Outcome)
    | Return String
    | ClearChecked
    | AskAll
    | ApproveAll
    | ApprovedAll (Result Remote.Problem (List Work.BulkLine))
    | CancelAll
    | DialogMsg ConfirmDialog.Msg
    | DismissResults
    | OpenItem String
    | Focused


type Out
    = Stay
    | CloseForm
    | Open String
    | Act Action
    | SignedOut Remote.Problem


type alias Scope =
    String -> String


init : Model
init =
    { items = Remote.NotAsked
    , more = False
    , queue = WorkQueue.init "work-queue"
    , held = False
    , busy = Nothing
    , done = Nothing
    , failed = Nothing
    , outcomes = Dict.empty
    , dialog = ConfirmDialog.init "work-approve-dialog"
    , results = []
    , wish = Wish.first
    }


enter : Scope -> Model -> ( Model, Cmd Msg )
enter scope model =
    ( { model | items = Remote.refresh model.items }, Work.load scope Got )


loaded : Model -> List Item
loaded model =
    Remote.toMaybe model.items |> Maybe.withDefault []


selected : Model -> Maybe String
selected model =
    WorkQueue.selected Ids.string model.queue


find : String -> Model -> Maybe Item
find id model =
    loaded model |> List.filter (\item -> item.id == id) |> List.head


{-| The record a form on this page is about: the selected item and the revision on screen.
-}
target : Model -> Maybe { kind : String, record : String, revision : Int }
target model =
    selected model |> Maybe.andThen (\id -> find id model) |> Maybe.map (\item -> { kind = item.kind, record = item.id, revision = item.revision })


{-| `locked`: a form with input is open, so the selection stays where it is.
-}
update : Bool -> Context -> Scope -> Msg -> Model -> ( Model, Cmd Msg, Out )
update locked ctx scope msg model =
    case msg of
        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner model.queue

                next =
                    { model | queue = queue, held = False }
            in
            if selected next == selected model then
                ( { next | held = model.held }, Cmd.map QueueMsg cmd, Stay )

            else if locked then
                ( { model | held = True }, Cmd.none, Stay )

            else
                ( leaveDecided { next | failed = Nothing }, Cmd.map QueueMsg cmd, CloseForm )

        Got (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, SignedOut failure )

            else
                ( { model | items = Remote.settle model.items (Err failure) }, Cmd.none, Stay )

        Got (Ok answer) ->
            got scope answer model

        Approve id ->
            case ( model.busy, find id model ) of
                ( Nothing, Just item ) ->
                    if canApprove model item && not locked then
                        let
                            ( wish, press ) =
                                Wish.begin item.id item.revision model.wish
                        in
                        ( { model | busy = Just id, wish = wish, done = Nothing, failed = Nothing }
                        , Work.approveItem scope (key ctx model [ item.id ]) (T.approvedReason ctx.locale) { item | revision = press.revision } (Approved item)
                        , CloseForm
                        )

                    else
                        ( model, Cmd.none, Stay )

                _ ->
                    ( model, Cmd.none, Stay )

        Approved item (Ok _) ->
            let
                ( next, cmd ) =
                    goOn scope item.id { model | busy = Nothing, done = Just (T.approved ctx.locale item.number), wish = Wish.next model.wish }
            in
            ( next, cmd, Stay )

        Approved item (Err failure) ->
            let
                next =
                    { model
                        | busy = Nothing
                        , wish = Wish.settle (Err failure) model.wish
                    }
            in
            if Api.endsSession failure then
                ( next, Cmd.none, SignedOut failure )

            else if Remote.kind failure == Remote.conflict then
                -- Somebody was here first: say who, and let the person go on by themselves.
                ( next, Work.outcome scope item.id (GotOutcome item.id), Stay )

            else
                ( { next | failed = Just (Api.message ctx.locale failure) }, Cmd.none, Stay )

        GotOutcome id result ->
            case result of
                Ok outcome ->
                    ( uncheck id { model | outcomes = Dict.insert id outcome model.outcomes }, Cmd.none, Stay )

                Err failure ->
                    ( { model | failed = Just (Api.message ctx.locale failure) }, Cmd.none, Stay )

        Return id ->
            -- The form opens in the detail pane, which a narrow queue shows instead of the list.
            case find id model |> Maybe.andThen (actionOf "reject") of
                Just action ->
                    ( model, Cmd.map QueueMsg (WorkQueue.focusDetail model.queue), Act action )

                Nothing ->
                    ( model, Cmd.none, Stay )

        ClearChecked ->
            ( setChecked [] model, Klar.focus barId Focused, Stay )

        AskAll ->
            ConfirmDialog.open "work-approve-marked" model.dialog
                |> (\( dialog, cmd ) -> ( { model | dialog = dialog, results = [], done = Nothing, wish = Wish.next model.wish }, Cmd.map DialogMsg cmd, Stay ))

        ApproveAll ->
            case marked model of
                (first :: _) as items ->
                    ( { model | dialog = ConfirmDialog.setBusy model.dialog }
                    , Work.approveAll scope (key ctx model [ "all" ]) (T.approvedReason ctx.locale) first.kind items ApprovedAll
                    , Stay
                    )

                [] ->
                    ( model, Cmd.none, Stay )

        ApprovedAll (Ok results) ->
            let
                ( dialog, dialogCmd ) =
                    ConfirmDialog.close model.dialog

                gone =
                    List.filter .done results |> List.map .id

                left =
                    { model
                        | dialog = dialog
                        , results = results
                        , wish = Wish.next model.wish
                        , items = Remote.map (List.filter (\item -> not (List.member item.id gone))) model.items
                    }

                ( next, cmd ) =
                    enter scope (selectSomething (setChecked [] left))
            in
            -- The button that opened the question goes away with the ticks.
            ( next, Cmd.batch [ Cmd.map DialogMsg dialogCmd, cmd, focusQueue next ], CloseForm )

        ApprovedAll (Err failure) ->
            ( { model | dialog = ConfirmDialog.setFailed failure model.dialog }
            , Cmd.none
            , if Api.endsSession failure then
                SignedOut failure

              else
                Stay
            )

        CancelAll ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, Stay )

            else
                ConfirmDialog.close model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Stay ))

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Stay ))

        DismissResults ->
            ( { model | results = [], done = Nothing }, focusQueue model, Stay )

        OpenItem id ->
            ( model, Cmd.none, find id model |> Maybe.map (\item -> Open (Route.href (Route.forRecord ctx.user.actor.org item.kind item.id))) |> Maybe.withDefault Stay )

        Focused ->
            ( model, Cmd.none, Stay )


key : Context -> Model -> List String -> String
key ctx model parts =
    String.join "-" ([ ctx.keySeed, "work" ] ++ parts ++ [ Wish.number model.wish ])


{-| A new answer. The selected item stays where it was when it is no longer in the answer, with who
decided it: it must not vanish under the person's hands.
-}
got : Scope -> Work.Answer -> Model -> ( Model, Cmd Msg, Out )
got scope answer model =
    let
        known id =
            List.any (\item -> item.id == id) answer.items

        vanished =
            selected model
                |> Maybe.andThen (\id -> find id model)
                |> Maybe.andThen
                    (\item ->
                        if known item.id then
                            Nothing

                        else
                            Just item
                    )

        place item =
            loaded model |> List.map .id |> before item.id |> List.length

        items =
            case vanished of
                Just item ->
                    List.take (place item) answer.items ++ item :: List.drop (place item) answer.items

                Nothing ->
                    answer.items

        next =
            { model
                | items = Remote.Loaded items
                , more = answer.more
                , outcomes = Dict.filter (\id _ -> not (known id)) model.outcomes
            }
    in
    ( selectSomething (setChecked (List.filter known (checked model)) next)
    , case vanished of
        Just item ->
            if Dict.member item.id model.outcomes then
                Cmd.none

            else
                Work.outcome scope item.id (GotOutcome item.id)

        Nothing ->
            Cmd.none
    , Stay
    )


before : String -> List String -> List String
before id ids =
    case ids of
        first :: rest ->
            if first == id then
                []

            else
                first :: before id rest

        [] ->
            []


selectSomething : Model -> Model
selectSomething model =
    case selected model |> Maybe.andThen (\id -> find id model) of
        Just _ ->
            model

        Nothing ->
            { model | queue = WorkQueue.setSelected Ids.string (loaded model |> List.head |> Maybe.map .id) model.queue }


{-| The person moved on: an item somebody else decided leaves the queue.
-}
leaveDecided : Model -> Model
leaveDecided model =
    { model | items = Remote.map (List.filter (\item -> not (Dict.member item.id model.outcomes) || Just item.id == selected model)) model.items }


{-| An item is finished: the next one is selected (the one before it after the last), with the
focus on its row so the next key goes to it, and the queue is asked for again.
-}
goOn : Scope -> String -> Model -> ( Model, Cmd Msg )
goOn scope id model =
    let
        ids =
            loaded model |> List.map .id

        after =
            List.drop (List.length (before id ids) + 1) ids |> List.head

        next =
            case after of
                Just _ ->
                    after

                Nothing ->
                    before id ids |> List.reverse |> List.head

        ( asked, cmd ) =
            enter scope
                { model
                    | items = Remote.map (List.filter (\item -> item.id /= id)) model.items
                    , queue = WorkQueue.setSelected Ids.string next model.queue
                }
    in
    ( uncheck id asked, Cmd.batch [ cmd, focusQueue asked ] )


{-| To the row of the selected item; to the queue itself when nothing is left.
-}
focusQueue : Model -> Cmd Msg
focusQueue model =
    Cmd.map QueueMsg (WorkQueue.focusSelected model.queue)


{-| The ids of the ticked items on screen.
-}
checked : Model -> List String
checked model =
    WorkQueue.checkedIds Ids.string (List.map .id (loaded model)) model.queue


setChecked : List String -> Model -> Model
setChecked ids model =
    { model | queue = WorkQueue.setCheckedIds Ids.string ids model.queue }


uncheck : String -> Model -> Model
uncheck id model =
    setChecked (List.filter ((/=) id) (checked model)) model


{-| A form of the selected item (return it, start a task) is saved: on to the next item.
-}
decided : Scope -> Model -> ( Model, Cmd Msg )
decided scope model =
    case selected model of
        Just id ->
            goOn scope id { model | done = Nothing }

        Nothing ->
            enter scope model


isApproval : Item -> Bool
isApproval item =
    item.why == "approve"


canApprove : Model -> Item -> Bool
canApprove model item =
    isApproval item && not (Dict.member item.id model.outcomes)


{-| The ticked items that can be approved.
-}
marked : Model -> List Item
marked model =
    let
        ids =
            checked model
    in
    loaded model |> List.filter (\item -> List.member item.id ids && canApprove model item)


{-| `shortcuts` is the application's list, so that the rows leave `g o` to it.
-}
view : Context -> (Msg -> msg) -> Parts.Config msg -> List (Shortcut.Shortcut any) -> Model -> Html msg
view ctx toMsg config shortcuts model =
    let
        locale =
            ctx.locale

        severalToApprove =
            List.any isApproval (loaded model)
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (T.work locale), PageHeader.subtitle (T.intro locale) ]
        , notices ctx toMsg model
        , if severalToApprove then
            checkedBar ctx toMsg model

          else
            Html.text ""
        , WorkQueue.view (QueueMsg >> toMsg)
            ([ WorkQueue.searchable
             , WorkQueue.settings ctx.settings
             , WorkQueue.onRetry config.refresh
             , WorkQueue.emptyState [ EmptyState.icon Icon.checkCircle, EmptyState.title (T.empty locale) ]
             , WorkQueue.meta (meta ctx model)
             , WorkQueue.appShortcuts shortcuts
             , WorkQueue.onKey
                [ { keys = Shortcut.char 'a', label = T.approve locale, onPress = Approve >> toMsg }
                , { keys = Shortcut.char 'r', label = T.reject locale, onPress = Return >> toMsg }
                , { keys = Shortcut.char 'o', label = T.open locale, onPress = OpenItem >> toMsg }
                ]
             ]
                ++ (if severalToApprove then
                        [ WorkQueue.selectable ]

                    else
                        []
                   )
            )
            { label = T.queue locale
            , items = model.items
            , ids = Ids.string
            , id = .id
            , title = name
            , summary = \item -> T.why locale item.why ++ " · " ++ firstOf item.party item.title
            , detail = detail ctx toMsg config model
            }
            model.queue
        , if model.more then
            Text.caption (T.more locale)

          else
            Html.text ""
        ]


name : Item -> String
name item =
    firstOf item.number item.title


firstOf : String -> String -> String
firstOf a b =
    if a == "" then
        b

    else
        a


money : Locale -> Item -> String
money locale item =
    Money.toString locale (Finance.money item.currency item.amount)


meta : Context -> Model -> Item -> List { text : String, tone : Maybe Theme.Tone }
meta ctx model item =
    List.concat
        [ [ { text = Copy.kind ctx.locale item.kind, tone = Nothing } ]
        , if item.amount == 0 then
            []

          else
            [ { text = money ctx.locale item, tone = Nothing } ]
        , [ { text = T.age ctx.locale item.age
            , tone =
                if item.age > 3 then
                    Just Theme.Warning

                else
                    Nothing
            }
          ]
        , if Dict.member item.id model.outcomes then
            [ { text = T.decided ctx.locale, tone = Just Theme.Warning } ]

          else
            []
        ]


{-| What a key or a button led to. Above the queue, where it is seen also when a narrow queue shows the
list alone.
-}
notices : Context -> (Msg -> msg) -> Model -> Html msg
notices ctx toMsg model =
    let
        refused =
            List.filter (.done >> not) model.results
    in
    if model.held then
        Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.id "work-held", Alert.settings ctx.settings ] (T.formOpen ctx.locale)

    else if model.failed /= Nothing then
        Alert.view [ Alert.tone Theme.Danger, Alert.id "work-failed", Alert.settings ctx.settings ] (Maybe.withDefault "" model.failed)

    else if not (List.isEmpty model.results) then
        Alert.view
            [ Alert.tone
                (if List.isEmpty refused then
                    Theme.Success

                 else
                    Theme.Warning
                )
            , Alert.id "work-results"
            , Alert.polite
            , Alert.onDismiss (toMsg DismissResults)
            , Alert.settings ctx.settings
            ]
            (T.results ctx.locale { done = List.length model.results - List.length refused, refused = List.length refused }
                :: List.map (\line -> line.title ++ ": " ++ line.reason) refused
                |> String.join ". "
            )

    else
        case model.done of
            Just text ->
                Alert.view [ Alert.tone Theme.Success, Alert.id "work-done", Alert.polite, Alert.onDismiss (toMsg DismissResults), Alert.settings ctx.settings ] text

            Nothing ->
                Html.text ""


barId : String
barId =
    "work-bulk"


{-| The ticked items: the sum, and one decision for all of them when they are approvals of one kind.
-}
checkedBar : Context -> (Msg -> msg) -> Model -> Html msg
checkedBar ctx toMsg model =
    let
        items =
            marked model

        count =
            List.length (checked model)

        oneKind =
            List.map .kind items |> Set.fromList |> Set.size |> (==) 1

        -- Tasks in the queue can be ticked too; they are not approved.
        obstacle =
            if List.length items < count then
                Just (T.onlyApprovals ctx.locale)

            else if count > 0 && not oneKind then
                Just (T.oneKind ctx.locale)

            else
                Nothing
    in
    BulkBar.view [ BulkBar.id barId, BulkBar.settings ctx.settings ]
        { toolbar = Toolbar.view [ Toolbar.ariaLabel (T.approveMarked ctx.locale) ] [ Toolbar.label (T.mark ctx.locale) ]
        , selected = count
        , onClear = toMsg ClearChecked
        }
        [ Button.view
            [ Button.primary
            , Button.id "work-approve-marked"
            , Button.disabled (obstacle /= Nothing)
            , Button.onClick (toMsg AskAll)
            , Button.settings ctx.settings
            ]
            (T.approveMarked ctx.locale)
        , Text.caption (obstacle |> Maybe.withDefault (total ctx.locale items))
        ]


{-| The sum per currency: "NOK 12 000.00 + EUR 300.00".
-}
total : Locale -> List Item -> String
total locale items =
    List.map .currency items
        |> Set.fromList
        |> Set.toList
        |> List.map
            (\currency ->
                List.filter (\item -> item.currency == currency) items |> List.map .amount |> List.sum |> Finance.money currency |> Money.toString locale
            )
        |> String.join " + "


actionOf : String -> Item -> Maybe Action
actionOf id item =
    List.filter (\action -> action.id == id) item.actions |> List.head


detail : Context -> (Msg -> msg) -> Parts.Config msg -> Model -> Item -> Html msg
detail ctx toMsg config model item =
    let
        locale =
            ctx.locale

        outcome =
            Dict.get item.id model.outcomes
    in
    Layout.stack [ Layout.gap 4 ]
        [ Text.heading (item.title |> orNumber item.number)
        , case outcome of
            Just decision ->
                Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.id "work-decided", Alert.settings ctx.settings ]
                    (T.alreadyDecided locale { by = decision.by, action = decision.action, at = Date.posixFromIso decision.at |> Maybe.map (Settings.dateTime ctx.settings) |> Maybe.withDefault decision.at })

            Nothing ->
                Html.text ""
        , Layout.row [ Layout.gap 2, Layout.wrap ]
            ((if outcome /= Nothing then
                []

              else
                List.map (actionButton ctx toMsg config model item) item.actions
             )
                ++ [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.forRecord ctx.user.actor.org item.kind item.id))) (T.open locale) ]
            )
        , config.editor
        , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
            (List.filterMap identity
                [ Just (DescriptionList.text (T.reason locale) (T.why locale item.why))
                , fact (T.party locale) item.party
                , if item.amount == 0 then
                    Nothing

                  else
                    fact (T.amount locale) (money locale item)
                , fact (T.due locale) (Date.Text.short locale item.due)
                , fact (T.waited locale) (T.age locale item.age)
                ]
            )
        , item.approval |> Maybe.map (Page.Approval.view ctx) |> Maybe.withDefault (Html.text "")
        ]


orNumber : String -> String -> String
orNumber number title =
    if number == "" || String.contains number title then
        title

    else
        number ++ " · " ++ title


fact : String -> String -> Maybe (DescriptionList.Item msg)
fact label value =
    if value == "" then
        Nothing

    else
        Just (DescriptionList.text label value)


{-| Approve is one press; every other action opens the server's own form under the buttons.
-}
actionButton : Context -> (Msg -> msg) -> Parts.Config msg -> Model -> Item -> Action -> Html msg
actionButton ctx toMsg config model item action =
    Button.view
        ((if action.id == "approve" then
            [ Button.primary, Button.loading (model.busy == Just item.id), Button.onClick (toMsg (Approve item.id)) ]

          else
            [ Button.secondary, Button.onClick (config.command (Command.OpenAction action)) ]
         )
            ++ [ Button.id ("work-" ++ action.id), Button.disabled config.blocked, Button.settings ctx.settings ]
        )
        action.label


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        items =
            marked model
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.message (T.approveAsk ctx.locale (List.length items) (total ctx.locale items))
        , ConfirmDialog.consequences (List.map (\item -> name item ++ ", " ++ item.party ++ ": " ++ money ctx.locale item) items)
        , ConfirmDialog.confirmLabel (T.approveMarked ctx.locale)
        , ConfirmDialog.onConfirm ApproveAll
        , ConfirmDialog.onCancel CancelAll
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (T.approveMarked ctx.locale)
    ]
