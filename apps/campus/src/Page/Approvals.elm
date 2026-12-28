module Page.Approvals exposing (Model, Msg, init, update, view)

{-| Screen 22, the grade approvals of the term: a `WorkQueue` of the sections that teachers have
submitted. The detail shows the mark distribution beside the same course's last term, the marks that
differ from the suggestion with their reasons, the students with IV and their absence share, and the
actions Approve and Return (a note is required). After an action the queue selects the next section.
-}

import Api
import Api.Approvals as Data exposing (Approval, Approvals)
import Context exposing (Context)
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Chart as Chart
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.WorkQueue as WorkQueue
import Page.ListKit as ListKit
import Plural
import Route
import RouteTitle
import Scoring
import Ui exposing (Effect(..))


type alias Model =
    { data : Remote Approvals
    , queue : WorkQueue.State
    , notes : Dict Int String
    , noteError : Maybe String
    , busy : Bool
    , failure : Maybe String
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem Approvals)
    | QueueMsg WorkQueue.Msg
    | Retry
    | NoteInput Int String
    | Approve Int
    | Return Int
    | Acted Int String (KlarApi.Reply Data.Done)
    | Dismiss


init : Context -> String -> ( Model, Cmd Msg )
init context nonce =
    ( { data = Remote.Loading
      , queue = WorkQueue.init "approvals-queue"
      , notes = Dict.empty
      , noteError = Nothing
      , busy = False
      , failure = Nothing
      , keys = KlarApi.keys nonce
      }
    , load context
    )


load : Context -> Cmd Msg
load context =
    Ui.get context.settings "/api/grades/approvals" Data.approvalsDecoder Got


ids : Ids.Ids Int
ids =
    Ids.int


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


{-| The section after the one that leaves the queue, or the one before it at the end.
-}
nextAfter : Int -> List Approval -> Maybe Int
nextAfter id items =
    let
        index =
            items |> List.indexedMap Tuple.pair |> List.filter (\( _, a ) -> a.id == id) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 0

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


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        act id action body =
            let
                -- grades that were returned may be submitted and decided again, with the same words: the version of the
                -- section makes that another write
                version =
                    model.data
                        |> Remote.toMaybe
                        |> Maybe.andThen (.items >> List.filter (\a -> a.id == id) >> List.head)
                        |> Maybe.map .version
                        |> Maybe.withDefault 0

                ( keys, sending ) =
                    Api.write
                        { language = Context.language settings
                        , method = "POST"
                        , path = "/api/sections/" ++ String.fromInt id ++ "/grades/" ++ action
                        , body = Just (Encode.object (( "version", Encode.int version ) :: body))
                        , decoder = Data.doneDecoder
                        , toMsg = Acted id action
                        }
                        model.keys
            in
            ( { model | busy = True, failure = Nothing, keys = keys }
            , sending
            , NoEffect
            )
    in
    case msg of
        Got result ->
            let
                ( data, effect ) =
                    Ui.settle model.data result
            in
            ( { model
                | data = data
                , queue =
                    case ( WorkQueue.selected ids model.queue, data ) of
                        ( Just id, Remote.Loaded page ) ->
                            if List.any (\a -> a.id == id) page.items then
                                model.queue

                            else
                                WorkQueue.setSelected ids (List.head page.items |> Maybe.map .id) model.queue

                        _ ->
                            model.queue
              }
            , Cmd.none
            , effect
            )

        QueueMsg inner ->
            let
                before =
                    WorkQueue.selected ids model.queue

                ( queue, cmd ) =
                    WorkQueue.update inner model.queue

                changed =
                    WorkQueue.selected ids queue /= before
            in
            ( { model
                | queue = queue
                , noteError =
                    if changed then
                        Nothing

                    else
                        model.noteError
              }
            , Cmd.map QueueMsg cmd
            , NoEffect
            )

        Retry ->
            ( { model | data = Remote.refresh model.data }, load context, NoEffect )

        NoteInput id value ->
            ( { model | notes = Dict.insert id value model.notes, noteError = Nothing }, Cmd.none, NoEffect )

        Dismiss ->
            ( { model | failure = Nothing }, Cmd.none, NoEffect )

        Approve id ->
            if model.busy then
                ( model, Cmd.none, NoEffect )

            else
                act id "approve" []

        Return id ->
            if model.busy then
                ( model, Cmd.none, NoEffect )

            else if String.isEmpty (noteOf id model) then
                ( { model | noteError = Just (text locale "Skriv en merknad til læreren." "Write a note for the teacher.") }, Cmd.none, NoEffect )

            else
                act id "return" [ ( "note", Encode.string (noteOf id model) ) ]

        Acted id action reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok done ->
                    let
                        items =
                            model.data |> Remote.toMaybe |> Maybe.map .items |> Maybe.withDefault []

                        next =
                            nextAfter id items

                        remaining =
                            Remote.map (\d -> { d | items = List.filter (\a -> a.id /= id) d.items }) model.data

                        queue =
                            WorkQueue.setSelected ids next model.queue
                    in
                    ( { settled
                        | data = Remote.refresh remaining
                        , queue = queue
                        , notes = Dict.remove id model.notes
                        , noteError = Nothing
                      }
                    , Cmd.batch [ load context, Cmd.map QueueMsg (WorkQueue.focusSelected queue) ]
                    , Notice
                        (if action == "approve" then
                            text locale "Karakterene er godkjent" "Grades approved"

                         else
                            text locale "Karakterene er sendt tilbake" "Grades returned"
                        )
                        done.name
                    )

                Err failure ->
                    ( { settled | failure = Just (Api.reason locale failure) }
                    , if Remote.kind failure == Remote.conflict then
                        -- somebody else was first, or the answer to the first try was lost: the queue as it is now
                        load context

                      else
                        Cmd.none
                    , Ui.ended result
                    )


{-| The note typed for one section: each keeps its own while the person goes through the queue.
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

        counts =
            model.data |> Remote.toMaybe |> Maybe.map .counts

        termId =
            model.data |> Remote.toMaybe |> Maybe.map .termId |> Maybe.withDefault 0
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale Route.Approvals
            , subtitle = tx "Undervisningsgrupper som lærerne har levert til kontoret" "Sections that teachers have submitted to the office"
            , back = Nothing
            , actions =
                if Context.can context "reportcard.publish" && termId > 0 then
                    [ ListKit.link settings (Route.CloseTerm termId) (tx "Avslutt terminen" "Close the term") ]

                else
                    []
            , badges = []
            }
        , case counts of
            Just c ->
                Text.secondary
                    (tx "Åpne " "Open "
                        ++ String.fromInt c.open
                        ++ tx ", leverte " ", submitted "
                        ++ String.fromInt c.submitted
                        ++ tx ", returnerte " ", returned "
                        ++ String.fromInt c.returned
                        ++ tx ", godkjente " ", approved "
                        ++ String.fromInt c.approved
                    )

            Nothing ->
                Html.text ""
        , case model.failure of
            Just message ->
                Alert.view [ Alert.id "approvals-error", Alert.tone Theme.Danger, Alert.onDismiss Dismiss, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , WorkQueue.view QueueMsg
            [ WorkQueue.searchable
            , WorkQueue.onRetry Retry
            , WorkQueue.settings settings
            , WorkQueue.meta (\a -> [ { text = Plural.count locale a.students { nb = ( "elev", "elever" ), en = ( "student", "students" ) }, tone = Nothing } ])
            ]
            { label = tx "Undervisningsgrupper til godkjenning" "Sections to approve"
            , items = Remote.map .items model.data
            , ids = ids
            , id = .id
            , title = .name
            , summary = \a -> a.teachers ++ ", " ++ Plural.count locale a.students { nb = ( "elev", "elever" ), en = ( "student", "students" ) }
            , detail = detail context model
            }
            model.queue
        ]


detail : Context -> Model -> Approval -> Html Msg
detail context model a =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        marks =
            List.map Tuple.first a.distribution

        counts list =
            List.map (Tuple.second >> toFloat) list
    in
    Layout.stack [ Layout.gap 3 ]
        [ Text.heading a.name
        , Text.secondary (a.teachers ++ ", " ++ Plural.count locale a.students { nb = ( "elev", "elever" ), en = ( "student", "students" ) })
        , Chart.bar
            [ Chart.id "approvals-distribution"
            , Chart.ariaLabel (tx "Karakterfordeling" "Mark distribution")
            , Chart.title (tx "Karakterfordeling mot forrige termin" "Mark distribution against last term")
            , Chart.categories marks
            , Chart.legend
            , Chart.showTable
            , Chart.height 220
            , Chart.settings settings
            ]
            [ Chart.series (tx "Denne terminen" "This term") (counts a.distribution)
            , Chart.series (tx "Forrige termin" "Last term") (counts a.lastDistribution)
            ]
        , Text.subheading (tx "Standpunkt som avviker fra forslaget" "Marks that differ from the suggestion")
        , if List.isEmpty a.overrides then
            Text.secondary (tx "Ingen." "None.")

          else
            Html.ul [ Html.Attributes.id "approvals-overrides" ]
                (List.map
                    (\o ->
                        Html.li []
                            [ Text.text (o.name ++ ": " ++ o.finalMark ++ tx " (forslag " " (suggested " ++ o.suggestion ++ "). " ++ o.reason) ]
                    )
                    a.overrides
                )
        , Text.subheading (tx "Elever med IV" "Students with IV")
        , if List.isEmpty a.ivList then
            Text.secondary (tx "Ingen." "None.")

          else
            Html.ul [ Html.Attributes.id "approvals-iv" ]
                (List.map
                    (\s ->
                        Html.li []
                            [ Text.text (s.name ++ ": " ++ Scoring.percentText locale (Just s.absenceBp) ++ tx " fravær (" " absence (" ++ String.fromInt s.absentLessons ++ " / " ++ String.fromInt s.heldLessons ++ ")") ]
                    )
                    a.ivList
                )
        , TextArea.view
            [ TextArea.id "approvals-note"
            , TextArea.label (tx "Merknad til læreren (kreves for å returnere)" "Note to the teacher (required to return)")
            , TextArea.value (Dict.get a.id model.notes |> Maybe.withDefault "")
            , TextArea.onInput (NoteInput a.id)
            , TextArea.errorMaybe model.noteError
            , TextArea.rows 3
            , TextArea.maxLength 500
            , TextArea.settings settings
            ]
        , Layout.row [ Layout.gap 2 ]
            [ Button.view
                [ Button.id "approvals-approve"
                , Button.primary
                , Button.loading model.busy
                , Button.onClick (Approve a.id)
                , Button.settings settings
                ]
                (tx "Godkjenn" "Approve")
            , Button.view
                [ Button.id "approvals-return"
                , Button.secondary
                , Button.disabled model.busy
                , Button.onClick (Return a.id)
                , Button.settings settings
                ]
                (tx "Returner" "Return")
            ]
        ]
