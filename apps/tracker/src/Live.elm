module Live exposing
    ( Event(..)
    , Model
    , Msg(..)
    , askNow
    , bell
    , blank
    , center
    , clearStale
    , init
    , mark
    , markStale
    , reload
    , subscriptions
    , update
    )

{-| The company moving while the tab is open (COMMON 1.17): the poll of `GET /api/changes` every
ten seconds while the tab is visible, the "Live" mark that pauses it, and the notifications of the
signed-in person, shown by the bell (a `Popover`) and by the Inbox page. A change is handed to Main
as an `Event`; Main decides what to refresh, so a page never loses focus or a draft.
-}

import Api
import Api.Live as Wire exposing (Changes, Inbox, Item)
import Browser.Events
import Copy.Failure
import Copy.Live as Text
import Html exposing (Html)
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.NotificationCenter as Center
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Time


{-| An item is read or gone on the screen at once. `said` is what the server has said, for when it did not
hear of it, and `markFailed` is why, until the next one. When the answer was lost (`isLost`), an inbox that is
read afterwards settles it.
-}
type alias Model =
    { since : Maybe Int
    , unread : Int
    , untriaged : Int
    , paused : Bool
    , visible : Bool
    , asking : Bool
    , failing : Bool
    , items : Remote (List Item)
    , unreadOnly : Bool
    , bell : Popover.State
    , announce : Bool
    , stale : Bool
    , said : Maybe Inbox
    , markFailed : Maybe Remote.Problem
    , keys : KlarApi.Keys
    }


type Msg
    = Tick Time.Posix
    | VisibilityChanged Browser.Events.Visibility
    | Polled (Result Remote.Problem Changes)
    | Loaded Bool (Result Remote.Problem Inbox)
    | TogglePause
    | BellMsg Popover.Msg
    | UnreadOnly Bool
    | OpenItem Int
    | ReadItems (List Int)
    | ReadItem String Int
    | DismissItem String Int
    | NoOp
    | Marked (KlarApi.Reply Int)
    | Retry


{-| What Main does about it: refresh the pages the named entities touch, show a sentence in a toast,
open an issue, or sign out.
-}
type Event
    = Changed (List String)
    | Announce String
    | OpenIssue String
    | Expired


{-| The model before anyone is signed in: nothing asked. The seed is another one at every sign-in, so that no
two sessions of this page send the same key.
-}
blank : String -> Model
blank seed =
    { since = Nothing
    , unread = 0
    , untriaged = 0
    , paused = False
    , visible = True
    , asking = False
    , failing = False
    , items = Remote.Loading
    , unreadOnly = False
    , bell = Popover.init "bell"
    , announce = False
    , stale = False
    , said = Nothing
    , markFailed = Nothing
    , keys = KlarApi.keys seed
    }


init : String -> ( Model, Cmd Msg )
init seed =
    ( blank seed, Cmd.batch [ poll Nothing, loadItems False ] )


askNow : Model -> Cmd Msg
askNow model =
    poll model.since


markStale : Model -> Model
markStale model =
    { model | stale = True }


clearStale : Model -> Model
clearStale model =
    { model | stale = False }


{-| Ask for the notifications again (entering the Inbox).
-}
reload : Model -> ( Model, Cmd Msg )
reload model =
    ( { model | items = Remote.refresh model.items }, loadItems False )


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ if model.paused || not model.visible then
            Sub.none

          else
            Time.every 10000 Tick
        , Browser.Events.onVisibilityChange VisibilityChanged
        ]


poll : Maybe Int -> Cmd Msg
poll since =
    Api.get ("changes?since=" ++ String.fromInt (Maybe.withDefault 0 since)) Wire.changesDecoder Polled


loadItems : Bool -> Cmd Msg
loadItems announce =
    Api.get "notifications" Wire.inboxDecoder (Loaded announce)


expired : Remote.Problem -> List Event
expired problem =
    if KlarApi.sessionEnded problem then
        [ Expired ]

    else
        []


update : Locale -> Msg -> Model -> ( Model, Cmd Msg, List Event )
update l msg model =
    case msg of
        Tick _ ->
            if model.asking || model.paused || not model.visible then
                ( model, Cmd.none, [] )

            else
                ( { model | asking = True }, poll model.since, [] )

        VisibilityChanged visibility ->
            let
                visible =
                    visibility == Browser.Events.Visible
            in
            -- Coming back to the tab asks at once instead of waiting for the next tick.
            if visible && not model.paused && not model.asking then
                ( { model | visible = True, asking = True }, poll model.since, [] )

            else
                ( { model | visible = visible }, Cmd.none, [] )

        Polled (Err problem) ->
            -- The next tick asks again; until an answer comes the mark says that the page is not kept fresh.
            ( { model | asking = False, failing = True }, Cmd.none, expired problem )

        Polled (Ok changes) ->
            let
                moved =
                    { model | asking = False, failing = False, since = Just changes.latest, unread = changes.unread, untriaged = changes.untriaged }

                news =
                    changes.unread > model.unread && model.since /= Nothing

                notified =
                    changes.unread /= model.unread || List.member "notification" changes.entities
            in
            ( { moved | announce = news }
            , if notified then
                loadItems news

              else
                Cmd.none
            , if model.since /= Nothing && not (List.isEmpty changes.entities) then
                [ Changed changes.entities ]

              else
                []
            )

        Loaded announce (Ok inbox) ->
            let
                newest =
                    List.head (List.filter (\item -> item.unread > 0 && item.kind == "mention") inbox.items)
            in
            ( { model
                | items = Remote.settle model.items (Ok inbox.items)
                , unread = inbox.unread
                , said = Just inbox
                , markFailed =
                    if Maybe.map isLost model.markFailed == Just True then
                        Nothing

                    else
                        model.markFailed
              }
            , Cmd.none
            , case ( announce, newest ) of
                ( True, Just item ) ->
                    [ Announce (itemSentence l item) ]

                _ ->
                    []
            )

        Loaded _ (Err problem) ->
            ( { model | items = Remote.settle model.items (Err problem) }, Cmd.none, expired problem )

        TogglePause ->
            if model.paused then
                ( { model | paused = False, asking = True }, poll model.since, [] )

            else
                ( { model | paused = True }, Cmd.none, [] )

        BellMsg inner ->
            let
                ( bellState, cmd ) =
                    Popover.update inner model.bell

                wasOpen =
                    Popover.isOpen model.bell
            in
            ( { model | bell = bellState, items = refreshIf (not wasOpen && Popover.isOpen bellState) model.items }
            , Cmd.batch [ Cmd.map BellMsg cmd, ifOpened (not wasOpen && Popover.isOpen bellState) ]
            , []
            )

        UnreadOnly flag ->
            ( { model | unreadOnly = flag }, Cmd.none, [] )

        OpenItem id ->
            case List.filter (\item -> Wire.itemKey item == id) (Remote.withDefault [] model.items) of
                item :: _ ->
                    let
                        ( next, cmd ) =
                            markRead (read [ id ] model) [ id ]

                        ( closed, closeCmd ) =
                            Popover.close next.bell
                    in
                    ( { next | bell = closed }, Cmd.batch [ cmd, Cmd.map BellMsg closeCmd ], [ OpenIssue item.key ] )

                [] ->
                    ( model, Cmd.none, [] )

        ReadItems ids ->
            let
                ( next, cmd ) =
                    markRead (read ids model) ids
            in
            ( next, cmd, [] )

        ReadItem list id ->
            let
                ( next, cmd ) =
                    markRead (read [ id ] model) [ id ]
            in
            -- The button goes away with what it did, here and below: the keyboard goes to the list it was in.
            ( next, Cmd.batch [ cmd, Klar.focus list NoOp ], [] )

        DismissItem list id ->
            let
                ( next, cmd ) =
                    send "dismiss" [ id ] { model | items = Remote.map (List.filter (\item -> Wire.itemKey item /= id)) model.items }
            in
            ( next, Cmd.batch [ cmd, Klar.focus list NoOp ], [] )

        NoOp ->
            ( model, Cmd.none, [] )

        Marked reply ->
            case Api.settle reply model of
                ( settled, Ok unread ) ->
                    ( { settled | unread = unread, said = Remote.toMaybe settled.items |> Maybe.map (\items -> { items = items, unread = unread }) }, Cmd.none, [] )

                ( settled, Err problem ) ->
                    -- no failed read: the inbox is as good as it was before
                    ( unmarked { settled | markFailed = Just problem }, Cmd.none, expired problem )

        Retry ->
            ( { model | items = Remote.refresh model.items }, loadItems False, [] )


{-| The answer never came, so the mark may have gone through.
-}
isLost : Remote.Problem -> Bool
isLost problem =
    List.member (Remote.kind problem) [ Remote.network, Remote.timeout ]


{-| The inbox as the server last said it was.
-}
unmarked : Model -> Model
unmarked model =
    case model.said of
        Just inbox ->
            { model | items = Remote.map (\_ -> inbox.items) model.items, unread = inbox.unread }

        Nothing ->
            model


refreshIf : Bool -> Remote a -> Remote a
refreshIf opened items =
    if opened then
        Remote.refresh items

    else
        items


ifOpened : Bool -> Cmd Msg
ifOpened opened =
    if opened then
        loadItems False

    else
        Cmd.none


{-| Mark the items with these keys read at once on the screen, lowering the count by the same number.
-}
read : List Int -> Model -> Model
read ids model =
    let
        lowered =
            Remote.map (List.map (\item -> { item | unread = markedUnread ids item })) model.items

        was =
            List.length (List.filter (\item -> item.unread > 0) (Remote.withDefault [] model.items))

        now =
            List.length (List.filter (\item -> item.unread > 0) (Remote.withDefault [] lowered))
    in
    { model | items = lowered, unread = max 0 (model.unread - (was - now)) }


markedUnread : List Int -> Item -> Int
markedUnread ids item =
    if List.member (Wire.itemKey item) ids then
        0

    else
        item.unread


markRead : Model -> List Int -> ( Model, Cmd Msg )
markRead model ids =
    send "read" ids model


{-| The server takes issue ids for the items of an issue and row ids for the others.
-}
send : String -> List Int -> Model -> ( Model, Cmd Msg )
send action ids model =
    let
        issues =
            List.filter (\id -> id > 0) ids

        rows =
            List.map negate (List.filter (\id -> id < 0) ids)
    in
    Api.writeAnew
        { method = "POST"
        , path = "notifications/" ++ action
        , body = Just (E.object [ ( "issues", E.list E.int issues ), ( "ids", E.list E.int rows ) ])
        }
        (D.field "unread" D.int)
        Marked
        { model | markFailed = Nothing }


itemSentence : Locale -> Item -> String
itemSentence l item =
    Text.itemTitle l { kind = item.kind, key = item.key, actors = item.actors, title = item.title, to = item.to }



-- VIEWS


{-| The inbox of the person: one item for each issue, the latest sentence, "+3 more" and the actors.
-}
center : Settings -> String -> Model -> Html Msg
center settings id model =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 3 ]
        [ case model.markFailed of
            Just problem ->
                Alert.view
                    [ Alert.tone Theme.Danger, Alert.title (Text.notChanged l (isLost problem)), Alert.settings settings ]
                    (Copy.Failure.message l problem)

            Nothing ->
                Html.text ""
        , Center.view
            [ Center.id id
            , Center.unreadOnly model.unreadOnly UnreadOnly
            , Center.unreadCount model.unread
            , Center.onOpen OpenItem
            , Center.onRead (ReadItem id)
            , Center.onDismiss (DismissItem id)
            , Center.onReadAll ReadItems
            , Center.onRetry Retry
            , Center.settings settings
            ]
            { label = Text.bellTitle l
            , ids = Ids.int
            , items = Remote.map (List.map (toNotification l)) model.items
            }
        ]


toNotification : Locale -> Item -> Center.Notification Int
toNotification l item =
    Center.notification
        { id = Wire.itemKey item
        , title = itemSentence l item
        , body = Text.actorsLine l (item.count - List.length item.actors) item.actors
        , at = item.at
        , unread = item.unread > 0
        }


{-| The bell: an icon button inside an `Indicator.count` that is always drawn, so the button keeps its
focus when the poll changes the count. It opens the inbox in a popover.
-}
bell : Settings -> Model -> Html Msg
bell settings model =
    let
        l =
            Settings.locale settings
    in
    Popover.view BellMsg
        [ Popover.customTrigger
            (\attrs ->
                Indicator.count
                    [ Indicator.tone Theme.Danger
                    , Indicator.round
                    , Indicator.max 99
                    , Indicator.id "bell-unread"
                    , Indicator.ariaLabel (Text.bellLabel l model.unread)
                    , Indicator.settings settings
                    ]
                    model.unread
                    (Button.iconOnly
                        [ Button.ghost
                        , Button.htmlAttrs (Html.Attributes.attribute "aria-describedby" "bell-unread" :: attrs)
                        , Button.settings settings
                        ]
                        Icon.bell
                        (Text.bellTitle l)
                    )
            )
        , Popover.width 440
        , Popover.alignEnd
        , Popover.settings settings
        ]
        model.bell
        (Text.bellTitle l)
        [ center settings "bell-list" model ]


{-| The Live mark: a button that says whether the page follows the changes, and pauses it. While the
poll fails (no network, a server that is down) it says so instead of "Live".
-}
mark : Settings -> Model -> Html Msg
mark settings model =
    let
        l =
            Settings.locale settings
    in
    Button.view
        ((if model.failing && not model.paused then
            [ Button.icon Icon.wifiOff ]

          else
            []
         )
            ++ [ Button.ghost
               , Button.small
               , Button.onClick TogglePause
               , Button.htmlAttrs
                    [ Html.Attributes.id "live-mark"
                    , Html.Attributes.attribute "aria-pressed"
                        (if model.paused then
                            "true"

                         else
                            "false"
                        )
                    , Html.Attributes.title
                        (if model.paused then
                            Text.resume l

                         else if model.failing then
                            Text.liveFailing l

                         else
                            Text.pause l
                        )
                    ]
               , Button.settings settings
               ]
        )
        (if model.paused then
            Text.livePaused l

         else if model.failing then
            Text.liveNot l

         else
            Text.liveLabel l
        )
