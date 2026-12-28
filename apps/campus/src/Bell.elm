module Bell exposing (Model, Msg(..), Out(..), init, reset, start, subscription, update, view, wording)

{-| The bell of the staff (S21): the unread count on the button, the notifications in a popover,
and the Live mark that pauses the asking. The server owns the rows (`Klar.Api`, "Notifications"). Every ten
seconds the bell asks what has changed, and it reads the inbox again when that says anything else than what
the inbox shows.
-}

import Api
import Context
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes
import Json.Decode as Decode exposing (Decoder)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Date as Date
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.NotificationCenter as Notifications
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Route exposing (Route)
import Time
import Transport


{-| What the poll says: the latest line of the audit trail, how many notifications are unread and the newest one.
-}
type alias News =
    { latest : Int, unread : Int, newest : Int }


{-| `inboxAsked` counts the questions about the inbox that are on their way, and `inboxPassed` says that an answer was
passed over (see `answered`). `markFailed` is why the latest mark or removal did not go through. `latest` is the audit trail as the page knows it, `unread` the last poll's count.
-}
type alias Model =
    { popover : Popover.State
    , inbox : Remote KlarApi.Inbox
    , inboxAsked : Int
    , inboxPassed : Bool
    , markFailed : Maybe Remote.Problem
    , unread : Int
    , latest : Maybe Int
    , unreadOnly : Bool
    , paused : Bool
    , keys : KlarApi.Keys
    }


{-| What the bell asks of the shell: the audit trail moved, a notification was opened, or the session is over.
-}
type Out
    = Stay
    | Moved
    | Open Route
    | Ended


type Msg
    = PopoverMsg Popover.Msg
    | Poll
    | GotNews (Result Remote.Problem News)
    | GotInbox (Result Remote.Problem KlarApi.Inbox)
    | Marked (KlarApi.Reply KlarApi.Inbox)
    | Read (List Int)
    | Dismiss Int
    | UnreadOnly Bool
    | Retry
    | OpenItem Int
    | TogglePaused


init : KlarApi.Keys -> Model
init keys =
    { popover = Popover.init "bell-popover"
    , inbox = Remote.NotAsked
    , inboxAsked = 0
    , inboxPassed = False
    , markFailed = Nothing
    , unread = 0
    , latest = Nothing
    , unreadOnly = False
    , paused = False
    , keys = keys
    }


{-| The bell of the next person. The keys go on where they were, so none is used again.
-}
reset : Model -> Model
reset model =
    init model.keys


newsDecoder : Decoder News
newsDecoder =
    Decode.map3 News
        (Decode.field "latest" Decode.int)
        (Decode.field "unread" Decode.int)
        (Decode.field "newestNotification" Decode.int)


poll : Settings -> Model -> Cmd Msg
poll settings model =
    Api.get (Context.language settings) ("/api/changes?since=" ++ String.fromInt (Maybe.withDefault 0 model.latest)) newsDecoder GotNews


load : Settings -> Model -> ( Model, Cmd Msg )
load settings model =
    ( { model | inbox = Remote.refresh model.inbox, inboxAsked = model.inboxAsked + 1 }
    , Transport.send (Context.language settings) KlarApi.inbox GotInbox
    )


{-| The first question, when the person has signed in. Its answer finds an inbox that has not been read, and reads it.
-}
start : Settings -> Model -> Cmd Msg
start =
    poll


{-| Also while the tab is hidden: the count is right when the person comes back.
-}
subscription : Model -> Sub Msg
subscription model =
    if model.paused then
        Sub.none

    else
        Time.every 10000 (\_ -> Poll)


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Out )
update settings msg model =
    case msg of
        PopoverMsg inner ->
            let
                ( popover, cmd ) =
                    Popover.update inner model.popover
            in
            ( { model | popover = popover }, Cmd.map PopoverMsg cmd, Stay )

        Poll ->
            ( model, poll settings model, Stay )

        GotNews (Ok news) ->
            let
                ( next, cmd ) =
                    follow settings news { model | latest = Just news.latest, unread = news.unread }
            in
            ( next
            , cmd
            , if Maybe.withDefault news.latest model.latest < news.latest then
                Moved

              else
                Stay
            )

        GotNews (Err problem) ->
            ( model, Cmd.none, endedBy problem )

        GotInbox result ->
            gotInbox settings result model

        Marked reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok _ ->
                    gotInbox settings result { model | keys = keys }

                Err problem ->
                    -- no failed read: the inbox stays as it was
                    answered settings result identity { model | keys = keys, markFailed = Just problem }

        Read [] ->
            ( model, Cmd.none, Stay )

        Read ids ->
            staying (mark settings (KlarApi.markRead ids) model)

        Dismiss id ->
            staying (mark settings (KlarApi.dismiss [ id ]) model)

        OpenItem id ->
            case List.filter (\note -> note.id == id) (notes model) of
                note :: _ ->
                    let
                        ( next, cmd ) =
                            if note.unread then
                                mark settings (KlarApi.markRead [ id ]) model

                            else
                                ( model, Cmd.none )
                    in
                    ( next, cmd, routeOf note |> Maybe.map Open |> Maybe.withDefault Stay )

                [] ->
                    ( model, Cmd.none, Stay )

        UnreadOnly flag ->
            ( { model | unreadOnly = flag }, Cmd.none, Stay )

        Retry ->
            staying (load settings model)

        TogglePaused ->
            ( { model | paused = not model.paused }
            , if model.paused then
                poll settings model

              else
                Cmd.none
            , Stay
            )


staying : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Out )
staying ( model, cmd ) =
    ( model, cmd, Stay )


endedBy : Remote.Problem -> Out
endedBy problem =
    if KlarApi.sessionEnded problem then
        Ended

    else
        Stay


{-| An inbox that shows anything else than what the poll says is asked for again, once per answer of the poll. So one
that could not be read, or came from an older answer, is right again at the next.
-}
follow : Settings -> News -> Model -> ( Model, Cmd Msg )
follow settings news model =
    let
        same =
            Remote.toMaybe model.inbox
                |> Maybe.map (\shown -> ( shown.unread, newestIn shown ) == ( news.unread, news.newest ))
                |> Maybe.withDefault False
    in
    if same || model.inboxAsked > 0 then
        ( model, Cmd.none )

    else
        load settings model


newestIn : KlarApi.Inbox -> Int
newestIn shown =
    List.head shown.items |> Maybe.map .id |> Maybe.withDefault 0


{-| Marks some of the person's notifications as read, or dismisses them. The answer is the whole inbox.
-}
mark : Settings -> (KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply KlarApi.Inbox) )) -> Model -> ( Model, Cmd Msg )
mark settings change model =
    let
        ( keys, request ) =
            change model.keys
    in
    ( { model | keys = keys, inboxAsked = model.inboxAsked + 1, markFailed = Nothing }
    , Transport.send (Context.language settings) request Marked
    )


{-| An inbox that was read shows what became of a mark whose answer was lost.
-}
gotInbox : Settings -> Result Remote.Problem KlarApi.Inbox -> Model -> ( Model, Cmd Msg, Out )
gotInbox settings result =
    answered settings
        result
        (\model ->
            { model
                | inbox = Remote.settle model.inbox result
                , markFailed =
                    case ( result, Maybe.map isLost model.markFailed ) of
                        ( Ok _, Just True ) ->
                            Nothing

                        _ ->
                            model.markFailed
            }
        )


{-| The answer never came, so the mark may have gone through.
-}
isLost : Remote.Problem -> Bool
isLost problem =
    List.member (Remote.kind problem) [ Remote.network, Remote.timeout ]


{-| Nothing says which of two answers the server gave last, and an older one would bring a dismissed notification
back. So an answer that comes while another is awaited is passed over, and the inbox is asked for once more at the
end.
-}
answered : Settings -> Result Remote.Problem KlarApi.Inbox -> (Model -> Model) -> Model -> ( Model, Cmd Msg, Out )
answered settings result change model =
    let
        out =
            case result of
                Ok _ ->
                    Stay

                Err problem ->
                    endedBy problem
    in
    if model.inboxAsked > 1 then
        ( { model | inboxAsked = model.inboxAsked - 1, inboxPassed = True }, Cmd.none, out )

    else if model.inboxPassed && out == Stay then
        staying (load settings { model | inboxAsked = 0, inboxPassed = False })

    else
        ( change { model | inboxAsked = 0, inboxPassed = False }, Cmd.none, out )


notes : Model -> List KlarApi.Notification
notes model =
    Remote.toMaybe model.inbox |> Maybe.map .items |> Maybe.withDefault []


{-| The number on the bell: the inbox's own, or the last poll's before the inbox has come.
-}
unreadIn : Model -> Int
unreadIn model =
    Remote.toMaybe model.inbox |> Maybe.map .unread |> Maybe.withDefault model.unread



-- WORDS


{-| What a notification says and where it leads. The parts are named in the server's `notify`. A row that was written
before the server kept the parts has its text in `title` and `body` and its address in `link`, and is shown as it
stands.
-}
wording : Locale -> KlarApi.Notification -> { title : String, body : String, route : Maybe Route }
wording locale note =
    let
        ( title, body ) =
            sentences locale note
    in
    { title = title, body = body, route = routeOf note }


sentences : Locale -> KlarApi.Notification -> ( String, String )
sentences locale note =
    let
        part name =
            Dict.get name note.params |> Maybe.withDefault ""

        say nb en =
            Locale.pick locale { nb = nb, en = en }

        section =
            part "section"

        day =
            Date.fromIso (part "date") |> Maybe.map (Format.date locale) |> Maybe.withDefault (part "date")
    in
    if isOld note then
        ( part "title", part "body" )

    else
        case note.kind of
            "waitingListPromotion" ->
                ( say "Fikk plass: " "Promoted: " ++ part "student"
                , part "student" ++ say " flyttet opp fra ventelisten i " " moved from the waiting list of " ++ section ++ "."
                )

            "gradesSubmitted" ->
                ( say "Karakterer levert: " "Grades submitted: " ++ section
                , section ++ say " venter på godkjenning." " is waiting for approval."
                )

            "gradesReturned" ->
                ( say "Karakterer sendt tilbake: " "Grades returned: " ++ section
                , part "note"
                )

            "registerMissing" ->
                ( say "Fraværsliste mangler: " "Register missing: " ++ section
                , say ("Fraværslisten for " ++ section ++ " den " ++ day ++ " er ikke ført.") ("The register of " ++ section ++ " on " ++ day ++ " has not been taken.")
                )

            "coverAssigned" ->
                ( say "Vikartime: " "Cover: " ++ section
                , say ("Du er vikar i " ++ section ++ " den " ++ day ++ ".") ("You cover " ++ section ++ " on " ++ day ++ ".")
                )

            "paymentReceived" ->
                ( say "Betaling mottatt: " "Payment received: " ++ part "number"
                , say "Betaling på " "Payment of " ++ sum locale (part "sum") ++ say " for " " on " ++ part "number"
                )

            _ ->
                -- a kind this build does not know: its name is better than an empty row
                ( note.kind, "" )


{-| `1000.00 NOK` as the reader writes it. The words between are the sentence's, so the text itself is kept when it is
not an amount.
-}
sum : Locale -> String -> String
sum locale text =
    case String.words text of
        [ amount, code ] ->
            Money.currency code
                |> Maybe.andThen (\currency -> Money.fromDecimalString currency amount |> Result.toMaybe)
                |> Maybe.map (Money.toString locale)
                |> Maybe.withDefault text

        _ ->
            text


isOld : KlarApi.Notification -> Bool
isOld note =
    Dict.member "body" note.params


{-| The screen a notification is about, when there is one.
-}
routeOf : KlarApi.Notification -> Maybe Route
routeOf note =
    let
        route =
            if isOld note then
                case linkIn note.params of
                    "" ->
                        Route.NotFound

                    path ->
                        Route.fromPath path

            else
                case note.entity of
                    "section" ->
                        Route.SectionDetail note.entityId

                    "gradeApprovals" ->
                        Route.Approvals

                    "gradebook" ->
                        Route.Gradebook note.entityId

                    "lesson" ->
                        Route.Register note.entityId

                    "invoice" ->
                        Route.InvoiceDetail note.entityId

                    _ ->
                        Route.NotFound
    in
    if route == Route.NotFound then
        Nothing

    else
        Just route


linkIn : Dict String String -> String
linkIn params =
    Dict.get "link" params |> Maybe.withDefault ""



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings
    in
    Html.div
        [ Html.Attributes.style "display" "flex"
        , Html.Attributes.style "align-items" "center"
        , Html.Attributes.style "gap" "0.25rem"
        ]
        [ Button.view
            [ Button.ghost
            , Button.small
            , Button.settings settings
            , Button.pressed (not model.paused)
            , Button.onClick TogglePaused
            , Button.htmlAttrs [ Html.Attributes.id "live-toggle" ]
            ]
            (if model.paused then
                Locale.pick locale { nb = "Pauset", en = "Paused" }

             else
                "Live"
            )
        , bell settings model
        ]


bell : Settings -> Model -> Html Msg
bell settings model =
    let
        locale =
            Settings.locale settings

        label =
            Locale.pick locale { nb = "Varsler", en = "Notifications" }

        trigger attrs =
            Indicator.count [ Indicator.round, Indicator.id "bell-unread", Indicator.settings settings ]
                (unreadIn model)
                (Button.iconOnly
                    [ Button.ghost
                    , Button.htmlAttrs (attrs ++ [ Html.Attributes.id "bell-button", Html.Attributes.attribute "aria-describedby" "bell-unread" ])
                    ]
                    Icon.bell
                    label
                )

        item note =
            let
                words =
                    wording locale note
            in
            Notifications.notification { id = note.id, title = words.title, body = words.body, at = note.at, unread = note.unread }
    in
    Popover.view PopoverMsg
        [ Popover.customTrigger trigger, Popover.title label, Popover.closeButton, Popover.width 380, Popover.alignEnd, Popover.settings settings ]
        model.popover
        label
        [ case model.markFailed of
            Just problem ->
                Alert.view
                    [ Alert.tone Theme.Danger
                    , Alert.title
                        (Locale.pick locale
                            (if isLost problem then
                                { nb = "Det er ikke sikkert at varslene ble endret", en = "It is not certain that the notifications were changed" }

                             else
                                { nb = "Varslene ble ikke endret", en = "The notifications were not changed" }
                            )
                        )
                    , Alert.settings settings
                    ]
                    (Api.reason locale problem)

            Nothing ->
                Html.text ""
        , Notifications.view
            [ Notifications.id "bell-center"
            , Notifications.unreadOnly model.unreadOnly UnreadOnly
            , Notifications.unreadCount (unreadIn model)
            , Notifications.onOpen OpenItem
            , Notifications.onRead (\id -> Read [ id ])
            , Notifications.onReadAll Read
            , Notifications.onDismiss Dismiss
            , Notifications.onRetry Retry
            , Notifications.settings settings
            ]
            { label = label
            , ids = Ids.int
            , items = Remote.map (.items >> List.map item) model.inbox
            }
        ]
