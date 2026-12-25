module Page.Features exposing (Model, Msg, enter, init, overlays, update, view)

{-| Features (screen 27, S15). A member sees only the flags with audience `customer`, as two lists,
"Included in your plan" and "Not included", from the production evaluation: no reason, no bucket. Staff
(not impersonating) see every flag that is not archived, evaluated for the tenant in the chosen
environment with the variation, the reason and the bucket, and "Add override" on each row.
-}

import Api
import Api.FlagExtras as Extras exposing (Feature, StaffRow)
import Context exposing (Context, Out(..))
import Copy.FlagExtras as Texts
import Copy.Flags as Flags
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Ui
import Url.Builder


type alias Model =
    { tenantId : Int
    , staff : Bool
    , features : Remote (List Feature)
    , rows : Remote (List StaffRow)
    , env : Select.State String
    , included : Table.State String
    , missing : Table.State String
    , table : Table.State String
    , dialog : ConfirmDialog.State
    , flag : String
    , variation : Select.State String
    , comment : String
    , problem : Bool
    , keys : Api.Keys
    }


type Msg
    = GotFeatures (Result Api.Failure (List Feature))
    | GotRows String (Result Api.Failure (List StaffRow))
    | EnvMsg (Select.Msg String)
    | IncludedMsg Table.Msg
    | MissingMsg Table.Msg
    | TableMsg Table.Msg
    | Ask StaffRow
    | VariationMsg (Select.Msg String)
    | CommentChanged String
    | Confirm
    | Cancel
    | DialogMsg ConfirmDialog.Msg
    | Pinned (Result Api.Failure ())
    | Retry


init : Model
init =
    { tenantId = 0
    , staff = False
    , features = Remote.NotAsked
    , rows = Remote.NotAsked
    , env = Select.init "features-env" |> Select.setValue (Just "production")
    , included = Table.init "features-included"
    , missing = Table.init "features-missing"
    , table = Table.init "features-staff"
    , dialog = ConfirmDialog.init "features-override-dialog"
    , flag = ""
    , variation = Select.init "features-override-variation"
    , comment = ""
    , problem = False
    , keys = Api.initKeys
    }


envName : Model -> String
envName model =
    Select.value model.env |> Maybe.withDefault "production"


enter : Context -> Bool -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context staff tenantId model =
    let
        base =
            if model.tenantId == tenantId && model.staff == staff then
                model

            else
                { init | tenantId = tenantId, staff = staff, keys = Api.initKeys }
    in
    ( { base | features = Remote.refresh base.features, rows = Remote.refresh base.rows }, fetch context base, [] )


fetch : Context -> Model -> Cmd Msg
fetch context model =
    let
        locale =
            Settings.locale context.settings
    in
    if model.staff then
        Api.request
            { locale = locale
            , method = "GET"
            , path = Url.Builder.absolute [ "api", "flags", "evaluate-all" ] [ Url.Builder.int "tenant" model.tenantId, Url.Builder.string "env" (envName model) ]
            , key = ""
            , body = Nothing
            , decoder = Extras.staffRowsDecoder
            , toMsg = GotRows (envName model)
            }

    else
        Api.request
            { locale = locale
            , method = "GET"
            , path = Url.Builder.absolute [ "api", "tenants", String.fromInt model.tenantId, "features" ] []
            , key = ""
            , body = Nothing
            , decoder = Extras.featuresDecoder
            , toMsg = GotFeatures
            }


ended : Api.Failure -> List Out
ended failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        GotFeatures (Ok features) ->
            ( { model | features = Remote.Loaded features }, Cmd.none, [] )

        GotFeatures (Err failure) ->
            ( { model | features = Remote.settle model.features (Err (Api.toProblem failure)) }, Cmd.none, ended failure )

        GotRows env (Ok rows) ->
            if env /= envName model then
                ( model, Cmd.none, [] )

            else
                ( { model | rows = Remote.Loaded rows }, Cmd.none, [] )

        GotRows _ (Err failure) ->
            ( { model | rows = Remote.settle model.rows (Err (Api.toProblem failure)) }, Cmd.none, ended failure )

        Retry ->
            ( { model | features = Remote.refresh model.features, rows = Remote.refresh model.rows }, fetch context model, [] )

        EnvMsg inner ->
            let
                ( env, cmd ) =
                    Select.update inner model.env

                next =
                    { model | env = env }
            in
            if envName next /= envName model then
                ( { next | rows = Remote.refresh next.rows }, Cmd.batch [ Cmd.map EnvMsg cmd, fetch context next ], [] )

            else
                ( next, Cmd.map EnvMsg cmd, [] )

        IncludedMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.included
            in
            ( { model | included = table }, Cmd.map IncludedMsg cmd, [] )

        MissingMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.missing
            in
            ( { model | missing = table }, Cmd.map MissingMsg cmd, [] )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )

        Ask row ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open ("features-override-" ++ row.key) model.dialog
            in
            ( { model
                | dialog = dialog
                , flag = row.key
                , variation = Select.init "features-override-variation" |> Select.setValue (List.head (List.filter (\( k, _ ) -> k /= row.variation) row.variations |> List.map Tuple.first))
                , comment = ""
                , problem = False
              }
            , Cmd.map DialogMsg cmd
            , []
            )

        VariationMsg inner ->
            let
                ( variation, cmd ) =
                    Select.update inner model.variation
            in
            ( { model | variation = variation }, Cmd.map VariationMsg cmd, [] )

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

            else if envName model == "production" && String.length (String.trim model.comment) < 5 then
                ( { model | problem = True }, Cmd.none, [] )

            else
                case Select.value model.variation of
                    Just variation ->
                        let
                            ( key, keys ) =
                                Api.takeKey context.keySeed model.keys
                        in
                        ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }
                        , Api.request
                            { locale = locale
                            , method = "PUT"
                            , path = Url.Builder.absolute [ "api", "flags", model.flag, "environments", envName model, "overrides", String.fromInt model.tenantId ] []
                            , key = key
                            , body = Just (Encode.object [ ( "variation", Encode.string variation ), ( "note", Encode.string "" ), ( "comment", Encode.string (String.trim model.comment) ) ])
                            , decoder = Decode.succeed ()
                            , toMsg = Pinned
                            }
                        , []
                        )

                    Nothing ->
                        ( { model | problem = True }, Cmd.none, [] )

        Pinned result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Ok () ->
                    let
                        ( closed, closeCmd ) =
                            ConfirmDialog.close settled.dialog
                    in
                    ( { settled | dialog = closed }
                    , Cmd.batch [ Cmd.map DialogMsg closeCmd, fetch context settled ]
                    , [ Notify Theme.Success (Texts.addedToast locale settled.flag) ]
                    )

                Err failure ->
                    ( { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) settled.dialog }, Cmd.none, ended failure )



-- VIEW


featureTable : Context -> String -> Table.State String -> (Table.Msg -> Msg) -> Bool -> List Feature -> Html Msg
featureTable context label state toMsg included features =
    let
        locale =
            Settings.locale context.settings
    in
    Table.view toMsg
        [ Table.ariaLabel label
        , Table.settings context.settings
        , Table.columns
            ([ Table.text (Table.columnId "name") (Texts.colFlag locale) .name [ Table.minWidth 220 ] ]
                ++ (if included then
                        []

                    else
                        [ Table.text (Table.columnId "plan") (Texts.availableOn locale "") (\f -> Texts.availableOn locale f.availableOn) [ Table.width 220 ] ]
                   )
            )
        , Table.remote (Remote.Loaded features)
        , Table.rowId Ids.string .key
        ]
        state


memberView : Context -> Model -> List Feature -> Html Msg
memberView context model features =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Card.view [ Card.title (Texts.featuresIncluded locale) ]
            [ featureTable context (Texts.featuresIncluded locale) model.included IncludedMsg True (List.filter .included features) ]
        , Card.view [ Card.title (Texts.featuresNotIncluded locale) ]
            [ featureTable context (Texts.featuresNotIncluded locale) model.missing MissingMsg False (List.filter (.included >> not) features) ]
        ]


staffColumns : Context -> Bool -> List (Table.Column StaffRow Msg)
staffColumns context mayEdit =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.text (Table.columnId "name") (Texts.colFlag locale) (\r -> r.name ++ " (" ++ r.key ++ ")") [ Table.minWidth 240 ]
    , Table.text (Table.columnId "variation") (Texts.variationLabel locale) .variationName [ Table.width 120 ]
    , Table.text (Table.columnId "reason") (Texts.colReason locale) (\r -> Texts.reasonText locale r) [ Table.width 130 ]
    , Table.text (Table.columnId "bucket") (Texts.colBucket locale) (\r -> r.bucket |> Maybe.map (Format.decimal locale 2) |> Maybe.withDefault "") [ Table.width 100 ]
    ]
        ++ (if mayEdit then
                [ Table.custom (Table.columnId "override")
                    (Texts.overrideAction locale)
                    (\r ->
                        Button.view
                            [ Button.secondary
                            , Button.small
                            , Button.id ("features-" ++ r.key ++ "-override")
                            , Button.onClick (Ask r)
                            , Button.settings context.settings
                            ]
                            (Texts.addOverride locale)
                    )
                    [ Table.width 170, Table.unsortable ]
                ]

            else
                []
           )


staffView : Context -> Model -> List StaffRow -> Html Msg
staffView context model rows =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.stack [ Layout.gap 3 ]
        [ Select.view EnvMsg
            [ Select.options [ Select.option "production" (Flags.envName locale "production"), Select.option "staging" (Flags.envName locale "staging") ]
            , Select.label (Texts.staffEnvLabel locale)
            , Select.settings context.settings
            ]
            model.env
        , Table.view TableMsg
            [ Table.ariaLabel (Texts.featuresTitle locale)
            , Table.settings context.settings
            , Table.columns (staffColumns context (Context.can context "flag.write" && (envName model /= "production" || Context.can context "flag.publish")))
            , Table.remote (Remote.Loaded rows)
            , Table.rowId Ids.string .key
            ]
            model.table
        ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header =
        Ui.pageHeader
            { title = Texts.featuresTitle locale
            , subtitle =
                if model.staff then
                    Texts.staffIntro locale

                else
                    Texts.featuresIntro locale
            , actions = []
            }
    , body =
        if model.staff then
            Layout.stack [ Layout.gap 4 ]
                (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ] model.rows (\rows -> [ staffView context model rows ]))

        else
            Layout.stack [ Layout.gap 4 ]
                (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ] model.features (\features -> [ memberView context model features ]))
    }


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings

        variations =
            model.rows
                |> Remote.toMaybe
                |> Maybe.andThen (List.filter (\r -> r.key == model.flag) >> List.head)
                |> Maybe.map .variations
                |> Maybe.withDefault []
    in
    if model.staff then
        [ ConfirmDialog.view DialogMsg
            [ ConfirmDialog.body
                [ Layout.stack [ Layout.gap 2 ]
                    [ Select.view VariationMsg
                        [ Select.options (List.map (\( k, n ) -> Select.option k n) variations)
                        , Select.label (Texts.variationLabel locale)
                        , Select.settings context.settings
                        ]
                        model.variation
                    , TextArea.view
                        [ TextArea.label (Texts.reasonLabel locale)
                        , TextArea.id "features-override-comment"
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
                ]
            , ConfirmDialog.confirmLabel (Texts.addOverride locale)
            , ConfirmDialog.onConfirm Confirm
            , ConfirmDialog.onCancel Cancel
            , ConfirmDialog.settings context.settings
            ]
            model.dialog
            (Texts.addOverride locale ++ ": " ++ model.flag)
        ]

    else
        []
