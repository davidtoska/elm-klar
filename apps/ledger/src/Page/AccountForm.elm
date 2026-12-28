module Page.AccountForm exposing
    ( Draft
    , Mode(..)
    , Model
    , Msg
    , Values
    , blank
    , fill
    , form
    , init
    , isDirty
    , parts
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
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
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
import Ledger.Merge as Merge
import Page.AccountMeta exposing (Header, Meta, headerName, metaDecoder, vatName)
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
                        Words.digitsOnly
                    ]
                |> Spec.label Lists.code
            )
        |> Spec.with (Spec.text "Name (English)" |> Spec.required |> Spec.serverKey "name" |> Spec.rules [ Validate.maxLength 80 ] |> Spec.label Words.nameEnglish)
        |> Spec.with (Spec.text "Name (Norwegian)" |> Spec.serverKey "nameNb" |> Spec.rules [ Validate.maxLength 80 ] |> Spec.label Words.nameNorwegian)
        |> Spec.with (Spec.choice Ids.string "Kind" |> Spec.required |> Spec.label Lists.kind)
        |> Spec.with (Spec.choice Ids.string "Default VAT code" |> Spec.serverKey "vatCode" |> Spec.label Words.defaultVat)
        |> Spec.with (Spec.toggle "Postable" |> Spec.label Lists.postable)
        |> Spec.with (Spec.toggle "Active" |> Spec.label Words.activeLabel)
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
    , keys : KlarApi.Keys
    }


type Msg
    = GotAccount (Result Remote.Problem Api.Accounts.Account)
    | GotMeta (Result Remote.Problem Meta)
    | Reload
    | FormMsg Form.Msg
    | ParentMsg (TreeSelect.Msg Int)
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Api.Accounts.Account)
    | GotLatest (Result Remote.Problem Api.Accounts.Account)
    | ConflictMsg ConflictResolver.Msg
    | Merged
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
      , keys = KlarApi.keys seed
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
                        , form = Form.markClean (draftOf loaded).form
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

                    revision =
                        model.base |> Maybe.map .revision |> Maybe.withDefault 0

                    send r =
                        Ui.write (Settings.locale settings)
                            { method =
                                if model.mode == New then
                                    "POST"

                                else
                                    "PUT"
                            , url =
                                case model.id of
                                    Just id ->
                                        "/api/accounts/" ++ String.fromInt id

                                    Nothing ->
                                        "/api/accounts"
                            , body = Just (body revision (TreeSelect.value model.parent) r.values)
                            }
                            Api.Accounts.accountDecoder
                            (Saved r.ticket)
                            model.keys

                    ( keys, sent ) =
                        Maybe.map send attempt.request |> Maybe.withDefault ( model.keys, Cmd.none )
                in
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sent ]
                , NoEffect
                )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> Words.saved (Settings.locale settings)) |> Result.mapError KlarApi.submissionError)
                        form
                        model.form
            in
            case result of
                Ok saved ->
                    ( { model | form = Form.markClean state, keys = keys, base = Just saved, parentBase = saved.parentId, parentProblem = Nothing }
                    , Cmd.map FormMsg cmd
                    , GoTo (Route.href (Route.AccountDetail saved.id))
                    )

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        -- the draft stays; the form is no longer busy when the same person signs in again
                        ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, Unauthorized )

                    else if Remote.kind failure == Remote.conflict then
                        case Remote.extension "current" Api.Accounts.accountDecoder failure of
                            Just theirs ->
                                ( { model | form = state, keys = keys, latest = Remote.settle (Remote.refresh model.latest) (Ok theirs) }
                                , Cmd.map FormMsg cmd
                                , NoEffect
                                )

                            Nothing ->
                                ( { model | form = state, keys = keys, latest = Remote.refresh model.latest }
                                , Cmd.batch [ Cmd.map FormMsg cmd, latestCmd model.id ]
                                , NoEffect
                                )

                    else
                        ( withOutside settings { model | form = state, keys = keys, parentProblem = Api.fieldMessage "parentId" failure }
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

        Merged ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    let
                        merged =
                            Merge.apply (Settings.locale settings) (parts (parentName model)) model.conflict (versions model theirs)
                    in
                    ( { model
                        | form = merged.form
                        , parent = TreeSelect.setValue Ids.int merged.parent model.parent
                        , parentBase = theirs.parentId
                        , base = Just theirs
                        , latest = Remote.NotAsked
                        , conflict = ConflictResolver.reset model.conflict
                      }
                      -- the panel goes away with the button that was pressed
                    , Form.focus fields.name |> Cmd.map FormMsg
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


{-| What an edit changes: the form and, beside it, the header account it stands under.
-}
type alias Draft =
    { form : Form.State (), parent : Maybe Int }


draftOf : Api.Accounts.Account -> Draft
draftOf account =
    { form = fill (valuesOf account) (Form.init form), parent = account.parentId }


{-| The three versions: as loaded, as typed here, and as the other person saved it.
-}
versions : Model -> Api.Accounts.Account -> Merge.Versions Draft
versions model theirs =
    { base = Maybe.map draftOf model.base
    , yours = { form = model.form, parent = TreeSelect.value model.parent }
    , theirs = draftOf theirs
    }


{-| Every value of the page, as a conflict settles it, with the name of a header account.
-}
parts : (Locale -> Int -> String) -> List (Merge.Part Draft)
parts header =
    let
        inForm =
            Merge.within .form (\state draft -> { draft | form = state })
    in
    [ inForm (Merge.text "code" Lists.code fields.code)
    , inForm (Merge.choice "kind" Lists.kind Lists.accountKind fields.kind)
    , inForm (Merge.text "name" Words.nameEnglish fields.name)
    , inForm (Merge.text "nameNb" Words.nameNorwegian fields.nameNb)
    , Merge.part "parent" Words.parentLabel header .parent (\parent draft -> { draft | parent = parent })
    , inForm (Merge.choice "vatCode" Words.defaultVat (\_ -> identity) fields.vatCode)
    , inForm (Merge.toggle "postable" Lists.postable fields.postable)
    , inForm (Merge.toggle "active" Words.activeLabel fields.active)
    ]


parentName : Model -> Locale -> Int -> String
parentName model locale id =
    headerOf model id |> Maybe.map (\h -> h.code ++ " " ++ headerName locale h) |> Maybe.withDefault (String.fromInt id)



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
                [ TextInput.hint (lockedHint (Words.lockedCode locale) (Words.codeHint locale))
                , TextInput.readOnly locked
                , TextInput.autofocus
                , TextInput.settings settings
                ]
            , Form.select bound
                f.kind
                (Remote.Loaded (List.map (\k -> Select.option k (Lists.accountKind locale k)) kinds))
                [ Select.hint (lockedHint (Words.lockedKind locale) (Words.kindLockedWhy locale))
                , Select.readOnly locked
                , Select.settings settings
                ]
            , Form.textInput bound f.name [ TextInput.settings settings ]
            , Form.textInput bound f.nameNb [ TextInput.settings settings ]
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
                [ Select.hint (Words.defaultVatHint locale)
                , Select.clearable
                , Select.settings settings
                ]
            , Form.switch bound f.postable [ Switch.hint (Words.postableHint locale), Switch.disabled locked, Switch.settings settings ]
            , Form.switch bound f.active [ Switch.disabled locked, Switch.settings settings ]
            ]
        ]
    ]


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
                    [ ConflictResolver.onApply (\_ -> Merged), ConflictResolver.onRetry ReloadLatest, ConflictResolver.settings settings ]
                    { label = Words.conflictTitle locale
                    , ids = Ids.string
                    , fields = Remote.map (versions model >> Merge.fields locale (parts (parentName model))) model.latest
                    }
                    model.conflict
                ]
