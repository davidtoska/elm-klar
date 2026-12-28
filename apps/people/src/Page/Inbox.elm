module Page.Inbox exposing (Model, Msg, init, overlays, refresh, update, view)

{-| The Inbox (screen 3): what waits for the signed-in person, one request at a time in a
`WorkQueue`. On the selected line `a` approves (or marks a follow-up as done), `x` rejects
(a reason is required; a follow-up has no such key), `u` takes the last one back and `e` opens it; the next line is selected after a
decision. What was done stands above the queue with an Undo, and not in a toast: on a phone a
toast lies over the buttons of the next request. The keys work only while the queue has
focus and are listed under it.
-}

import Api
import Api.Inbox as Inbox exposing (Item)
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Shortcut as Shortcut
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.WorkQueue as WorkQueue
import Page.Deputy as Deputy
import Palette
import Route
import Ui
import Ui.Inbox


type alias Model =
    { items : Remote (List Item)
    , total : Int
    , queue : WorkQueue.State
    , rejectDialog : ConfirmDialog.State
    , rejectText : String
    , rejecting : Maybe Item
    , note : String
    , said : Maybe ( Kind, Item )
    , busy : Bool
    , notice : Maybe String
    , lastDecided : Maybe Item
    , selectNext : Maybe String
    , refocus : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = GotInbox (Result Remote.Problem ( List Item, Int ))
    | QueueMsg WorkQueue.Msg
    | Approve String
    | OpenReject String
    | NoteText String
    | RejectDialogMsg ConfirmDialog.Msg
    | RejectText String
    | ConfirmReject
    | CloseReject
    | UndoLast
    | Wrote Kind Item (KlarApi.Reply ())
    | Open String
    | DismissSaid
    | NoOp
    | Reload
    | DismissNotice


type Kind
    = Approved
    | Rejected
    | Undone
    | Completed


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { items = Remote.Loading
      , total = 0
      , queue = WorkQueue.init "inbox-queue"
      , rejectDialog = ConfirmDialog.init "inbox-reject-dialog" |> ConfirmDialog.setInitialFocus [ "inbox-reject-reason" ]
      , rejectText = ""
      , rejecting = Nothing
      , note = ""
      , said = Nothing
      , busy = False
      , notice = Nothing
      , lastDecided = Nothing
      , selectNext = Nothing
      , refocus = False
      , keys = Context.keys ctx "inbox"
      }
    , load ctx
    )


load : Context -> Cmd Msg
load ctx =
    Api.get (Ui.lang ctx) "/api/inbox?pageSize=100" Inbox.inboxDecoder GotInbox



-- Update


{-| The ticker saw a change: the queue asks again and keeps its lines while it waits.
-}
refresh : Context -> Model -> ( Model, Cmd Msg )
refresh ctx model =
    ( { model | items = Remote.refresh model.items }, load ctx )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        GotInbox result ->
            case result of
                Ok ( items, total ) ->
                    let
                        loaded =
                            { model | items = Remote.Loaded items, total = total, busy = False }

                        wanted =
                            case model.selectNext of
                                Just id ->
                                    Just id

                                Nothing ->
                                    WorkQueue.selected Ids.string model.queue

                        target =
                            case List.filter (\i -> Just i.key == wanted) items of
                                found :: _ ->
                                    Just found.key

                                [] ->
                                    List.head items |> Maybe.map .key

                        queue =
                            WorkQueue.setSelected Ids.string target model.queue
                    in
                    ( { loaded | selectNext = Nothing, refocus = False, queue = queue }
                    , if model.refocus && List.isEmpty items then
                        Klar.focus saidId NoOp

                      else if model.refocus then
                        Cmd.map QueueMsg (WorkQueue.focusSelected queue)

                      else
                        Cmd.none
                    , [ InboxChanged total ]
                    )

                Err failure ->
                    ( { model | items = Remote.settle model.items (Err failure), busy = False }, Cmd.none, endOf result )

        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner model.queue
            in
            ( { model
                | queue = queue
                , note =
                    if WorkQueue.selected Ids.string queue == WorkQueue.selected Ids.string model.queue then
                        model.note

                    else
                        ""
              }
            , Cmd.map QueueMsg cmd
            , []
            )

        Approve key ->
            case ( model.busy, itemOf key model ) of
                ( False, Just item ) ->
                    if Ui.Inbox.isDecision item then
                        write ctx Approved item (Inbox.decisionPath item) [ ( "approve", E.bool True ), ( "comment", E.string "" ) ] model

                    else
                        write ctx Completed item (Inbox.decisionPath item) [ ( "note", E.string (String.trim model.note) ) ] model

                _ ->
                    ( model, Cmd.none, [] )

        OpenReject key ->
            case itemOf key model |> Maybe.andThen onlyDecision of
                Just item ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.open "inbox-reject" model.rejectDialog
                    in
                    -- the line as it was when the dialog opened: "try again" in it is the same rejection,
                    -- also when the line has left the queue meanwhile
                    ( { model | rejectDialog = dialog, rejectText = "", rejecting = Just item }, Cmd.map RejectDialogMsg cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        NoteText text ->
            ( { model | note = text }, Cmd.none, [] )

        RejectDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.rejectDialog
            in
            ( { model | rejectDialog = dialog }, Cmd.map RejectDialogMsg cmd, [] )

        RejectText text ->
            ( { model | rejectText = text }, Cmd.none, [] )

        ConfirmReject ->
            case model.rejecting of
                Just item ->
                    write ctx Rejected item (Inbox.decisionPath item) [ ( "approve", E.bool False ), ( "comment", E.string (String.trim model.rejectText) ) ] { model | rejectDialog = ConfirmDialog.setBusy model.rejectDialog }

                Nothing ->
                    ( model, Cmd.none, [] )

        CloseReject ->
            if ConfirmDialog.isBusy model.rejectDialog then
                ( model, Cmd.none, [] )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.rejectDialog
                in
                ( { model | rejectDialog = dialog }, Cmd.map RejectDialogMsg cmd, [] )

        UndoLast ->
            case ( model.busy, model.lastDecided |> Maybe.andThen (\item -> Inbox.revokePath item |> Maybe.map (Tuple.pair item)) ) of
                ( False, Just ( item, url ) ) ->
                    write ctx Undone item url [] { model | lastDecided = Nothing, selectNext = Just item.key }

                _ ->
                    ( model, Cmd.none, [] )

        Wrote kind item reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok () ->
                    let
                        ( dialog, dialogCmd ) =
                            ConfirmDialog.close model.rejectDialog
                    in
                    ( { model | keys = keys, rejectDialog = dialog, said = Just ( kind, item ), lastDecided = lastOf kind item, notice = Nothing, note = "", refocus = True }
                    , Cmd.batch [ Cmd.map RejectDialogMsg dialogCmd, load ctx ]
                    , []
                    )

                Err failure ->
                    ( { model
                        | keys = keys
                        , busy = False
                        , selectNext = Nothing
                        , said = Nothing
                        , rejectDialog =
                            if kind == Rejected then
                                ConfirmDialog.setFailed failure model.rejectDialog

                            else
                                model.rejectDialog
                        , notice =
                            if kind == Rejected then
                                Nothing

                            else
                                Just (Ui.explain (Ui.lang ctx) failure)
                      }
                      -- it may have gone through, or somebody else was first: the lines as they are now
                    , if Ui.expired result then
                        Cmd.none

                      else
                        load ctx
                    , endOf result
                    )

        Open key ->
            ( model, itemOf key model |> Maybe.map (Ui.Inbox.route >> Route.href >> Nav.pushUrl ctx.key) |> Maybe.withDefault Cmd.none, [] )

        DismissSaid ->
            ( { model | said = Nothing }, Cmd.map QueueMsg (WorkQueue.focusSelected model.queue), [] )

        NoOp ->
            ( model, Cmd.none, [] )

        Reload ->
            ( { model | items = Remote.Loading }, load ctx, [] )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, [] )


endOf : Result Remote.Problem a -> List Out
endOf result =
    if Ui.expired result then
        [ SessionEnded ]

    else
        []


itemOf : String -> Model -> Maybe Item
itemOf key model =
    Remote.toMaybe model.items |> Maybe.withDefault [] |> List.filter (\i -> i.key == key) |> List.head


onlyDecision : Item -> Maybe Item
onlyDecision item =
    if Ui.Inbox.isDecision item then
        Just item

    else
        Nothing


lastOf : Kind -> Item -> Maybe Item
lastOf kind item =
    if kind == Undone then
        Nothing

    else
        Just item


saidId : String
saidId =
    "inbox-said"


{-| What the last decision did, with the way back. The region stays on the page, so a screen
reader hears the text that comes into it.
-}
saidView : Context -> Model -> Html Msg
saidView ctx model =
    Html.div [ Attr.id saidId, Attr.tabindex -1, Attr.attribute "aria-live" "polite" ]
        (case model.said of
            Just ( kind, item ) ->
                [ Alert.view
                    ([ Alert.tone
                        (if kind == Approved || kind == Completed then
                            Theme.Success

                         else
                            Theme.Info
                        )
                     , Alert.polite
                     , Alert.compact
                     , Alert.onDismiss DismissSaid
                     , Alert.settings ctx.settings
                     ]
                        ++ (if (kind == Approved || kind == Completed) && Inbox.revokePath item /= Nothing then
                                [ Alert.actions [ Button.view [ Button.secondary, Button.small, Button.id "inbox-undo", Button.icon Icon.undo, Button.loading model.busy, Button.onClick UndoLast, Button.settings ctx.settings ] (Ui.pick ctx "Angre" "Undo") ] ]

                            else
                                []
                           )
                    )
                    (saidText ctx kind item ++ " " ++ Ui.Inbox.title ctx item)
                ]

            Nothing ->
                []
        )


saidText : Context -> Kind -> Item -> String
saidText ctx kind item =
    case kind of
        Approved ->
            Ui.pick ctx "Godkjent." "Approved."

        Completed ->
            Ui.pick ctx "Oppfølgingen er merket som gjort." "The follow-up is marked as done."

        Rejected ->
            Ui.pick ctx "Avslått." "Rejected."

        Undone ->
            if Ui.Inbox.isDecision item then
                Ui.pick ctx "Avgjørelsen er trukket tilbake." "Decision undone."

            else
                Ui.pick ctx "Oppfølgingen er åpen igjen." "The follow-up is open again."


{-| The decision is sent now and the line after the decided one is selected when the
refreshed queue comes. The body says what the line was when it was drawn: the same press on the same
line is the same write, and on a line that came back it is another one.
-}
write : Context -> Kind -> Item -> String -> List ( String, E.Value ) -> Model -> ( Model, Cmd Msg, List Out )
write ctx kind item url fields model =
    let
        ( keys, cmd ) =
            Api.write (Ui.lang ctx)
                { method = "POST", url = url, body = Just (E.object (fields ++ [ ( "event", E.int item.event ) ])) }
                (D.succeed ())
                (Wrote kind item)
                model.keys

        next =
            if kind == Undone then
                Just item.key

            else
                nextAfter item.key (Remote.toMaybe model.items |> Maybe.withDefault [])
    in
    ( { model | keys = keys, busy = True, selectNext = next }, cmd, [] )


nextAfter : String -> List Item -> Maybe String
nextAfter key items =
    let
        keys =
            List.map .key items

        after =
            keys |> List.drop 1 |> List.map2 Tuple.pair keys |> List.filter (\( here, _ ) -> here == key) |> List.head |> Maybe.map Tuple.second
    in
    case after of
        Just next ->
            Just next

        Nothing ->
            keys |> List.filter (\k -> k /= key) |> List.reverse |> List.head



-- View


view : Context -> Model -> Html Msg
view ctx model =
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title (Ui.pick ctx "Innboks" "Inbox")
            , PageHeader.subtitle (Ui.pick ctx (String.fromInt model.total ++ " venter på deg") (String.fromInt model.total ++ " waiting for you"))
            ]
            :: (case model.notice of
                    Just text ->
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] text ]

                    Nothing ->
                        []
               )
            ++ [ saidView ctx model, queueList ctx model ]
        )


queueList : Context -> Model -> Html Msg
queueList ctx model =
    let
        -- The keys fit the chosen line: a follow-up is marked as done, not approved or rejected.
        decides =
            WorkQueue.selected Ids.string model.queue
                |> Maybe.andThen (\key -> itemOf key model)
                |> Maybe.map Ui.Inbox.isDecision
                |> Maybe.withDefault True
    in
    WorkQueue.view QueueMsg
        [ WorkQueue.settings ctx.settings
        , WorkQueue.onRetry Reload
        , WorkQueue.totalCount model.total
        , WorkQueue.appShortcuts (Palette.shortcuts (Ui.lang ctx) ctx.me.permissions { palette = (), help = (), search = (), go = \_ -> () })
        , WorkQueue.emptyState
            [ EmptyState.icon Icon.check
            , EmptyState.title (Ui.pick ctx "Ingenting venter på deg" "Nothing is waiting for you")
            , EmptyState.description
                (Ui.pick ctx "Søknader, forslag og oppfølginger du skal ta stilling til, kommer hit." "Requests, proposals and follow-ups that need you arrive here."
                    ++ (if Deputy.offered ctx then
                            Ui.pick ctx " Mens du er borte, kan en stedfortreder ta dem." " While you are away, a deputy can take them."

                        else
                            ""
                       )
                )
            , EmptyState.actions
                (if Deputy.offered ctx then
                    [ Button.view [ Button.secondary, Button.href (Link.internal (Route.href Route.Settings)), Button.settings ctx.settings ] (Ui.pick ctx "Velg stedfortreder" "Choose a deputy") ]

                 else
                    []
                )
            ]
        , WorkQueue.meta (\i -> [ { text = Ui.Inbox.meta ctx i, tone = Nothing } ])
        , WorkQueue.onKey
            ((if decides then
                [ { keys = Shortcut.char 'a', label = Ui.pick ctx "Godkjenn" "Approve", onPress = Approve }
                , { keys = Shortcut.char 'x', label = Ui.pick ctx "Avslå" "Reject", onPress = OpenReject }
                ]

              else
                [ { keys = Shortcut.char 'a', label = Ui.pick ctx "Merk som gjort" "Mark as done", onPress = Approve } ]
             )
                ++ [ { keys = Shortcut.char 'u', label = Ui.pick ctx "Angre det siste jeg gjorde" "Undo my last decision", onPress = \_ -> UndoLast }
                   , { keys = Shortcut.char 'e', label = Ui.pick ctx "Åpne" "Open", onPress = Open }
                   ]
            )
        ]
        { label = Ui.pick ctx "Venter på deg" "Waiting for you"
        , items = model.items
        , ids = Ids.string
        , id = .key
        , title = Ui.Inbox.title ctx
        , summary = Ui.Inbox.summary ctx
        , detail = detail ctx model
        }
        model.queue


detail : Context -> Model -> Item -> Html Msg
detail ctx model i =
    let
        open =
            Button.view [ Button.ghost, Button.id "inbox-open", Button.href (Link.internal (Route.href (Ui.Inbox.route i))), Button.settings ctx.settings ] (Ui.pick ctx "Åpne" "Open")
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.Inbox.facts ctx i
            ++ (if Ui.Inbox.isDecision i then
                    [ Layout.row [ Layout.gap 3 ]
                        [ Button.view [ Button.primary, Button.id "inbox-approve", Button.icon Icon.check, Button.loading model.busy, Button.onClick (Approve i.key), Button.settings ctx.settings ] (Ui.pick ctx "Godkjenn" "Approve")
                        , Button.view [ Button.secondary, Button.id "inbox-reject", Button.onClick (OpenReject i.key), Button.settings ctx.settings ] (Ui.pick ctx "Avslå" "Reject")
                        , open
                        ]
                    ]

                else
                    [ TextArea.view
                        [ TextArea.label (Ui.pick ctx "Notat (valgfritt)" "Note (optional)")
                        , TextArea.id "inbox-note"
                        , TextArea.value model.note
                        , TextArea.onInput NoteText
                        , TextArea.rows 2
                        , TextArea.maxLength 500
                        , TextArea.settings ctx.settings
                        ]
                    , Layout.row [ Layout.gap 3 ]
                        [ Button.view [ Button.primary, Button.id "inbox-done", Button.icon Icon.check, Button.loading model.busy, Button.onClick (Approve i.key), Button.settings ctx.settings ] (Ui.pick ctx "Merk som gjort" "Mark as done")
                        , open
                        ]
                    ]
               )
        )



-- Dialogs


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ ConfirmDialog.view RejectDialogMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.body
            [ TextArea.view
                [ TextArea.label (Ui.pick ctx "Begrunnelse" "Reason")
                , TextArea.id "inbox-reject-reason"
                , TextArea.value model.rejectText
                , TextArea.onInput RejectText
                , TextArea.rows 3
                , TextArea.required
                , TextArea.settings ctx.settings
                ]
            ]
        , ConfirmDialog.confirmLabel (Ui.pick ctx "Avslå" "Reject")
        , ConfirmDialog.confirmDisabled (String.trim model.rejectText == "")
        , ConfirmDialog.onConfirm ConfirmReject
        , ConfirmDialog.onCancel CloseReject
        , ConfirmDialog.settings ctx.settings
        ]
        model.rejectDialog
        (Ui.pick ctx "Avslå?" "Reject the request?")
    ]
