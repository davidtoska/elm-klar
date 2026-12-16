module Page.Flags exposing (Model, Msg, enter, init, overlays, update, view)

{-| Every flag with its state per environment (screen 25): a `ServerList` whose query lives in the
address, filters on state, audience, stale and differs, and a "New flag" dialog that checks the key
while it is typed. A flag opens on its own page.
-}

import Api
import Api.Flags as Flags exposing (Row)
import Api.Json as Json
import Context exposing (Context, Out(..))
import Copy.Flags as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Rule as Rule
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route
import Ui
import Url.Builder


type KeyState
    = Unchecked
    | Checking
    | Free
    | Refused String


type alias Model =
    { list : ServerList.State String Row
    , shown : Maybe String
    , keys : Api.Keys
    , dialog : Modal.State
    , newKey : String
    , newName : String
    , newDescription : String
    , newVariations : String
    , audience : Select.State String
    , kind : Select.State String
    , keyState : KeyState
    , errors : Dict String String
    , busy : Bool
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Row))
    | Open Row
    | OpenNew
    | DialogMsg Modal.Msg
    | CloseNew
    | KeyInput String
    | NameInput String
    | DescriptionInput String
    | VariationsInput String
    | AudienceMsg (Select.Msg String)
    | KindMsg (Select.Msg String)
    | KeyChecked String (Result Api.Failure Flags.KeyCheck)
    | Create
    | Created (Result Api.Failure Flags.Detail)


init : Model
init =
    { list = (ServerList.init "flags" []).state
    , shown = Nothing
    , keys = Api.initKeys "flags"
    , dialog = Modal.init "new-flag-dialog"
    , newKey = ""
    , newName = ""
    , newDescription = ""
    , newVariations = ""
    , audience = Select.init "new-flag-audience" |> Select.setValue (Just "internal")
    , kind = Select.init "new-flag-kind" |> Select.setValue (Just "boolean")
    , keyState = Unchecked
    , errors = Dict.empty
    , busy = False
    }


enter : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context query model =
    let
        base =
            if model.keys.seed == "flags" then
                { model | keys = Api.initKeys (context.keySeed ++ "-flags") }

            else
                model

        step =
            ServerList.fromQueryString query base.list
    in
    if base.shown == Just (ServerList.toQueryString step.state) then
        ( base, Cmd.none, [] )

    else
        follow context base step


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, [ SessionEnded ] )

                    else
                        follow context model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

                Ok answer ->
                    follow context model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        Open row ->
            ( model, Cmd.none, [ Go (Route.href (Route.Flag row.key)) ] )

        OpenNew ->
            let
                ( dialog, cmd ) =
                    Modal.open "flags-new" model.dialog
            in
            ( { init | list = model.list, shown = model.shown, keys = model.keys, dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        CloseNew ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        KeyInput text ->
            let
                key =
                    String.toLower text
            in
            if String.isEmpty key then
                ( { model | newKey = key, keyState = Unchecked }, Cmd.none, [] )

            else
                ( { model | newKey = key, keyState = Checking, errors = Dict.remove "key" model.errors }
                , Api.request
                    { locale = locale
                    , method = "GET"
                    , path = Url.Builder.absolute [ "api", "flags", "key-available" ] [ Url.Builder.string "key" key ]
                    , key = ""
                    , body = Nothing
                    , decoder = Flags.keyCheckDecoder
                    , toMsg = KeyChecked key
                    }
                , []
                )

        KeyChecked key result ->
            if key /= model.newKey then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok check ->
                        ( { model | keyState = keyStateOf check }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | keyState = Unchecked }, Cmd.none, [] )

        NameInput text ->
            ( { model | newName = text }, Cmd.none, [] )

        DescriptionInput text ->
            ( { model | newDescription = text }, Cmd.none, [] )

        VariationsInput text ->
            ( { model | newVariations = text }, Cmd.none, [] )

        AudienceMsg inner ->
            let
                ( audience, cmd ) =
                    Select.update inner model.audience
            in
            ( { model | audience = audience }, Cmd.map AudienceMsg cmd, [] )

        KindMsg inner ->
            let
                ( kind, cmd ) =
                    Select.update inner model.kind
            in
            ( { model | kind = kind }, Cmd.map KindMsg cmd, [] )

        Create ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    ( key, keys ) =
                        Api.takeKey model.keys
                in
                ( { model | busy = True, keys = keys, errors = Dict.empty }
                , Api.request
                    { locale = locale
                    , method = "POST"
                    , path = "/api/flags"
                    , key = key
                    , body =
                        Just
                            (Flags.newFlagBody
                                { key = model.newKey
                                , name = model.newName
                                , description = model.newDescription
                                , audience = Maybe.withDefault "internal" (Select.value model.audience)
                                , kind = Maybe.withDefault "boolean" (Select.value model.kind)
                                , variationKeys = model.newVariations |> String.split "," |> List.map String.trim |> List.filter (not << String.isEmpty)
                                }
                            )
                    , decoder = Flags.detailDecoder
                    , toMsg = Created
                    }
                , []
                )

        Created result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, busy = False }
            in
            case result of
                Ok flag ->
                    let
                        ( dialog, cmd ) =
                            Modal.close settled.dialog
                    in
                    ( { settled | dialog = dialog }
                    , Cmd.map DialogMsg cmd
                    , [ Notify Theme.Success (Texts.createdToast locale flag.key), Go (Route.href (Route.Flag flag.key)) ]
                    )

                Err failure ->
                    if failure.status == 401 then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else
                        ( { settled | errors = failure.fields, keyState = keyStateAfter failure settled.keyState }
                        , Cmd.none
                        , if failure.status == 422 then
                            []

                          else
                            [ Notify Theme.Danger failure.message ]
                        )


keyStateOf : Flags.KeyCheck -> KeyState
keyStateOf check =
    if check.available then
        Free

    else
        Refused check.reason


keyStateAfter : Api.Failure -> KeyState -> KeyState
keyStateAfter failure state =
    case Api.fieldMessage "key" failure of
        Just message ->
            Refused message

        Nothing ->
            state


follow : Context -> Model -> ServerList.Step String Row -> ( Model, Cmd Msg, List Out )
follow context model step =
    let
        locale =
            Settings.locale context.settings
    in
    ( { model
        | list = step.state
        , shown =
            if List.isEmpty step.requests then
                model.shown

            else
                Just (ServerList.toQueryString step.state)
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map
                (\request ->
                    Api.request
                        { locale = locale
                        , method = "GET"
                        , path = Api.listUrl "flags" (Flags.listParams (fields locale) request) request
                        , key = ""
                        , body = Nothing
                        , decoder = Json.answer Flags.rowDecoder
                        , toMsg = Answered request
                        }
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (withQuery (ServerList.toQueryString step.state)) ]
    )


withQuery : String -> String
withQuery query =
    if String.isEmpty query then
        Route.href Route.Flags

    else
        Route.href Route.Flags ++ "?" ++ query


onOff : Locale -> List Rule.Choice
onOff locale =
    [ { value = "on", label = Texts.stateOn locale }, { value = "off", label = Texts.enabledOff locale } ]


fields : Locale -> List (Rule.Field Row)
fields locale =
    [ Rule.choiceField "production" (Texts.filterProduction locale) (onOff locale) (\r -> onOffOf r.productionOn)
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "staging" (Texts.filterStaging locale) (onOff locale) (\r -> onOffOf r.stagingOn)
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "audience"
        (Texts.filterAudience locale)
        [ { value = "internal", label = Texts.audienceName locale "internal" }, { value = "customer", label = Texts.audienceName locale "customer" } ]
        .audience
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "stale" (Texts.filterStale locale) [ { value = "true", label = Texts.yes locale } ] (\r -> boolText r.stale)
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "differs" (Texts.filterDiffers locale) [ { value = "true", label = Texts.yes locale } ] (\r -> boolText r.differs)
        |> Rule.withOperators [ Rule.Is ]
    ]


onOffOf : Bool -> String
onOffOf on =
    if on then
        "on"

    else
        "off"


boolText : Bool -> String
boolText b =
    if b then
        "true"

    else
        "false"


envBadge : Locale -> Bool -> Int -> ( Theme.Tone, String )
envBadge locale on percent =
    if on then
        ( Theme.Success, Texts.enabledOn locale percent )

    else
        ( Theme.Neutral, Texts.enabledOff locale )


statusText : Locale -> Row -> String
statusText locale row =
    [ ( row.archived, Texts.archivedBadge locale ), ( row.stale, Texts.staleBadge locale ), ( row.differs, Texts.differsBadge locale ) ]
        |> List.filter Tuple.first
        |> List.map Tuple.second
        |> String.join ", "


columns : Locale -> List (Table.Column Row Msg)
columns locale =
    [ Table.text (Table.columnId "key") (Texts.colFlag locale) (\r -> r.name ++ " (" ++ r.key ++ ")") [ Table.minWidth 260 ]
    , Table.badge (Table.columnId "audience")
        (Texts.colAudience locale)
        (\r ->
            ( if r.audience == "customer" then
                Theme.Info

              else
                Theme.Neutral
            , Texts.audienceName locale r.audience
            )
        )
        [ Table.width 130, Table.unsortable ]
    , Table.text (Table.columnId "kind") (Texts.colKind locale) (\r -> Texts.kindName locale r.kind) [ Table.width 100, Table.unsortable ]
    , Table.text (Table.columnId "tags") (Texts.colTags locale) (\r -> String.join ", " r.tags) [ Table.width 180, Table.unsortable ]
    , Table.text (Table.columnId "owner") (Texts.colOwner locale) .owner [ Table.width 150, Table.unsortable ]
    , Table.badge (Table.columnId "production") (Texts.colProduction locale) (\r -> envBadge locale r.productionOn r.productionPercent) [ Table.width 140, Table.unsortable ]
    , Table.badge (Table.columnId "staging") (Texts.colStaging locale) (\r -> envBadge locale r.stagingOn r.stagingPercent) [ Table.width 140, Table.unsortable ]
    , Table.text (Table.columnId "status") (Texts.colStatus locale) (statusText locale) [ Table.width 160, Table.unsortable ]
    , Table.dateTime (Table.columnId "updated") (Texts.colUpdated locale) .updatedAt [ Table.width 170 ]
    ]


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings

        keyHint =
            case model.keyState of
                Unchecked ->
                    Texts.keyHint locale

                Checking ->
                    Texts.keyChecking locale

                Free ->
                    Texts.keyAvailable locale

                Refused _ ->
                    Texts.keyHint locale

        keyError =
            case model.keyState of
                Refused "taken" ->
                    Just (Texts.keyTaken locale)

                Refused "format" ->
                    Just (Texts.keyFormat locale)

                Refused message ->
                    Just message

                _ ->
                    Dict.get "key" model.errors

        isText =
            Select.value model.kind == Just "string"
    in
    [ Modal.view DialogMsg
        [ Modal.small
        , Modal.onRequestClose CloseNew
        , Modal.busy model.busy
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "new-flag-cancel", Button.onClick CloseNew, Button.settings context.settings ] (Texts.cancel locale)
            , Button.view
                [ Button.primary
                , Button.id "new-flag-create"
                , Button.loading model.busy
                , Button.disabled (model.keyState == Checking)
                , Button.onClick Create
                , Button.settings context.settings
                ]
                (Texts.create locale)
            ]
        , Modal.settings context.settings
        ]
        model.dialog
        (Texts.newFlagTitle locale)
        [ Layout.stack [ Layout.gap 3 ]
            ([ TextInput.view
                [ TextInput.id "new-flag-key"
                , TextInput.label (Texts.keyLabel locale)
                , TextInput.hint keyHint
                , TextInput.value model.newKey
                , TextInput.onInput KeyInput
                , TextInput.errorMaybe keyError
                , TextInput.settings context.settings
                ]
             , TextInput.view
                [ TextInput.id "new-flag-name"
                , TextInput.label (Texts.nameLabel locale)
                , TextInput.value model.newName
                , TextInput.onInput NameInput
                , TextInput.errorMaybe (Dict.get "name" model.errors)
                , TextInput.settings context.settings
                ]
             , TextInput.view
                [ TextInput.id "new-flag-description"
                , TextInput.label (Texts.descriptionLabel locale)
                , TextInput.value model.newDescription
                , TextInput.onInput DescriptionInput
                , TextInput.errorMaybe (Dict.get "description" model.errors)
                , TextInput.settings context.settings
                ]
             , Select.view AudienceMsg
                [ Select.options [ Select.option "internal" (Texts.audienceName locale "internal"), Select.option "customer" (Texts.audienceName locale "customer") ]
                , Select.label (Texts.colAudience locale)
                , Select.errorMaybe (Dict.get "audience" model.errors)
                , Select.settings context.settings
                ]
                model.audience
             , Select.view KindMsg
                [ Select.options [ Select.option "boolean" (Texts.kindName locale "boolean"), Select.option "string" (Texts.kindName locale "string") ]
                , Select.label (Texts.colKind locale)
                , Select.errorMaybe (Dict.get "kind" model.errors)
                , Select.settings context.settings
                ]
                model.kind
             ]
                ++ (if isText then
                        [ TextInput.view
                            [ TextInput.id "new-flag-variations"
                            , TextInput.label (Texts.variationsLabel locale)
                            , TextInput.hint (Texts.variationsHint locale)
                            , TextInput.value model.newVariations
                            , TextInput.onInput VariationsInput
                            , TextInput.errorMaybe (Dict.get "variations" model.errors)
                            , TextInput.settings context.settings
                            ]
                        ]

                    else
                        []
                   )
            )
        ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        actions =
            if Context.can context "flag.write" then
                [ Button.view
                    [ Button.primary
                    , Button.id "flags-new"
                    , Button.icon Icon.plus
                    , Button.onClick OpenNew
                    , Button.settings context.settings
                    ]
                    (Texts.newFlag locale)
                ]

            else
                []
    in
    { header = Ui.pageHeader { title = Texts.title locale, subtitle = Texts.intro locale, actions = actions }
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.ariaLabel (Texts.filterBarLabel locale)
                , FilterBar.settings context.settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (Texts.tableLabel locale)
                , Table.settings context.settings
                , Table.columns (columns locale)
                , Table.rowId Ids.string .key
                , Table.searchable
                , Table.searchPlaceholder (Texts.searchPlaceholder locale)
                , Table.onRowClick Open
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.emptyState [ EmptyState.title (Texts.emptyTitle locale), EmptyState.description (Texts.emptyText locale) ]
                ]
                model.list
            ]
    }
