module Page.AccountForm exposing
    ( Mode(..)
    , Model
    , Msg
    , Values
    , blank
    , fill
    , form
    , init
    , isDirty
    , sample
    , update
    , view
    )

{-| The account form (screen 5): create and edit share it. The code, the names in both languages,
the kind, the default VAT code, whether the account is postable and active are fields of the
`Form`; the parent is a `TreeSelect` the form does not hold, whose problems (the server's
`parentId` error) go to the form through `Form.outside`. A system account shows which fields are
locked and why; a 409 opens the `ConflictResolver`; `isDirty` feeds the application's `LeaveGuard`.
-}

import Api
import Api.Accounts
import Copy
import Copy.Accounts as Words
import Copy.Lists as Lists
import Dict
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Picking as Picking
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.TreeSelect as TreeSelect
import Klar.Validate as Validate
import Route
import Ui exposing (Effect(..))


type Mode
    = New
    | Edit


type alias Fields =
    { code : Form.Field String
    , name : Form.Field String
    , nameNb : Form.Field String
    , kind : Form.Field (Maybe String)
    , vatCode : Form.Field (Maybe String)
    , postable : Form.Field Bool
    , active : Form.Field Bool
    }


type alias Values =
    { code : String
    , name : String
    , nameNb : Maybe String
    , kind : String
    , vatCode : Maybe String
    , postable : Bool
    , active : Bool
    }


kinds : List String
kinds =
    [ "asset", "liability", "equity", "revenue", "expense" ]


form : Form.Form () Fields Values
form =
    Spec.define "account" Fields Values
        |> Spec.with
            (Spec.text "Code"
                |> Spec.required
                |> Spec.rules
                    [ Validate.minLength 4
                    , Validate.maxLength 6
                    , Validate.custom (String.all Char.isDigit)
                        (\locale -> Locale.pick locale { nb = "Bruk bare siffer.", en = "Use digits only." })
                    ]
            )
        |> Spec.with (Spec.text "Name (English)" |> Spec.required |> Spec.serverKey "name" |> Spec.rules [ Validate.maxLength 80 ])
        |> Spec.with (Spec.text "Name (Norwegian)" |> Spec.serverKey "nameNb" |> Spec.rules [ Validate.maxLength 80 ])
        |> Spec.with (Spec.choice Ids.string "Kind" |> Spec.required)
        |> Spec.with (Spec.choice Ids.string "Default VAT code" |> Spec.serverKey "vatCode")
        |> Spec.with (Spec.toggle "Postable")
        |> Spec.with (Spec.toggle "Active")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| A record that loads into the form and reads back unchanged: a different value in every field.
-}
sample : Values
sample =
    { code = "6100"
    , name = "Office rent"
    , nameNb = Just "Husleie"
    , kind = "expense"
    , vatCode = Just "1"
    , postable = False
    , active = False
    }


fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.code v.code
        |> Form.set fields.name v.name
        |> Form.set fields.nameNb (Maybe.withDefault "" v.nameNb)
        |> Form.set fields.kind (Just v.kind)
        |> Form.set fields.vatCode v.vatCode
        |> Form.set fields.postable v.postable
        |> Form.set fields.active v.active


valuesOf : Api.Accounts.Account -> Values
valuesOf a =
    { code = a.code
    , name = a.name
    , nameNb =
        if String.isEmpty a.nameNb then
            Nothing

        else
            Just a.nameNb
    , kind = a.kind
    , vatCode =
        if String.isEmpty a.vatCode then
            Nothing

        else
            Just a.vatCode
    , postable = a.postable
    , active = a.active
    }


{-| A new account is postable and active, and starts as an expense.
-}
blank : Form.State ()
blank =
    fill { code = "", name = "", nameNb = Nothing, kind = "expense", vatCode = Nothing, postable = True, active = True } (Form.init form)
        |> Form.markClean


type ConflictField
    = CCode
    | CName
    | CNameNb
    | CKind


conflictIds : Ids ConflictField
conflictIds =
    Ids.list
        (\id ->
            case id of
                CCode ->
                    "code"

                CName ->
                    "name"

                CNameNb ->
                    "nameNb"

                CKind ->
                    "kind"
        )
        [ CCode, CName, CNameNb, CKind ]



-- WHAT THE FORM NEEDS FROM THE SERVER


type alias VatCode =
    { code : String
    , name : String
    , nameNb : String
    }


type alias Header =
    { id : Int
    , code : String
    , name : String
    , nameNb : String
    , kind : String
    , parentId : Maybe Int
    }


type alias Meta =
    { vatCodes : List VatCode
    , headers : List Header
    }


metaDecoder : Decoder Meta
metaDecoder =
    let
        vat =
            Decode.map3 VatCode
                (Decode.field "code" Decode.string)
                (Decode.field "name" Decode.string)
                (Decode.field "nameNb" Decode.string)

        chartRow =
            Decode.map2 Tuple.pair
                (Decode.field "postable" Decode.bool)
                (Decode.map6 Header
                    (Decode.field "id" Decode.int)
                    (Decode.field "code" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "nameNb" Decode.string)
                    (Decode.field "kind" Decode.string)
                    (Decode.field "parentId" (Decode.nullable Decode.int))
                )
    in
    Decode.map2 Meta
        (Decode.field "vatCodes" (Decode.list vat))
        (Decode.field "chart" (Decode.list chartRow)
            |> Decode.map (List.filterMap (\( postable, header ) -> ifHeader postable header))
        )


ifHeader : Bool -> Header -> Maybe Header
ifHeader postable header =
    if postable then
        Nothing

    else
        Just header



-- MODEL


type alias Model =
    { mode : Mode
    , id : Maybe Int
    , account : Remote Api.Accounts.Account
    , meta : Remote Meta
    , form : Form.State ()
    , parent : TreeSelect.State TreeSelect.Single Int
    , parentBase : Maybe Int
    , parentProblem : Maybe String
    , base : Maybe Api.Accounts.Account
    , latest : Remote Api.Accounts.Account
    , conflict : ConflictResolver.State
    , keys : Api.Keys
    }


type Msg
    = GotAccount (Result Api.Failure Api.Accounts.Account)
    | GotMeta (Result Api.Failure Meta)
    | Reload
    | FormMsg Form.Msg
    | ParentMsg (TreeSelect.Msg Int)
    | Save
    | Saved Submission.Ticket (Result Api.Failure Api.Accounts.Account)
    | GotLatest (Result Api.Failure Api.Accounts.Account)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( ConflictField, Maybe String ))
    | ReloadLatest


{-| `query` is the address's query: a new account made from "New sub-account" has `parent=<id>`.
-}
init : String -> Mode -> Maybe Int -> String -> ( Model, Cmd Msg )
init seed mode id query =
    let
        preset =
            query
                |> String.split "&"
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ "parent", value ] ->
                                String.toInt value

                            _ ->
                                Nothing
                    )
                |> List.head
    in
    ( { mode = mode
      , id = id
      , account = Remote.NotAsked |> Remote.refresh
      , meta = Remote.NotAsked |> Remote.refresh
      , form = blank
      , parent =
            TreeSelect.setValue Ids.int
                (if mode == New then
                    preset

                 else
                    Nothing
                )
                (TreeSelect.init "account-parent" TreeSelect.single)
      , parentBase = Nothing
      , parentProblem = Nothing
      , base = Nothing
      , latest = Remote.NotAsked
      , conflict = ConflictResolver.init "account-conflict"
      , keys = Api.initKeys seed
      }
    , Cmd.batch
        [ Ui.get "/api/meta" metaDecoder GotMeta
        , case id of
            Just accountId ->
                loadAccount accountId

            Nothing ->
                Cmd.none
        ]
    )


loadAccount : Int -> Cmd Msg
loadAccount id =
    Ui.get ("/api/accounts/" ++ String.fromInt id) Api.Accounts.accountDecoder GotAccount


{-| Unsaved typing, for the application's `LeaveGuard`.
-}
isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form || TreeSelect.value model.parent /= model.parentBase


isSystem : Model -> Bool
isSystem model =
    model.mode == Edit && (Remote.toMaybe model.account |> Maybe.map (\a -> a.systemKey /= "") |> Maybe.withDefault False)


body : Int -> Maybe Int -> Values -> Encode.Value
body revision parent v =
    Encode.object
        [ ( "code", Encode.string v.code )
        , ( "name", Encode.string v.name )
        , ( "nameNb", Encode.string (Maybe.withDefault "" v.nameNb) )
        , ( "kind", Encode.string v.kind )
        , ( "vatCode", Encode.string (Maybe.withDefault "" v.vatCode) )
        , ( "parentId", Maybe.map Encode.int parent |> Maybe.withDefault Encode.null )
        , ( "postable", Encode.bool v.postable )
        , ( "active", Encode.bool v.active )
        , ( "version", Encode.int revision )
        ]


{-| The parent's own problem (the server's `parentId` error) as a problem of the form.
-}
parentProblems : Settings -> Model -> List (Form.Problem ())
parentProblems settings model =
    case model.parentProblem of
        Just message ->
            [ { field = "account-parent", label = Words.parentLabel (Settings.locale settings), message = message, step = Nothing } ]

        Nothing ->
            []


withOutside : Settings -> Model -> Model
withOutside settings model =
    { model | form = Form.outside form (parentProblems settings model) model.form }


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        GotAccount result ->
            let
                ( account, effect ) =
                    Ui.settle model.account result
            in
            case result of
                Ok loaded ->
                    ( { model
                        | account = account
                        , base = Just loaded
                        , parent = TreeSelect.setValue Ids.int loaded.parentId model.parent
                        , parentBase = loaded.parentId
                        , form = Form.markClean (fill (valuesOf loaded) (Form.init form))
                      }
                    , Cmd.none
                    , effect
                    )

                Err _ ->
                    ( { model | account = account }, Cmd.none, effect )

        GotMeta result ->
            let
                ( meta, effect ) =
                    Ui.settle model.meta result
            in
            ( { model | meta = meta, form = presetKind meta model }, Cmd.none, effect )

        Reload ->
            ( { model | account = Remote.refresh model.account, meta = Remote.refresh model.meta }
            , Cmd.batch
                [ Ui.get "/api/meta" metaDecoder GotMeta
                , Maybe.map loadAccount model.id |> Maybe.withDefault Cmd.none
                ]
            , NoEffect
            )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect )

        ParentMsg inner ->
            let
                ( parent, cmd ) =
                    TreeSelect.update inner model.parent

                moved =
                    TreeSelect.value parent /= TreeSelect.value model.parent

                next =
                    { model
                        | parent = parent
                        , parentProblem =
                            if moved then
                                Nothing

                            else
                                model.parentProblem
                    }
                        |> withOutside settings

                -- a new account takes the kind of the parent it is put under
                kindForm =
                    case ( moved, model.mode, TreeSelect.value parent |> Maybe.andThen (headerOf model) ) of
                        ( True, New, Just header ) ->
                            Form.set fields.kind (Just header.kind) next.form

                        _ ->
                            next.form
            in
            ( { next | form = kindForm }, Cmd.map ParentMsg cmd, NoEffect )

        Save ->
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                ( model, Cmd.none, NoEffect )

            else
                let
                    attempt =
                        Form.submit (Settings.locale settings) form model.form

                    ( key, keys ) =
                        Api.takeKey model.keys

                    revision =
                        model.base |> Maybe.map .revision |> Maybe.withDefault 0

                    send r =
                        Api.requestIn (Settings.locale settings)
                            { method =
                                if model.mode == New then
                                    "POST"

                                else
                                    "PUT"
                            , path =
                                case model.id of
                                    Just id ->
                                        "/api/accounts/" ++ String.fromInt id

                                    Nothing ->
                                        "/api/accounts"
                            , key = key
                            , body = Just (body revision (TreeSelect.value model.parent) r.values)
                            , decoder = Api.Accounts.accountDecoder
                            , toMsg = Saved r.ticket
                            }
                in
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
                , NoEffect
                )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> Words.saved (Settings.locale settings)) |> Result.mapError Api.submissionError)
                        form
                        model.form

                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok saved ->
                    ( { model | form = Form.markClean state, keys = keys, base = Just saved, parentBase = saved.parentId, parentProblem = Nothing }
                    , Cmd.map FormMsg cmd
                    , GoTo (Route.href (Route.AccountDetail saved.id))
                    )

                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Unauthorized )

                    else if failure.status == 409 then
                        ( { model | form = state, keys = keys, latest = Remote.refresh model.latest }
                        , Cmd.batch [ Cmd.map FormMsg cmd, latestCmd model.id ]
                        , NoEffect
                        )

                    else
                        ( withOutside settings { model | form = state, keys = keys, parentProblem = Dict.get "parentId" failure.fields }
                        , Cmd.map FormMsg cmd
                        , NoEffect
                        )

        GotLatest result ->
            let
                ( latest, effect ) =
                    Ui.settle model.latest result
            in
            ( { model | latest = latest }, Cmd.none, effect )

        ReloadLatest ->
            ( { model | latest = Remote.refresh model.latest }, latestCmd model.id, NoEffect )

        ConflictMsg inner ->
            let
                ( conflict, cmd ) =
                    ConflictResolver.update inner model.conflict
            in
            ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, NoEffect )

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model
                        | form = List.foldl applyChoice model.form choices
                        , base = Just theirs
                        , latest = Remote.NotAsked
                        , conflict = ConflictResolver.reset model.conflict
                      }
                    , Cmd.none
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )


{-| A sub-account made from the chart takes the kind of its parent once the chart is known.
-}
presetKind : Remote Meta -> Model -> Form.State ()
presetKind meta model =
    case ( model.mode, Remote.toMaybe meta, TreeSelect.value model.parent ) of
        ( New, Just known, Just parent ) ->
            case List.filter (\h -> h.id == parent) known.headers |> List.head of
                Just header ->
                    Form.set fields.kind (Just header.kind) model.form |> Form.markClean

                Nothing ->
                    model.form

        _ ->
            model.form


headerOf : Model -> Int -> Maybe Header
headerOf model id =
    Remote.toMaybe model.meta
        |> Maybe.andThen (\m -> List.filter (\h -> h.id == id) m.headers |> List.head)


latestCmd : Maybe Int -> Cmd Msg
latestCmd id =
    case id of
        Just accountId ->
            Ui.get ("/api/accounts/" ++ String.fromInt accountId) Api.Accounts.accountDecoder GotLatest

        Nothing ->
            Cmd.none


applyChoice : ( ConflictField, Maybe String ) -> Form.State () -> Form.State ()
applyChoice ( field, value ) state =
    case field of
        CCode ->
            Form.set fields.code (Maybe.withDefault "" value) state

        CName ->
            Form.set fields.name (Maybe.withDefault "" value) state

        CNameNb ->
            Form.set fields.nameNb (Maybe.withDefault "" value) state

        CKind ->
            Form.set fields.kind value state


conflictFields : Settings -> Model -> Api.Accounts.Account -> List (ConflictResolver.Field ConflictField)
conflictFields settings model theirs =
    let
        locale =
            Settings.locale settings

        one id label mine base their =
            ConflictResolver.field id label { base = Maybe.map base model.base, yours = mine, theirs = Just (their theirs) }
    in
    [ one CCode (Lists.code locale) (Just (Form.get fields.code model.form)) .code .code
    , one CName (Words.nameEnglish locale) (Just (Form.get fields.name model.form)) .name .name
    , one CNameNb (Words.nameNorwegian locale) (Just (Form.get fields.nameNb model.form)) .nameNb .nameNb
    , one CKind (Lists.kind locale) (Form.get fields.kind model.form) .kind .kind
    ]



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        title =
            if model.mode == New then
                Copy.newAccount locale

            else
                Copy.editAccount locale

        cancel =
            case model.id of
                Just id ->
                    Route.href (Route.AccountDetail id)

                Nothing ->
                    Route.href Route.Accounts

        frame meta =
            [ if isSystem model then
                Alert.view [ Alert.tone Theme.Info, Alert.title (Words.lockedTitle locale), Alert.settings settings ] (Words.locked locale)

              else
                Html.text ""
            , Ui.formFrame settings
                { id = "account-form"
                , form = form
                , state = model.form
                , toMsg = FormMsg
                , onSave = Save
                , saveLabel = Words.saveLabel locale
                , cancel = Just cancel
                , labels =
                    [ ( Form.domId fields.code, Lists.code locale )
                    , ( Form.domId fields.name, Words.nameEnglish locale )
                    , ( Form.domId fields.nameNb, Words.nameNorwegian locale )
                    , ( Form.domId fields.kind, Lists.kind locale )
                    , ( Form.domId fields.vatCode, Words.defaultVat locale )
                    , ( "account-parent", Words.parentLabel locale )
                    ]
                , body = sections settings model meta
                }
            , viewConflict settings model
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = title, subtitle = Words.formIntro locale, back = Just ( cancel, Words.back locale ), actions = [], badges = [] }
        , Card.view [ Card.title title, Card.headingLevel 2, Card.id "account-body" ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                (ready model)
                (\meta -> frame meta)
            )
        ]


{-| The page can be drawn when the server's chart is known and, when editing, the account.
-}
ready : Model -> Remote Meta
ready model =
    case model.mode of
        New ->
            model.meta

        Edit ->
            Remote.map2 (\meta _ -> meta) model.meta model.account


sections : Settings -> Model -> Meta -> Form.View Msg -> Fields -> List (Html Msg)
sections settings model meta bound f =
    let
        locale =
            Settings.locale settings

        locked =
            isSystem model

        lockedHint text normal =
            if locked then
                text

            else
                normal

        self =
            model.id |> Maybe.withDefault 0

        nodes =
            Picking.fromFlat Ids.int
                { id = .id
                , parent = .parentId
                , label = \h -> h.code ++ " " ++ headerName locale h
                , decorate = \_ node -> node
                }
                (List.filter (\h -> h.id /= self) meta.headers)
    in
    [ FormLayout.section (Words.sectionAccount locale)
        ""
        [ FormLayout.grid 2
            [ Form.textInput bound
                f.code
                [ TextInput.label (Lists.code locale)
                , TextInput.hint (lockedHint (Words.lockedCode locale) (Words.codeHint locale))
                , TextInput.readOnly locked
                , TextInput.autofocus
                , TextInput.settings settings
                ]
            , Form.select bound
                f.kind
                (Remote.Loaded (List.map (\k -> Select.option k (Lists.accountKind locale k)) kinds))
                [ Select.label (Lists.kind locale)
                , Select.hint (lockedHint (Words.lockedKind locale) (Words.kindLockedWhy locale))
                , Select.readOnly locked
                , Select.settings settings
                ]
            , Form.textInput bound f.name [ TextInput.label (Words.nameEnglish locale), TextInput.settings settings ]
            , Form.textInput bound f.nameNb [ TextInput.label (Words.nameNorwegian locale), TextInput.settings settings ]
            ]
        ]
    , FormLayout.section (Words.sectionPlacement locale)
        ""
        [ FormLayout.grid 2
            [ TreeSelect.view ParentMsg
                [ TreeSelect.label (Words.parentLabel locale)
                , TreeSelect.hint (lockedHint (Words.lockedParent locale) (Words.parentHint locale))
                , TreeSelect.nodes nodes
                , TreeSelect.placeholder (Words.parentNone locale)
                , TreeSelect.clearable
                , TreeSelect.disabled locked
                , TreeSelect.errorMaybe model.parentProblem
                , TreeSelect.settings settings
                ]
                model.parent
            ]
        ]
    , FormLayout.section (Words.sectionPosting locale)
        ""
        [ FormLayout.grid 2
            [ Form.select bound
                f.vatCode
                (Remote.Loaded (List.map (\v -> Select.option v.code (v.code ++ " " ++ vatName locale v)) meta.vatCodes))
                [ Select.label (Words.defaultVat locale)
                , Select.hint (Words.defaultVatHint locale)
                , Select.clearable
                , Select.settings settings
                ]
            , Form.switch bound f.postable [ Switch.label (Lists.postable locale), Switch.hint (Words.postableHint locale), Switch.disabled locked, Switch.settings settings ]
            , Form.switch bound f.active [ Switch.label (Words.activeLabel locale), Switch.disabled locked, Switch.settings settings ]
            ]
        ]
    ]


headerName : Locale.Locale -> Header -> String
headerName locale h =
    Locale.pick locale
        { nb =
            if String.isEmpty h.nameNb then
                h.name

            else
                h.nameNb
        , en = h.name
        }


vatName : Locale.Locale -> VatCode -> String
vatName locale v =
    Locale.pick locale
        { nb =
            if String.isEmpty v.nameNb then
                v.name

            else
                v.nameNb
        , en = v.name
        }


viewConflict : Settings -> Model -> Html Msg
viewConflict settings model =
    let
        locale =
            Settings.locale settings
    in
    case model.latest of
        Remote.NotAsked ->
            Html.text ""

        _ ->
            Layout.stack [ Layout.gap 3 ]
                [ Alert.view [ Alert.tone Theme.Warning, Alert.title (Words.conflictTitle locale), Alert.settings settings ] (Words.conflictText locale)
                , ConflictResolver.view ConflictMsg
                    [ ConflictResolver.onApply Merged, ConflictResolver.onRetry ReloadLatest, ConflictResolver.settings settings ]
                    { label = Words.conflictTitle locale
                    , ids = conflictIds
                    , fields = Remote.map (conflictFields settings model) model.latest
                    }
                    model.conflict
                ]
