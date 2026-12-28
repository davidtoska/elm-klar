module Page.Followups exposing (Model, Msg, init, update, view)

{-| Screen 32, the absence follow-up (S26): a `WorkQueue` of open follow-ups, `limitExceeded` first. The
office sees all of them, a homeroom teacher those of the own group. The server searches and filters the
whole queue; the page asks for the first 50 and for 50 more at a time. The detail shows the 30-day
rate as a sparkline, absence per course against the school's limit, the absences as a `Timeline`,
the guardians' contacts, a note field and the actions Contacted, Resolved (a note is required),
Record absence notice and Send warning to guardians (a draft message from a template). Each
action writes a `contact` note to the student's Notes tab and selects the next follow-up.
-}

import Api
import Api.Followups as Data exposing (Detail, Followup, Page)
import Context exposing (Context)
import Copy.People as People
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SearchInput as SearchInput
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Klar.WorkQueue as WorkQueue
import Page.AbsenceLogColumns as LogColumns
import Page.ListKit as ListKit
import Route
import RouteTitle
import Scoring
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { data : Remote Page
    , queue : WorkQueue.State
    , search : SearchInput.State
    , reason : Select.State String
    , limit : Int
    , loadingMore : Bool
    , detail : Remote Detail
    , detailId : Maybe Int
    , notes : Dict Int String
    , noteError : Maybe String
    , busy : Bool
    , failure : Maybe String
    , keys : KlarApi.Keys
    }


type Msg
    = Got String (Result Remote.Problem Page)
    | SearchMsg SearchInput.Msg
    | ReasonMsg (Select.Msg String)
    | LoadMore
    | GotDetail Int (Result Remote.Problem Detail)
    | QueueMsg WorkQueue.Msg
    | Retry
    | NoteInput Int String
    | Act Followup String
    | Acted Int (KlarApi.Reply Followup)
    | Warn Followup
    | Warned (KlarApi.Reply Int)
    | Dismiss


init : Context -> String -> ( Model, Cmd Msg )
init context nonce =
    let
        model =
            { data = Remote.Loading
            , queue = WorkQueue.init "followups-queue"
            , search = SearchInput.init "followups-search"
            , reason = Select.init "followups-reason"
            , limit = pageSize
            , loadingMore = False
            , detail = Remote.NotAsked
            , detailId = Nothing
            , notes = Dict.empty
            , noteError = Nothing
            , busy = False
            , failure = Nothing
            , keys = KlarApi.keys nonce
            }
    in
    ( model, load context model )


pageSize : Int
pageSize =
    50


{-| The first `limit` follow-ups of the search and the reason. Always from the start: a queue that got
shorter meanwhile then has no hole.
-}
address : Model -> String
address model =
    Url.Builder.absolute [ "api", "followups" ]
        (List.filterMap identity
            [ Just (Url.Builder.int "pageSize" model.limit)
            , if String.isEmpty (SearchInput.committed model.search) then
                Nothing

              else
                Just (Url.Builder.string "q" (SearchInput.committed model.search))
            , Select.value model.reason |> Maybe.map (Url.Builder.string "reason")
            ]
        )


load : Context -> Model -> Cmd Msg
load context model =
    Ui.get context.settings (address model) Data.pageDecoder (Got (address model))


{-| Another search or reason: a new queue from its first record.
-}
ask : Context -> Model -> ( Model, Cmd Msg )
ask context model =
    let
        next =
            { model | data = Remote.Loading, limit = pageSize, loadingMore = False, queue = WorkQueue.setSelected ids Nothing model.queue }
    in
    ( next, load context next )


ids : Ids.Ids Int
ids =
    Ids.int


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


{-| The follow-up after the one that leaves the selection, or the one before it at the end.
-}
nextAfter : Int -> List Followup -> Maybe Int
nextAfter id items =
    let
        index =
            items |> List.indexedMap Tuple.pair |> List.filter (\( _, f ) -> f.id == id) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 0

        at i =
            items |> List.drop i |> List.head |> Maybe.map .id
    in
    case at (index + 1) of
        Just next ->
            Just next

        Nothing ->
            if index > 0 then
                at (index - 1)

            else
                Nothing


{-| Ask for the detail of the selected follow-up when the selection is not what is shown.
-}
syncDetail : Context -> Model -> ( Model, Cmd Msg )
syncDetail context model =
    let
        wanted =
            WorkQueue.selected ids model.queue
    in
    if wanted == model.detailId then
        ( model, Cmd.none )

    else
        case wanted of
            Just id ->
                ( { model | detailId = wanted, detail = Remote.Loading, noteError = Nothing }
                , loadDetail context id
                )

            Nothing ->
                ( { model | detailId = Nothing, detail = Remote.NotAsked }, Cmd.none )


loadDetail : Context -> Int -> Cmd Msg
loadDetail context id =
    Ui.get context.settings ("/api/followups/" ++ String.fromInt id) Data.detailDecoder (GotDetail id)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        post id suffix body decoder toMsg =
            let
                ( keys, sending ) =
                    Api.write
                        { language = Context.language settings
                        , method = "POST"
                        , path = "/api/followups/" ++ String.fromInt id ++ suffix
                        , body = Just body
                        , decoder = decoder
                        , toMsg = toMsg
                        }
                        model.keys
            in
            ( { model | busy = True, failure = Nothing, keys = keys }, sending, NoEffect )

        failed failure settled =
            ( { settled | failure = Just (Api.reason locale failure) }
            , if Remote.kind failure == Remote.conflict then
                -- somebody else was first: the queue and the follow-up as they are now
                Cmd.batch [ load context model, model.detailId |> Maybe.map (loadDetail context) |> Maybe.withDefault Cmd.none ]

              else
                Cmd.none
            , Ui.ended (Err failure)
            )
    in
    case msg of
        SearchMsg inner ->
            let
                ( search, cmd ) =
                    SearchInput.update inner model.search

                typed =
                    { model | search = search }

                ( next, asked ) =
                    if SearchInput.committed search /= SearchInput.committed model.search then
                        ask context typed

                    else
                        ( typed, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map SearchMsg cmd, asked ], NoEffect )

        ReasonMsg inner ->
            let
                ( reason, cmd ) =
                    Select.update inner model.reason

                chosen =
                    { model | reason = reason }

                ( next, asked ) =
                    if Select.value reason /= Select.value model.reason then
                        ask context chosen

                    else
                        ( chosen, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map ReasonMsg cmd, asked ], NoEffect )

        LoadMore ->
            let
                next =
                    { model | limit = model.limit + pageSize, loadingMore = True }
            in
            ( next, load context next, NoEffect )

        Got from result ->
            if from /= address model then
                -- the answer of an older search
                ( model, Cmd.none, NoEffect )

            else
                got context result { model | loadingMore = False }

        GotDetail id result ->
            if Just id /= model.detailId then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( loaded, effect ) =
                        Ui.settle model.detail result
                in
                ( { model | detail = loaded }, Cmd.none, effect )

        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner model.queue

                ( next, asked ) =
                    syncDetail context { model | queue = queue }
            in
            ( next, Cmd.batch [ Cmd.map QueueMsg cmd, asked ], NoEffect )

        Retry ->
            ( { model | data = Remote.refresh model.data }, load context model, NoEffect )

        NoteInput id value ->
            ( { model | notes = Dict.insert id value model.notes, noteError = Nothing }, Cmd.none, NoEffect )

        Dismiss ->
            ( { model | failure = Nothing }, Cmd.none, NoEffect )

        Act f action ->
            if model.busy then
                ( model, Cmd.none, NoEffect )

            else if action == "resolved" && String.isEmpty (noteOf f.id model) then
                ( { model | noteError = Just (text locale "Skriv et notat om hvordan det ble løst." "Write a note on how it was resolved.") }, Cmd.none, NoEffect )

            else
                post f.id
                    "/action"
                    (Encode.object
                        [ ( "version", Encode.int f.version )
                        , ( "action", Encode.string action )
                        , ( "note", Encode.string (noteOf f.id model) )
                        ]
                    )
                    (Decode.field "followup" Data.followupDecoder)
                    (Acted f.id)

        Acted id reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok _ ->
                    let
                        items =
                            model.data |> Remote.toMaybe |> Maybe.map .items |> Maybe.withDefault []

                        next =
                            nextAfter id items

                        remaining =
                            Remote.map (\d -> { d | items = List.filter (\f -> f.id /= id) d.items, total = d.total - 1 }) model.data

                        ( synced, cmd ) =
                            syncDetail context
                                { settled
                                    | data = Remote.refresh remaining
                                    , queue = WorkQueue.setSelected ids next model.queue
                                    , notes = Dict.remove id model.notes
                                    , noteError = Nothing
                                }
                    in
                    ( synced
                    , Cmd.batch [ cmd, load context synced, Cmd.map QueueMsg (WorkQueue.focusSelected synced.queue) ]
                    , Notice (text locale "Oppfølgingen er lagret" "Follow-up saved") (text locale "Et notat er lagt til eleven." "A note was added to the student.")
                    )

                Err failure ->
                    failed failure settled

        Warn f ->
            if model.busy then
                ( model, Cmd.none, NoEffect )

            else
                post f.id "/warning" (Encode.object []) Data.messageIdDecoder Warned

        Warned reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok messageId ->
                    ( settled, Cmd.none, GoTo (Route.href (Route.MessageDetail messageId)) )

                Err failure ->
                    failed failure settled


got : Context -> Result Remote.Problem Page -> Model -> ( Model, Cmd Msg, Effect )
got context result model =
    let
        ( data, effect ) =
            Ui.settle model.data result

        queue =
            case ( WorkQueue.selected ids model.queue, data ) of
                ( selected, Remote.Loaded page ) ->
                    if List.any (\f -> Just f.id == selected) page.items then
                        model.queue

                    else
                        WorkQueue.setSelected ids (List.head page.items |> Maybe.map .id) model.queue

                _ ->
                    model.queue

        ( next, cmd ) =
            syncDetail context { model | data = data, queue = queue }
    in
    ( next, cmd, effect )


reasons : List String
reasons =
    [ "limitExceeded", "limitWarning", "chronic", "unexplained" ]


reasonName : Locale -> String -> String
reasonName locale reason =
    case reason of
        "limitExceeded" ->
            text locale "Over fraværsgrensen" "Limit exceeded"

        "limitWarning" ->
            text locale "Nær fraværsgrensen" "Near the limit"

        "chronic" ->
            text locale "Høyt fravær" "Chronic absence"

        _ ->
            text locale "Udokumentert fravær tre ganger på rad" "Three unexplained in a row"


reasonTone : String -> Theme.Tone
reasonTone reason =
    case reason of
        "limitExceeded" ->
            Theme.Danger

        "limitWarning" ->
            Theme.Warning

        _ ->
            Theme.Neutral


{-| The note typed for one follow-up: each keeps its own while the person goes through the queue.
-}
noteOf : Int -> Model -> String
noteOf id model =
    Dict.get id model.notes |> Maybe.withDefault "" |> String.trim


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale Route.Followups
            , subtitle = tx "Elever med fravær som trenger en samtale" "Students whose absence needs a conversation"
            , back = Nothing
            , actions = []
            , badges = []
            }
        , case model.failure of
            Just message ->
                Alert.view [ Alert.id "followups-error", Alert.tone Theme.Danger, Alert.onDismiss Dismiss, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignEnd ]
            [ SearchInput.view SearchMsg
                [ SearchInput.label (tx "Søk på navn, nummer, klasse eller fag" "Search by name, number, group or course")
                , SearchInput.busy (Remote.isLoading model.data)
                , SearchInput.settings settings
                ]
                model.search
            , Select.view ReasonMsg
                [ Select.label (tx "Årsak" "Reason")
                , Select.options (List.map (\r -> Select.option r (reasonName locale r)) reasons)
                , Select.placeholder (tx "Alle årsaker" "Every reason")
                , Select.clearable
                , Select.settings settings
                ]
                model.reason
            ]
        , WorkQueue.view QueueMsg
            [ WorkQueue.totalCount (Remote.toMaybe model.data |> Maybe.map .total |> Maybe.withDefault 0)
            , WorkQueue.onLoadMore LoadMore
            , WorkQueue.loadingMore model.loadingMore
            , WorkQueue.emptyState
                [ EmptyState.title
                    (if String.isEmpty (SearchInput.committed model.search) && Select.value model.reason == Nothing then
                        tx "Ingen å følge opp" "Nobody to follow up"

                     else
                        tx "Ingen oppfølginger passer til søket" "No follow-up matches the search"
                    )
                , EmptyState.settings settings
                ]
            , WorkQueue.onRetry Retry
            , WorkQueue.settings settings
            , WorkQueue.meta
                (\f ->
                    { text = reasonName locale f.reason, tone = Just (reasonTone f.reason) }
                        :: (if f.status == "contacted" then
                                [ { text = tx "Kontaktet" "Contacted", tone = Just Theme.Success } ]

                            else
                                []
                           )
                )
            ]
            { label = tx "Oppfølginger" "Follow-ups"
            , items = Remote.map .items model.data
            , ids = ids
            , id = .id
            , title = \f -> f.student ++ ", " ++ f.group
            , summary =
                \f ->
                    reasonName locale f.reason
                        ++ (if String.isEmpty f.section then
                                ""

                            else
                                ", " ++ f.section
                           )
            , detail = detail context model
            }
            model.queue
        ]


detail : Context -> Model -> Followup -> Html Msg
detail context model f =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en
    in
    Layout.stack [ Layout.gap 3 ]
        [ Text.heading f.student
        , Layout.row [ Layout.gap 2 ]
            [ Badge.view [ Badge.tone (reasonTone f.reason), Badge.settings settings ] (reasonName locale f.reason)
            , Text.secondary
                (f.number
                    ++ ", "
                    ++ f.group
                    ++ (if String.isEmpty f.assignedTo then
                            ""

                        else
                            tx ", ansvarlig " ", assigned to " ++ f.assignedTo
                       )
                )
            ]
        , Layout.stack [ Layout.gap 3 ] <|
            RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.settings settings ]
                model.detail
                (\d -> [ figures context model f d ])
        , TextArea.view
            [ TextArea.id "followups-note"
            , TextArea.label (tx "Notat (kreves for å løse)" "Note (required to resolve)")
            , TextArea.value (Dict.get f.id model.notes |> Maybe.withDefault "")
            , TextArea.onInput (NoteInput f.id)
            , TextArea.errorMaybe model.noteError
            , TextArea.rows 3
            , TextArea.maxLength 1000
            , TextArea.settings settings
            ]
        , Layout.row [ Layout.gap 2, Layout.wrap ]
            ([ Button.view
                [ Button.id "followups-contacted"
                , Button.primary
                , Button.loading model.busy
                , Button.onClick (Act f "contacted")
                , Button.settings settings
                ]
                (tx "Kontaktet" "Contacted")
             , Button.view
                [ Button.id "followups-resolved"
                , Button.secondary
                , Button.loading model.busy
                , Button.onClick (Act f "resolved")
                , Button.settings settings
                ]
                (tx "Løst" "Resolved")
             , ListKit.link settings Route.NoticeNew (tx "Registrer fraværsmelding" "Record absence notice")
             ]
                ++ (if (f.reason == "limitExceeded" || f.reason == "limitWarning") && Context.can context "message.send" then
                        [ Button.view
                            [ Button.id "followups-warning"
                            , Button.secondary
                            , Button.loading model.busy
                            , Button.onClick (Warn f)
                            , Button.settings settings
                            ]
                            (tx "Send advarsel til foresatte" "Send warning to guardians")
                        ]

                    else
                        []
                   )
            )
        , Html.p [] [ ListKit.link settings (Route.StudentDetail f.studentId) (tx "Åpne eleven" "Open the student") ]
        ]


figures : Context -> Model -> Followup -> Detail -> Html Msg
figures context _ f d =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        day iso =
            Date.fromIso iso
    in
    Layout.stack [ Layout.gap 3 ]
        [ Text.subheading (tx "Fravær siste 30 dager" "Absence, last 30 days")
        , Chart.sparkline
            [ Chart.id "followups-rate"
            , Chart.ariaLabel (tx "Andel fravær per dag, siste 30 dager" "Share absent per day, last 30 days")
            , Chart.area
            , Chart.height 40
            , Chart.settings settings
            ]
            (List.map (\( _, bp ) -> toFloat bp / 100) d.rate)
        , Text.subheading (tx "Udokumentert fravær per fag, grense " "Undocumented absence per course, limit " ++ Scoring.percentText locale (Just d.limitBp))
        , if List.isEmpty d.courses then
            Text.secondary (tx "Ingen fravær i fagene denne terminen." "No absence in any course this term.")

          else
            Html.ul [ Html.Attributes.id "followups-courses" ]
                (List.map
                    (\c ->
                        Html.li []
                            [ Text.text
                                (c.section
                                    ++ ": "
                                    ++ Scoring.percentText locale (Just c.absentBp)
                                    ++ " ("
                                    ++ String.fromInt c.absent
                                    ++ " / "
                                    ++ String.fromInt c.marks
                                    ++ (if c.absentBp > d.limitBp then
                                            tx ") over grensen" ") over the limit"

                                        else if c.absentBp >= d.warnBp then
                                            tx ") nær grensen" ") near the limit"

                                        else
                                            ")"
                                       )
                                )
                            ]
                    )
                    d.courses
                )
        , Text.subheading (tx "Fravær" "Absences")
        , Timeline.view
            [ Timeline.id "followups-absences", Timeline.compact, Timeline.headingLevel 4, Timeline.maxHeight 240, Timeline.settings settings ]
            (d.absences
                |> List.indexedMap
                    (\i a ->
                        day a.date
                            |> Maybe.map
                                (\dayValue ->
                                    Timeline.dayEvent (String.fromInt i) dayValue (a.section ++ ", " ++ LogColumns.statusName settings a.status)
                                        |> Timeline.withTone
                                            (if a.status == "absent" then
                                                Theme.Danger

                                             else
                                                Theme.Neutral
                                            )
                                )
                    )
                |> List.filterMap identity
            )
        , Text.subheading (tx "Foresatte" "Guardians")
        , Html.ul [ Html.Attributes.id "followups-contacts" ]
            (List.map
                (\c ->
                    Html.li []
                        [ Text.text
                            (c.name
                                ++ " ("
                                ++ People.relationName locale c.relation
                                ++ ")"
                                ++ (if String.isEmpty c.phone then
                                        ""

                                    else
                                        ", " ++ c.phone
                                   )
                                ++ (if String.isEmpty c.email then
                                        ""

                                    else
                                        ", " ++ c.email
                                   )
                            )
                        ]
                )
                d.contacts
            )
        , if String.isEmpty f.note then
            Html.text ""

          else
            Text.secondary (tx "Siste notat: " "Last note: " ++ f.note)
        ]
