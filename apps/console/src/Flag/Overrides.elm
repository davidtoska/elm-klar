module Flag.Overrides exposing (Event(..), Model, Msg, enter, init, update, view)

{-| The overrides of one flag environment (S15): the tenants that are pinned to a variation, a table
of them, and for a person who may change the environment the form that pins one more (a tenant
`Select` with a server search, a variation, a note, and in production a comment).
-}

import Api
import Api.FlagExtras as Extras exposing (Override)
import Api.Flags as Flags
import Browser.Dom
import Context exposing (Context, Out(..))
import Copy.FlagExtras as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Task
import Url.Builder


type alias Model =
    { flagKey : String
    , env : String
    , variations : List Flags.Variation
    , items : Remote (List Override)
    , table : Table.State Int
    , tenant : Select.State Int
    , options : Remote (List (Select.Option Int))
    , names : Dict Int String
    , variation : Select.State String
    , note : String
    , comment : String
    , busy : Bool
    , showProblems : Bool
    , failure : Maybe String
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure (List Override))
    | TableMsg Table.Msg
    | TenantMsg (Select.Msg Int)
    | GotOptions String (Result Api.Failure (List Flags.TenantOption))
    | VariationMsg (Select.Msg String)
    | NoteChanged String
    | CommentChanged String
    | Add
    | Added String (Result Api.Failure ())
    | Remove Int
    | Removed (Result Api.Failure ())
    | Retry
    | Focused


type Event
    = Tell Out
    | Changed


init : { flagKey : String, env : String, variations : List Flags.Variation } -> Model
init config =
    { flagKey = config.flagKey
    , env = config.env
    , variations = config.variations
    , items = Remote.NotAsked
    , table = Table.init ("flag-" ++ config.env ++ "-overrides")
    , tenant = Select.init ("flag-" ++ config.env ++ "-override-tenant")
    , options = Remote.NotAsked
    , names = Dict.empty
    , variation =
        Select.init ("flag-" ++ config.env ++ "-override-variation")
            |> Select.setValue (config.variations |> List.head |> Maybe.map .key)
    , note = ""
    , comment = ""
    , busy = False
    , showProblems = False
    , failure = Nothing
    , keys = Api.initKeys
    }


path : Model -> List String -> String
path model rest =
    Url.Builder.absolute ([ "api", "flags", model.flagKey, "environments", model.env, "overrides" ] ++ rest) []


{-| Asks for the list (and the first tenants of the picker).
-}
enter : Context -> Model -> ( Model, Cmd Msg )
enter context model =
    ( { model | items = Remote.refresh model.items }
    , Cmd.batch [ fetch context model, fetchOptions context "" ]
    )


fetch : Context -> Model -> Cmd Msg
fetch context model =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = path model []
        , key = ""
        , body = Nothing
        , decoder = Extras.overridesDecoder
        , toMsg = Got
        }


fetchOptions : Context -> String -> Cmd Msg
fetchOptions context query =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = Url.Builder.absolute [ "api", "tenants", "options" ] [ Url.Builder.string "q" query ]
        , key = ""
        , body = Nothing
        , decoder = Flags.optionsDecoder
        , toMsg = GotOptions query
        }


needsComment : Model -> Bool
needsComment model =
    model.env == "production"


commentOk : Model -> Bool
commentOk model =
    not (needsComment model) || String.length (String.trim model.comment) >= 5


focus : String -> Cmd Msg
focus id =
    Task.attempt (\_ -> Focused) (Browser.Dom.focus id)


fail : Api.Failure -> ( Maybe String, List Event )
fail failure =
    if failure.status == 401 then
        ( Nothing, [ Tell SessionEnded ] )

    else
        ( Just failure.message, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Event )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        Got (Ok items) ->
            ( { model | items = Remote.Loaded items }, Cmd.none, [] )

        Got (Err failure) ->
            let
                ( _, events ) =
                    fail failure
            in
            ( { model | items = Remote.settle model.items (Err (Api.toProblem failure)) }, Cmd.none, events )

        Focused ->
            ( model, Cmd.none, [] )

        Retry ->
            ( { model | items = Remote.refresh model.items }, fetch context model, [] )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )

        TenantMsg inner ->
            let
                ( tenant, cmd ) =
                    Select.update inner model.tenant

                searched =
                    Select.query tenant /= Select.query model.tenant
            in
            ( { model
                | tenant = tenant
                , options =
                    if searched then
                        Remote.refresh model.options

                    else
                        model.options
              }
            , Cmd.batch
                [ Cmd.map TenantMsg cmd
                , if searched then
                    fetchOptions context (Select.query tenant)

                  else
                    Cmd.none
                ]
            , []
            )

        GotOptions query (Ok options) ->
            if query /= Select.query model.tenant then
                ( model, Cmd.none, [] )

            else
                ( { model | names = List.foldl (\o -> Dict.insert o.id o.name) model.names options, options = Remote.Loaded (List.map (\o -> Select.option o.id (o.name ++ " (" ++ o.slug ++ ")")) options) }, Cmd.none, [] )

        GotOptions query (Err failure) ->
            if query /= Select.query model.tenant then
                ( model, Cmd.none, [] )

            else
                let
                    ( _, events ) =
                        fail failure
                in
                ( { model | options = Remote.settle model.options (Err (Api.toProblem failure)) }, Cmd.none, events )

        VariationMsg inner ->
            let
                ( variation, cmd ) =
                    Select.update inner model.variation
            in
            ( { model | variation = variation }, Cmd.map VariationMsg cmd, [] )

        NoteChanged note ->
            ( { model | note = note }, Cmd.none, [] )

        CommentChanged comment ->
            ( { model | comment = comment }, Cmd.none, [] )

        Add ->
            case ( Select.value model.tenant, Select.value model.variation ) of
                ( Just tenantId, Just variation ) ->
                    if model.busy then
                        ( model, Cmd.none, [] )

                    else if not (commentOk model) then
                        ( { model | showProblems = True }, focus ("flag-" ++ model.env ++ "-override-comment"), [] )

                    else
                        let
                            ( key, keys ) =
                                Api.takeKey context.keySeed model.keys

                            name =
                                Dict.get tenantId model.names |> Maybe.withDefault ""
                        in
                        ( { model | busy = True, keys = keys, failure = Nothing }
                        , Api.request
                            { locale = locale
                            , method = "PUT"
                            , path = path model [ String.fromInt tenantId ]
                            , key = key
                            , body = Just (Encode.object [ ( "variation", Encode.string variation ), ( "note", Encode.string model.note ), ( "comment", Encode.string (String.trim model.comment) ) ])
                            , decoder = Decode.succeed ()
                            , toMsg = Added name
                            }
                        , []
                        )

                _ ->
                    ( { model | showProblems = True }, focus ("flag-" ++ model.env ++ "-override-tenant"), [] )

        Added name result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok () ->
                    ( { model | busy = False, keys = keys, note = "", comment = "", showProblems = False, tenant = Select.setValue Nothing model.tenant }
                    , fetch context model
                    , [ Tell (Notify Theme.Success (Texts.addedToast locale name)), Changed ]
                    )

                Err failure ->
                    let
                        ( message, events ) =
                            fail failure
                    in
                    ( { model | busy = False, keys = keys, failure = message }, Cmd.none, events )

        Remove tenantId ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    ( key, keys ) =
                        Api.takeKey context.keySeed model.keys
                in
                ( { model | busy = True, keys = keys, failure = Nothing }
                , Api.request
                    { locale = locale
                    , method = "DELETE"
                    , path = path model [ String.fromInt tenantId ]
                    , key = key
                    , body = Nothing
                    , decoder = Decode.succeed ()
                    , toMsg = Removed
                    }
                , []
                )

        Removed result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok () ->
                    -- the row goes, and its button with the focus
                    ( { model | busy = False, keys = keys }
                    , Cmd.batch [ fetch context model, Cmd.map TableMsg (Table.focus model.table) ]
                    , [ Tell (Notify Theme.Success (Texts.removedToast locale)), Changed ]
                    )

                Err failure ->
                    let
                        ( message, events ) =
                            fail failure
                    in
                    ( { model | busy = False, keys = keys, failure = message }, Cmd.none, events )



-- VIEW


columns : Context -> Bool -> List (Table.Column Override Msg)
columns context mayEdit =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.text (Table.columnId "tenant") (Texts.colTenant locale) .tenant [ Table.minWidth 180 ]
    , Table.text (Table.columnId "variation") (Texts.colVariation locale) .variationName [ Table.width 120 ]
    , Table.text (Table.columnId "note") (Texts.colNote locale) .note [ Table.minWidth 160 ]
    , Table.text (Table.columnId "by") (Texts.colBy locale) .by [ Table.width 140 ]
    , Table.dateTime (Table.columnId "at") (Texts.colWhen locale) .at [ Table.width 170 ]
    ]
        ++ (if mayEdit then
                [ Table.custom (Table.columnId "remove")
                    (Texts.colRemove locale)
                    (\o ->
                        Button.view
                            [ Button.ghost
                            , Button.small
                            , Button.id ("flag-" ++ String.fromInt o.tenantId ++ "-override-remove")
                            , Button.ariaLabel (Texts.removeOverride locale o.tenant)
                            , Button.onClick (Remove o.tenantId)
                            , Button.settings context.settings
                            ]
                            "×"
                    )
                    [ Table.width 90, Table.unsortable ]
                ]

            else
                []
           )


view : Context -> Bool -> Model -> Html Msg
view context mayEdit model =
    let
        locale =
            Settings.locale context.settings

        id =
            "flag-" ++ model.env ++ "-override"

        problem wrong text =
            if model.showProblems && wrong then
                Just text

            else
                Nothing

        pinned =
            model.variations |> List.map (\v -> Select.option v.key v.name)

        form =
            Layout.stack [ Layout.gap 2 ]
                ([ Select.view TenantMsg
                    [ Select.serverSearch
                    , Select.remote model.options
                    , Select.label (Texts.overrideTenantLabel locale)
                    , Select.required
                    , Select.errorMaybe (problem (Select.value model.tenant == Nothing) (Texts.chooseTenant locale))
                    , Select.settings context.settings
                    ]
                    model.tenant
                 , Select.view VariationMsg
                    [ Select.options pinned
                    , Select.label (Texts.variationLabel locale)
                    , Select.settings context.settings
                    ]
                    model.variation
                 , TextInput.view
                    [ TextInput.label (Texts.noteLabel locale)
                    , TextInput.id (id ++ "-note")
                    , TextInput.value model.note
                    , TextInput.onInput NoteChanged
                    , TextInput.maxLength 200
                    , TextInput.settings context.settings
                    ]
                 ]
                    ++ (if needsComment model then
                            [ TextInput.view
                                [ TextInput.label (Texts.overrideCommentLabel locale)
                                , TextInput.id (id ++ "-comment")
                                , TextInput.value model.comment
                                , TextInput.onInput CommentChanged
                                , TextInput.required
                                , TextInput.hint (Texts.commentHint locale)
                                , TextInput.errorMaybe (problem (not (commentOk model)) (Texts.commentError locale))
                                , TextInput.settings context.settings
                                ]
                            ]

                        else
                            []
                       )
                    ++ [ case model.failure of
                            Just message ->
                                Text.paragraph message

                            Nothing ->
                                Html.text ""
                       , Layout.row [ Layout.gap 2 ]
                            [ Button.view
                                [ Button.primary
                                , Button.id (id ++ "-add")
                                , Button.onClick Add
                                , Button.settings context.settings
                                ]
                                (Texts.addOverride locale)
                            ]
                       ]
                )
    in
    Card.view [ Card.title (Texts.overridesTitle locale) ]
        (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
            model.items
            (\items ->
                [ Layout.stack [ Layout.gap 3 ]
                    ([ Table.view TableMsg
                        [ Table.ariaLabel (Texts.overridesLabel locale)
                        , Table.settings context.settings
                        , Table.columns (columns context mayEdit)
                        , Table.remote (Remote.Loaded items)
                        , Table.rowId Ids.int .tenantId
                        , Table.emptyState [ EmptyState.title (Texts.noOverrides locale) ]
                        ]
                        model.table
                     ]
                        ++ (if mayEdit then
                                [ form ]

                            else
                                []
                           )
                    )
                ]
            )
        )
