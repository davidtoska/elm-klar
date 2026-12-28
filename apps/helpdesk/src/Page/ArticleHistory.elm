module Page.ArticleHistory exposing (Msg, State, init, open, update, view)

{-| The history of an article (screen 16): its versions with who, when and why, the
difference between two of them line by line, and "Restore" for those who publish. Restoring
is a new version with the old text, so nothing is lost.
-}

import Api
import Api.Kb as Kb
import Context exposing (Context, Out(..))
import Copy
import Fmt
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Diff as Diff
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Route


type alias State =
    { id : Int
    , revisions : Remote Kb.Revisions
    , table : Table.State Int
    , from : Select.State Int
    , to : Select.State Int
    , diff : Diff.Diff
    , diffState : Diff.State
    , problem : Maybe String
    , busy : Maybe Int
    , keys : KlarApi.Keys
    }


type Msg
    = Got Int (Result Remote.Problem Kb.Revisions)
    | Retry
    | TableMsg Table.Msg
    | FromMsg (Select.Msg Int)
    | ToMsg (Select.Msg Int)
    | DiffMsg Diff.Msg
    | Restore Int
    | Restored (KlarApi.Reply Kb.Article)


init : KlarApi.Keys -> State
init keys =
    { id = 0
    , revisions = Remote.NotAsked
    , table = Table.init "article-versions"
    , from = Select.init "compare-from"
    , to = Select.init "compare-to"
    , diff = Diff.lines [] "" ""
    , diffState = Diff.init "article-diff"
    , problem = Nothing
    , busy = Nothing
    , keys = keys
    }


open : Locale -> Int -> State -> ( State, Cmd Msg )
open l id state =
    let
        fresh =
            init state.keys
    in
    ( { fresh | id = id, revisions = Remote.Loading }, fetch l id )


fetch : Locale -> Int -> Cmd Msg
fetch l id =
    Api.get l ("/api/kb/articles/" ++ String.fromInt id ++ "/revisions") Kb.revisions (Got id)


find : Remote Kb.Revisions -> Int -> Maybe Kb.Revision
find revisions id =
    Remote.toMaybe revisions |> Maybe.andThen (.items >> List.filter (\r -> r.id == id) >> List.head)


{-| The difference is computed when a choice changes, not on every draw.
-}
compare : State -> State
compare state =
    let
        text choice =
            Select.value choice
                |> Maybe.andThen (find state.revisions)
                |> Maybe.map (\r -> "# " ++ r.title ++ "\n\n" ++ r.body ++ "\n")
                |> Maybe.withDefault ""
    in
    { state | diff = Diff.lines [] (text state.from) (text state.to) }


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    let
        l =
            Context.locale context
    in
    case msg of
        Got id result ->
            if id /= state.id then
                ( state, Cmd.none, Nothing )

            else
                case result of
                    Ok answer ->
                        let
                            nth n =
                                List.drop n answer.items |> List.head |> Maybe.map .id

                            previous =
                                if nth 1 == Nothing then
                                    nth 0

                                else
                                    nth 1
                        in
                        ( compare
                            { state
                                | revisions = Remote.Loaded answer
                                , from = Select.setValue previous state.from
                                , to = Select.setValue (nth 0) state.to
                            }
                        , Cmd.none
                        , Nothing
                        )

                    Err error ->
                        ( { state | revisions = Remote.settle state.revisions (Err error) }, Cmd.none, ended error )

        Retry ->
            ( { state | revisions = Remote.Loading }, fetch l state.id, Nothing )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.table
            in
            ( { state | table = table }, Cmd.map TableMsg cmd, Nothing )

        FromMsg inner ->
            let
                ( from, cmd ) =
                    Select.update inner state.from
            in
            ( chosen state { state | from = from }, Cmd.map FromMsg cmd, Nothing )

        ToMsg inner ->
            let
                ( to, cmd ) =
                    Select.update inner state.to
            in
            ( chosen state { state | to = to }, Cmd.map ToMsg cmd, Nothing )

        DiffMsg inner ->
            let
                ( diffState, cmd ) =
                    Diff.update inner state.diffState
            in
            ( { state | diffState = diffState }, Cmd.map DiffMsg cmd, Nothing )

        Restore revision ->
            case ( state.busy, Remote.toMaybe state.revisions ) of
                ( Nothing, Just answer ) ->
                    let
                        ( next, cmd ) =
                            Api.write l
                                { method = "POST"
                                , url = "/api/kb/articles/" ++ String.fromInt state.id ++ "/restore"
                                , body = Just (E.object [ ( "revisionId", E.int revision ), ( "version", E.int answer.version ) ])
                                }
                                Kb.article
                                Restored
                                state
                    in
                    ( { next | busy = Just revision, problem = Nothing }, cmd, Nothing )

                _ ->
                    ( state, Cmd.none, Nothing )

        Restored reply ->
            case Api.settle reply state of
                ( next, Ok article ) ->
                    ( { next | busy = Nothing }, Cmd.none, Just (Go (Route.KbArticle article.id)) )

                ( next, Err error ) ->
                    -- Someone changed the article meanwhile: show the versions as they are now.
                    ( { next | busy = Nothing, problem = Just (Api.message l error) }, fetch l next.id, ended error )


chosen : State -> State -> State
chosen before after =
    if Select.value before.from == Select.value after.from && Select.value before.to == Select.value after.to then
        after

    else
        compare after


ended : Remote.Problem -> Maybe Out
ended error =
    if KlarApi.sessionEnded error then
        Just SessionEnded

    else
        Nothing


view : Context -> State -> Html Msg
view context state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Artikkelhistorikk" "Article history")
            , PageHeader.subtitle (Remote.toMaybe state.revisions |> Maybe.map .title |> Maybe.withDefault "")
            , PageHeader.backLink { href = Route.href (Route.KbArticle state.id), label = Copy.p l "Tilbake til artikkelen" "Back to the article" }
            ]
        , case state.problem of
            Just text ->
                Alert.view [ Alert.tone Theme.Danger, Alert.title (Copy.p l "Versjonen ble ikke gjenopprettet" "The version was not restored"), Alert.settings settings ] text

            Nothing ->
                Html.text ""
        , versions context state
        , comparison context state
        ]


versions : Context -> State -> Html Msg
versions context state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        id =
            Table.columnId

        answer =
            Remote.toMaybe state.revisions

        newest =
            answer |> Maybe.andThen (.items >> List.head) |> Maybe.map .id

        rowName r =
            Copy.p l "Versjon " "Version " ++ String.fromInt r.version

        restore r =
            if Just r.id == newest then
                []

            else
                [ Button.view
                    [ Button.small
                    , Button.id ("restore-" ++ String.fromInt r.version)
                    , Button.ariaLabel (Copy.p l ("Gjenopprett versjon " ++ String.fromInt r.version) ("Restore version " ++ String.fromInt r.version))
                    , Button.onClick (Restore r.id)
                    , Button.loading (state.busy == Just r.id)
                    , Button.settings settings
                    ]
                    (Copy.p l "Gjenopprett" "Restore")
                ]
    in
    Table.view TableMsg
        [ Table.columns
            ([ Table.int (id "version") (Copy.p l "Versjon" "Version") .version []
             , Table.text (id "at") (Copy.p l "Lagret" "Saved") (.at >> Fmt.dateTime settings) [ Table.unsortable ]
             , Table.text (id "author") (Copy.p l "Av" "By") .authorName []
             , Table.text (id "note") (Copy.p l "Merknad" "Note") .note [ Table.minWidth 200 ]
             ]
                ++ (if Maybe.map .canRestore answer == Just True then
                        [ Table.actions (id "restore") (Copy.p l "Gjenopprett" "Restore") restore [ Table.width 140 ] ]

                    else
                        []
                   )
            )
        , Table.rowId Ids.int .id
        , Table.rowLabel rowName
        , Table.remote (Remote.map .items state.revisions)
        , Table.onRetry Retry
        , Table.ariaLabel (Copy.p l "Versjoner" "Versions")
        , Table.settings settings
        ]
        state.table


comparison : Context -> State -> Html Msg
comparison context state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        items =
            Remote.map .items state.revisions

        option r =
            Select.option r.id (Copy.p l "Versjon " "Version " ++ String.fromInt r.version)
                |> Select.withDescription (r.authorName ++ ", " ++ Fmt.dateTime settings r.at)

        choice id toMsg label =
            Select.view toMsg
                [ Select.label label, Select.remote (Remote.map (List.map option) items), Select.settings settings ]
                id
    in
    Card.view [ Card.title (Copy.p l "Sammenlign versjoner" "Compare versions"), Card.headingLevel 2, Card.id "article-compare" ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                [ choice state.from FromMsg (Copy.p l "Fra versjon" "From version")
                , choice state.to ToMsg (Copy.p l "Til versjon" "To version")
                ]
            , if Remote.isLoaded state.revisions then
                Diff.view DiffMsg
                    [ Diff.ariaLabel (Copy.p l "Forskjell mellom versjonene" "Difference between the versions"), Diff.wrapLines, Diff.settings settings ]
                    state.diffState
                    state.diff

              else
                Html.text ""
            ]
        ]
