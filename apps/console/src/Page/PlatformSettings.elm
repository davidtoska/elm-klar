module Page.PlatformSettings exposing (Model, Msg, dunningProblem, enter, firstProblem, init, isDirty, update, view)

{-| Platform settings (screen 43, part two): the seller on every invoice (the organisation
number is masked and checked), the dunning days as rows, the payment terms and the five message
templates in a `MarkdownEditor`, each with a preview filled from a sample invoice. Saved with
the version that was read; a 409 opens the `ConflictResolver` with base, yours and theirs. The page is
several screens long with Save at the end, so a refusal takes the focus to what it is about.
-}

import Api
import Api.Admin as Admin exposing (Settings)
import Context exposing (Context, Out(..))
import Copy.Admin as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.MarkdownEditor as MarkdownEditor
import Klar.MaskedInput as MaskedInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Ui


type alias Model =
    { base : Remote Settings
    , latest : Remote Settings
    , name : String
    , address : String
    , org : MaskedInput.State
    , terms : String
    , dunning : List String
    , subjects : Dict String String
    , editors : Dict String MarkdownEditor.State
    , conflict : ConflictResolver.State
    , errors : Dict String String
    , busy : Bool
    , dirty : Bool
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure Settings)
    | Retry
    | NameInput String
    | AddressInput String
    | OrgMsg MaskedInput.Msg
    | TermsInput String
    | DunningInput Int String
    | SubjectInput String String
    | EditorMsg String MarkdownEditor.Msg
    | Save
    | Saved (Result Api.Failure Settings)
    | GotLatest (Result Api.Failure Settings)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( String, Maybe String ))


kinds : List String
kinds =
    [ "invitation", "invoice", "dunning1", "dunning2", "dunning3" ]


init : Model
init =
    { base = Remote.NotAsked
    , latest = Remote.NotAsked
    , name = ""
    , address = ""
    , org = MaskedInput.init "settings-org" MaskedInput.norwegianOrganisationNumber
    , terms = ""
    , dunning = [ "", "", "" ]
    , subjects = Dict.empty
    , editors = Dict.fromList (List.map (\k -> ( k, MarkdownEditor.init ("settings-template-" ++ k) )) kinds)
    , conflict = ConflictResolver.init "settings-conflict"
    , errors = Dict.empty
    , busy = False
    , dirty = False
    , keys = Api.initKeys
    }


isDirty : Model -> Bool
isDirty model =
    model.dirty


fetch : Context -> (Result Api.Failure Settings -> Msg) -> Cmd Msg
fetch context toMsg =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/platform-settings"
        , key = ""
        , body = Nothing
        , decoder = Admin.settingsDecoder
        , toMsg = toMsg
        }


enter : Context -> Model -> ( Model, Cmd Msg, List Out )
enter context model =
    if model.dirty then
        ( model, Cmd.none, [] )

    else
        ( { model | base = Remote.refresh model.base, keys = Api.initKeys }, fetch context Got, [] )


{-| The form written from the server's settings.
-}
fill : Settings -> Model -> Model
fill s model =
    { model
        | name = s.sellerName
        , address = s.sellerAddress
        , org = MaskedInput.setValue (Just (String.filter Char.isDigit s.sellerOrgNumber)) model.org
        , terms = String.fromInt s.paymentTermsDays
        , dunning = List.map String.fromInt s.dunningDays
        , subjects = Dict.map (\_ t -> t.subject) s.templates
        , editors =
            Dict.fromList
                (List.map
                    (\k ->
                        ( k
                        , MarkdownEditor.init ("settings-template-" ++ k)
                            |> MarkdownEditor.setValue (Dict.get k s.templates |> Maybe.map .body |> Maybe.withDefault "")
                        )
                    )
                    kinds
                )
        , errors = Dict.empty
        , dirty = False
    }


{-| The form as settings (what would be saved), with the base's version.
-}
draft : Settings -> Model -> Settings
draft base model =
    { base
        | sellerName = model.name
        , sellerAddress = model.address
        , sellerOrgNumber = MaskedInput.text model.org
        , paymentTermsDays = String.toInt (String.trim model.terms) |> Maybe.withDefault 0
        , dunningDays = List.map (\d -> String.toInt (String.trim d) |> Maybe.withDefault 0) model.dunning
        , templates =
            Dict.fromList
                (List.map
                    (\k ->
                        ( k
                        , { subject = Dict.get k model.subjects |> Maybe.withDefault ""
                          , body = Dict.get k model.editors |> Maybe.map MarkdownEditor.value |> Maybe.withDefault ""
                          }
                        )
                    )
                    kinds
                )
    }


fieldValue : String -> Settings -> String
fieldValue key s =
    case key of
        "sellerName" ->
            s.sellerName

        "sellerAddress" ->
            s.sellerAddress

        "sellerOrgNumber" ->
            String.filter Char.isDigit s.sellerOrgNumber

        "paymentTermsDays" ->
            String.fromInt s.paymentTermsDays

        "dunningDays" ->
            String.join ", " (List.map String.fromInt s.dunningDays)

        _ ->
            case String.split "." key of
                [ "templates", kind, "subject" ] ->
                    Dict.get kind s.templates |> Maybe.map .subject |> Maybe.withDefault ""

                [ "templates", kind, "body" ] ->
                    Dict.get kind s.templates |> Maybe.map .body |> Maybe.withDefault ""

                _ ->
                    ""


fieldKeys : List String
fieldKeys =
    [ "sellerName", "sellerAddress", "sellerOrgNumber", "paymentTermsDays", "dunningDays" ]
        ++ List.concatMap (\k -> [ "templates." ++ k ++ ".subject", "templates." ++ k ++ ".body" ]) kinds


applyChoice : ( String, Maybe String ) -> Model -> Model
applyChoice ( key, chosen ) model =
    let
        value =
            Maybe.withDefault "" chosen
    in
    case key of
        "sellerName" ->
            { model | name = value }

        "sellerAddress" ->
            { model | address = value }

        "sellerOrgNumber" ->
            { model | org = MaskedInput.setValue (Just value) model.org }

        "paymentTermsDays" ->
            { model | terms = value }

        "dunningDays" ->
            { model | dunning = String.split "," value |> List.map String.trim }

        _ ->
            case String.split "." key of
                [ "templates", kind, "subject" ] ->
                    { model | subjects = Dict.insert kind value model.subjects }

                [ "templates", kind, "body" ] ->
                    { model | editors = Dict.update kind (Maybe.map (MarkdownEditor.setValue value)) model.editors }

                _ ->
                    model


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        Got result ->
            case result of
                Ok s ->
                    ( { model | base = Remote.settle model.base (Ok s) } |> fill s, Cmd.none, [] )

                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, [ SessionEnded ] )

                    else
                        ( { model | base = Remote.settle model.base (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            ( { model | base = Remote.refresh model.base }, fetch context Got, [] )

        NameInput text ->
            ( { model | name = text, dirty = True }, Cmd.none, [] )

        AddressInput text ->
            ( { model | address = text, dirty = True }, Cmd.none, [] )

        OrgMsg inner ->
            let
                ( org, cmd ) =
                    MaskedInput.update inner model.org
            in
            ( { model | org = org, dirty = True }, Cmd.map OrgMsg cmd, [] )

        TermsInput text ->
            ( { model | terms = text, dirty = True }, Cmd.none, [] )

        DunningInput index text ->
            ( { model
                | dunning =
                    List.indexedMap
                        (\i old ->
                            if i == index then
                                text

                            else
                                old
                        )
                        model.dunning
                , dirty = True
              }
            , Cmd.none
            , []
            )

        SubjectInput kind text ->
            ( { model | subjects = Dict.insert kind text model.subjects, dirty = True }, Cmd.none, [] )

        EditorMsg kind inner ->
            case Dict.get kind model.editors of
                Just editor ->
                    let
                        ( next, cmd ) =
                            MarkdownEditor.update inner editor
                    in
                    ( { model | editors = Dict.insert kind next model.editors, dirty = model.dirty || MarkdownEditor.value next /= MarkdownEditor.value editor }
                    , Cmd.map (EditorMsg kind) cmd
                    , []
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        Save ->
            case ( model.busy, Remote.toMaybe model.base ) of
                ( False, Just base ) ->
                    let
                        ( key, keys ) =
                            Api.takeKey context.keySeed model.keys
                    in
                    ( { model | busy = True, keys = keys, errors = Dict.empty }
                    , Api.request
                        { locale = locale
                        , method = "PUT"
                        , path = "/api/platform-settings"
                        , key = key
                        , body = Just (Admin.settingsEncode (draft base model))
                        , decoder = Admin.settingsDecoder
                        , toMsg = Saved
                        }
                    , []
                    )

                _ ->
                    ( model, Cmd.none, [] )

        Saved result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, busy = False }
            in
            case result of
                Ok s ->
                    ( { settled | base = Remote.Loaded s, latest = Remote.NotAsked } |> fill s
                    , Cmd.none
                    , [ Notify Theme.Success (Texts.saved locale) ]
                    )

                Err failure ->
                    if failure.status == 409 && failure.code == "conflict" then
                        ( { settled | latest = Remote.refresh model.latest }, fetch context GotLatest, [] )

                    else if failure.status == 422 then
                        ( { settled | errors = failure.fields }
                        , focusBody (firstProblem failure.fields) settled
                        , case firstProblem failure.fields |> Maybe.andThen (controlOf model) of
                            Just id ->
                                [ FocusOn id ]

                            Nothing ->
                                Context.unshown fieldKeys failure
                        )

                    else
                        ( settled
                        , Cmd.none
                        , if failure.status == 401 then
                            [ SessionEnded ]

                          else
                            [ Notify Theme.Danger failure.message ]
                        )

        GotLatest result ->
            ( { model | latest = Remote.settle model.latest (Result.mapError Api.toProblem result) }, Cmd.none, [ FocusOn "settings-conflict" ] )

        ConflictMsg inner ->
            let
                ( next, cmd ) =
                    ConflictResolver.update inner model.conflict
            in
            ( { model | conflict = next }, Cmd.map ConflictMsg cmd, [] )

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model
                        | base = Remote.Loaded theirs
                        , latest = Remote.NotAsked
                        , conflict = ConflictResolver.reset model.conflict
                      }
                        |> (\m -> List.foldl applyChoice m choices)
                    , Cmd.none
                    , [ FocusOn "settings-save" ]
                    )

                Nothing ->
                    ( model, Cmd.none, [] )


{-| The first field with an error, in the order of the page.
-}
firstProblem : Dict String String -> Maybe String
firstProblem errors =
    List.filter (\key -> Dict.member key errors) fieldKeys |> List.head


{-| Which of the dunning days (from 1) breaks "three rising numbers from 1 to 60".
-}
dunningProblem : List String -> Int
dunningProblem texts =
    let
        step text ( index, before, found ) =
            let
                days =
                    String.toInt (String.trim text) |> Maybe.withDefault 0
            in
            ( index + 1
            , days
            , if found == Nothing && (days < 1 || days > 60 || days <= before) then
                Just index

              else
                found
            )

        ( _, _, first ) =
            List.foldl step ( 1, 0, Nothing ) texts
    in
    Maybe.withDefault 1 first


{-| The id of the control that shows a field. The body of a message is not here: its text area may be
behind the Preview tab, and `focusBody` brings it forward.
-}
controlOf : Model -> String -> Maybe String
controlOf model key =
    case key of
        "sellerName" ->
            Just "settings-seller-name"

        "sellerAddress" ->
            Just "settings-seller-address"

        "sellerOrgNumber" ->
            Just "settings-org"

        "paymentTermsDays" ->
            Just "settings-terms"

        "dunningDays" ->
            Just ("settings-dunning-" ++ String.fromInt (dunningProblem model.dunning))

        _ ->
            case String.split "." key of
                [ "templates", kind, "subject" ] ->
                    Just ("settings-subject-" ++ kind)

                _ ->
                    Nothing


focusBody : Maybe String -> Model -> Cmd Msg
focusBody key model =
    case Maybe.map (String.split ".") key of
        Just [ "templates", kind, "body" ] ->
            Dict.get kind model.editors
                |> Maybe.map (MarkdownEditor.focus >> Cmd.map (EditorMsg kind))
                |> Maybe.withDefault Cmd.none

        _ ->
            Cmd.none


label : Locale -> String -> String
label locale key =
    case key of
        "sellerName" ->
            Texts.sellerName locale

        "sellerAddress" ->
            Texts.sellerAddress locale

        "sellerOrgNumber" ->
            Texts.sellerOrgNumber locale

        "paymentTermsDays" ->
            Texts.paymentTerms locale

        "dunningDays" ->
            Texts.dunningLegend locale

        _ ->
            case String.split "." key of
                [ "templates", kind, "subject" ] ->
                    Texts.templateName locale kind ++ ": " ++ Texts.subjectLabel locale

                [ "templates", kind, _ ] ->
                    Texts.templateBody locale kind

                _ ->
                    key


conflictView : Context -> Model -> Settings -> Html Msg
conflictView context model base =
    let
        locale =
            Settings.locale context.settings

        yours =
            draft base model

        fieldsFor theirs =
            List.map
                (\key ->
                    ConflictResolver.field key
                        (label locale key)
                        { base = Just (fieldValue key base), yours = Just (fieldValue key yours), theirs = Just (fieldValue key theirs) }
                )
                fieldKeys
    in
    if model.latest == Remote.NotAsked then
        Html.text ""

    else
        ConflictResolver.view ConflictMsg
            [ ConflictResolver.onApply Merged, ConflictResolver.settings context.settings ]
            { label = Texts.conflictTitle locale, ids = Ids.list identity fieldKeys, fields = Remote.map fieldsFor model.latest }
            model.conflict


sampleText : String -> String
sampleText text =
    text
        |> String.replace "{{tenant}}" Texts.sampleTenant
        |> String.replace "{{amount}}" Texts.sampleAmount
        |> String.replace "{{dueDate}}" Texts.sampleDueDate
        |> String.replace "{{link}}" Texts.sampleLink


templateCard : Context -> Model -> String -> Html Msg
templateCard context model kind =
    let
        locale =
            Settings.locale context.settings

        subject =
            Dict.get kind model.subjects |> Maybe.withDefault ""

        editor =
            Dict.get kind model.editors |> Maybe.withDefault (MarkdownEditor.init ("settings-template-" ++ kind))

        errorOf part =
            Dict.get ("templates." ++ kind ++ "." ++ part) model.errors
    in
    Card.view [ Card.title (Texts.templateName locale kind) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ TextInput.view
                [ TextInput.id ("settings-subject-" ++ kind)
                , TextInput.label (Texts.subjectLabel locale)
                , TextInput.value subject
                , TextInput.onInput (SubjectInput kind)
                , TextInput.errorMaybe (errorOf "subject")
                , TextInput.settings context.settings
                ]
            , MarkdownEditor.view (EditorMsg kind)
                [ MarkdownEditor.label (Texts.templateBody locale kind)
                , MarkdownEditor.hint (Texts.templateVariables locale)
                , MarkdownEditor.errorMaybe (errorOf "body")
                , MarkdownEditor.rows 6
                , MarkdownEditor.tabbed
                , MarkdownEditor.settings context.settings
                ]
                editor
            , Text.strong (Texts.previewTitle locale)
            , Text.strong (sampleText subject)
            , Markdown.view [ Markdown.settings context.settings, Markdown.headingOffset 3 ] (sampleText (MarkdownEditor.value editor))
            ]
        ]


body : Context -> Model -> Settings -> List (Html Msg)
body context model base =
    let
        locale =
            Settings.locale context.settings

        dunningInput index text =
            TextInput.view
                [ TextInput.id ("settings-dunning-" ++ String.fromInt (index + 1))
                , TextInput.label (Texts.dunningDay locale (index + 1))
                , TextInput.value text
                , TextInput.inputMode "numeric"
                , TextInput.onInput (DunningInput index)
                , TextInput.errorMaybe
                    (if dunningProblem model.dunning == index + 1 then
                        Dict.get "dunningDays" model.errors

                     else
                        Nothing
                    )
                , TextInput.settings context.settings
                ]
    in
    [ conflictView context model base
    , Card.view [ Card.title (Texts.sellerTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ TextInput.view
                [ TextInput.id "settings-seller-name"
                , TextInput.label (Texts.sellerName locale)
                , TextInput.value model.name
                , TextInput.onInput NameInput
                , TextInput.errorMaybe (Dict.get "sellerName" model.errors)
                , TextInput.settings context.settings
                ]
            , TextInput.view
                [ TextInput.id "settings-seller-address"
                , TextInput.label (Texts.sellerAddress locale)
                , TextInput.value model.address
                , TextInput.onInput AddressInput
                , TextInput.errorMaybe (Dict.get "sellerAddress" model.errors)
                , TextInput.settings context.settings
                ]
            , MaskedInput.view OrgMsg
                [ MaskedInput.label (Texts.sellerOrgNumber locale)
                , MaskedInput.errorMaybe (Dict.get "sellerOrgNumber" model.errors)
                , MaskedInput.settings context.settings
                ]
                model.org
            , TextInput.view
                [ TextInput.id "settings-terms"
                , TextInput.label (Texts.paymentTerms locale)
                , TextInput.value model.terms
                , TextInput.inputMode "numeric"
                , TextInput.onInput TermsInput
                , TextInput.errorMaybe (Dict.get "paymentTermsDays" model.errors)
                , TextInput.settings context.settings
                ]
            , Text.strong (Texts.dunningLegend locale)
            , Layout.row [ Layout.gap 3, Layout.alignStart ] (List.indexedMap dunningInput model.dunning)
            ]
        ]
    , Text.caption (Texts.templatesIntro locale)
    ]
        ++ List.map (templateCard context model) kinds
        ++ [ Layout.row [ Layout.gap 2 ]
                [ Button.view [ Button.primary, Button.id "settings-save", Button.loading model.busy, Button.onClick Save, Button.settings context.settings ] (Texts.save locale) ]
           ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header = Ui.pageHeader { title = Texts.settingsTitle locale, subtitle = Texts.settingsIntro locale, actions = [] }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ] model.base (body context model))
    }
