module Flag.History exposing (Event(..), Model, Msg, compare, enter, init, overlays, update, view)

{-| The history of one flag environment (S15): every saved version as an `AuditLog` entry with the
difference from the version before in words, a table with "Revert to this", and the comparison of the two
environments. A revert makes a new version equal to the chosen one; the dialog asks the comment
production needs.
-}

import Api
import Api.FlagExtras as Extras exposing (Version)
import Api.Flags as Flags exposing (Env)
import Context exposing (Context, Out(..))
import Copy.FlagExtras as Texts
import Flag.Fields as Fields
import Flag.Words as Words
import Html exposing (Html)
import Json.Encode as Encode
import Klar.AuditLog as AuditLog
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Diff as Diff
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Url.Builder


type alias Model =
    { flagKey : String
    , env : String
    , variations : List Flags.Variation
    , versions : Remote (List Version)
    , table : Table.State Int
    , dialog : ConfirmDialog.State
    , target : Int
    , comment : String
    , problem : Bool
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure (List Version))
    | TableMsg Table.Msg
    | Ask Int
    | CommentChanged String
    | Confirm
    | Cancel
    | DialogMsg ConfirmDialog.Msg
    | Reverted Int (Result Api.Failure Env)
    | Retry


type Event
    = Tell Out
    | Stored Env


init : { flagKey : String, env : String, variations : List Flags.Variation } -> Model
init config =
    { flagKey = config.flagKey
    , env = config.env
    , variations = config.variations
    , versions = Remote.NotAsked
    , table = Table.init ("flag-" ++ config.env ++ "-versions")
    , dialog = ConfirmDialog.init ("flag-" ++ config.env ++ "-revert-dialog")
    , target = 0
    , comment = ""
    , problem = False
    , keys = Api.initKeys
    }


enter : Context -> Model -> ( Model, Cmd Msg )
enter context model =
    ( { model | versions = Remote.refresh model.versions }, fetch context model )


fetch : Context -> Model -> Cmd Msg
fetch context model =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = Url.Builder.absolute [ "api", "flags", model.flagKey, "environments", model.env, "versions" ] []
        , key = ""
        , body = Nothing
        , decoder = Extras.versionsDecoder
        , toMsg = Got
        }


current : Model -> Int
current model =
    model.versions |> Remote.toMaybe |> Maybe.andThen (List.filter .current >> List.head) |> Maybe.map .n |> Maybe.withDefault 0


commentOk : Model -> Bool
commentOk model =
    model.env /= "production" || String.length (String.trim model.comment) >= 5


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Event )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        Got (Ok versions) ->
            ( { model | versions = Remote.Loaded versions }, Cmd.none, [] )

        Got (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, [ Tell SessionEnded ] )

            else
                ( { model | versions = Remote.settle model.versions (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            ( { model | versions = Remote.refresh model.versions }, fetch context model, [] )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )

        Ask n ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open ("flag-" ++ model.env ++ "-revert-" ++ String.fromInt n) model.dialog
            in
            ( { model | dialog = dialog, target = n, comment = "", problem = False }, Cmd.map DialogMsg cmd, [] )

        CommentChanged text ->
            ( { model | comment = String.left 500 text, problem = False }, Cmd.none, [] )

        Cancel ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        Confirm ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, [] )

            else if not (commentOk model) then
                ( { model | problem = True }, Cmd.none, [] )

            else
                let
                    ( key, keys ) =
                        Api.takeKey context.keySeed model.keys
                in
                ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }
                , Api.request
                    { locale = Settings.locale context.settings
                    , method = "POST"
                    , path = Url.Builder.absolute [ "api", "flags", model.flagKey, "environments", model.env, "versions", String.fromInt model.target, "revert" ] []
                    , key = key
                    , body =
                        Just
                            (Encode.object
                                [ ( "version", Encode.int (current model) )
                                , ( "comment", Encode.string (String.trim model.comment) )
                                ]
                            )
                    , decoder = Flags.envDecoder
                    , toMsg = Reverted model.target
                    }
                , []
                )

        Reverted n result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Ok env ->
                    let
                        ( closed, closeCmd ) =
                            ConfirmDialog.close settled.dialog
                    in
                    ( { settled | dialog = closed, versions = Remote.refresh settled.versions }
                    , Cmd.batch [ Cmd.map DialogMsg closeCmd, fetch context settled ]
                    , [ Stored env, Tell (Notify Theme.Success (Texts.revertedToast locale n)) ]
                    )

                Err failure ->
                    if failure.status == 401 then
                        ( settled, Cmd.none, [ Tell SessionEnded ] )

                    else
                        ( { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) settled.dialog }, Cmd.none, [] )



-- VIEW


columns : Context -> Bool -> List (Table.Column Version Msg)
columns context mayEdit =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.text (Table.columnId "n") (Texts.colVersion locale) (.n >> String.fromInt) [ Table.width 100 ]
    , Table.text (Table.columnId "by") (Texts.colBy locale) .by [ Table.width 150 ]
    , Table.dateTime (Table.columnId "at") (Texts.colWhen locale) .at [ Table.width 170 ]
    , Table.text (Table.columnId "comment") (Texts.commentLabel locale) .comment [ Table.minWidth 200 ]
    ]
        ++ (if mayEdit then
                [ Table.custom (Table.columnId "revert")
                    (Texts.revert locale)
                    (\v ->
                        if v.current then
                            Text.paragraph (Texts.currentVersion locale v.n)

                        else
                            Button.view
                                [ Button.secondary
                                , Button.small
                                , Button.id ("flag-" ++ "version-" ++ String.fromInt v.n ++ "-revert")
                                , Button.onClick (Ask v.n)
                                , Button.settings context.settings
                                ]
                                (Texts.revert locale)
                    )
                    [ Table.width 200, Table.unsortable ]
                ]

            else
                []
           )


words : Context -> Model -> { locale : Locale, fields : List (Rule.Field ()), variations : List Flags.Variation }
words context model =
    let
        locale =
            Settings.locale context.settings
    in
    { locale = locale, fields = Fields.fields locale, variations = model.variations }


entries : Context -> Model -> List Version -> List (AuditLog.Entry Int)
entries context model versions =
    let
        locale =
            Settings.locale context.settings

        older =
            List.drop 1 versions |> List.map Just
    in
    List.map2
        (\v before ->
            AuditLog.entry { id = v.n, actor = v.by, action = Texts.versionAction locale v.n v.comment, at = v.at }
                |> AuditLog.withDiff (Words.encodedDiff (words context model) (Maybe.map .snapshot before) v.snapshot)
        )
        versions
        (older ++ [ Nothing ])


view : Context -> Bool -> Model -> Html Msg
view context mayEdit model =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.historyLabel locale model.env) ]
        (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
            model.versions
            (\versions ->
                [ Layout.stack [ Layout.gap 3 ]
                    [ Table.view TableMsg
                        [ Table.ariaLabel (Texts.historyLabel locale model.env)
                        , Table.settings context.settings
                        , Table.columns (columns context mayEdit)
                        , Table.remote (Remote.Loaded versions)
                        , Table.rowId Ids.int .n
                        ]
                        model.table
                    , AuditLog.view [ AuditLog.id ("flag-" ++ model.env ++ "-log"), AuditLog.settings context.settings ]
                        { label = Texts.historyLabel locale model.env
                        , ids = Ids.int
                        , entries = Remote.Loaded (entries context model versions)
                        }
                    ]
                ]
            )
        )


{-| The two environments side by side: the newest snapshot of each, from production to staging in words.
-}
compare : Context -> Model -> Model -> Html msg
compare context production staging =
    let
        locale =
            Settings.locale context.settings

        newest model =
            model.versions |> Remote.toMaybe |> Maybe.andThen List.head |> Maybe.map .snapshot
    in
    Card.view [ Card.title (Texts.compareTitle locale) ]
        (case ( newest production, newest staging ) of
            ( Just p, Just s ) ->
                let
                    diff =
                        Words.encodedDiff (words context production) (Just p) s
                in
                if Diff.isEmpty diff then
                    [ Text.paragraph (Texts.compareEmpty locale) ]

                else
                    [ Diff.viewStatic [ Diff.ariaLabel (Texts.compareTitle locale), Diff.settings context.settings ] diff ]

            _ ->
                [ Text.paragraph "…" ]
        )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.body
            [ TextArea.view
                [ TextArea.label (Texts.reasonLabel locale)
                , TextArea.id ("flag-" ++ model.env ++ "-revert-comment")
                , TextArea.value model.comment
                , TextArea.onInput CommentChanged
                , TextArea.hint (Texts.commentHint locale)
                , TextArea.errorMaybe
                    (if model.problem then
                        Just (Texts.commentHint locale)

                     else
                        Nothing
                    )
                , TextArea.rows 2
                , TextArea.settings context.settings
                ]
            ]
        , ConfirmDialog.confirmLabel (Texts.revert locale)
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel Cancel
        , ConfirmDialog.settings context.settings
        ]
        model.dialog
        (Texts.revertTitle locale model.target)
    ]
