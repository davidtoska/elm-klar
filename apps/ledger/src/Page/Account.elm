module Page.Account exposing (Mode(..), Model, Msg, init, update, view)

{-| An account: its detail, and the create/edit form with the server's field errors and
the 409 of a changed revision.
-}

import Api
import Api.Accounts
import Api.Journal
import Api.Json
import Copy.Legacy exposing (Key(..), kindName, t)
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Ui exposing (Effect(..))


type Mode
    = Detail
    | Edit
    | New


type Kind
    = Asset
    | Liability
    | Equity
    | Revenue
    | Expense


kinds : List Kind
kinds =
    [ Asset, Liability, Equity, Revenue, Expense ]


kindKey : Kind -> String
kindKey kind =
    case kind of
        Asset ->
            "asset"

        Liability ->
            "liability"

        Equity ->
            "equity"

        Revenue ->
            "revenue"

        Expense ->
            "expense"


kindIds : Ids Kind
kindIds =
    Ids.list kindKey kinds


type alias Fields =
    { code : Form.Field String
    , name : Form.Field String
    , kind : Form.Field (Maybe Kind)
    , parent : Form.Field (Maybe Int)
    , postable : Form.Field Bool
    , active : Form.Field Bool
    }


type alias Values =
    { code : String
    , name : String
    , kind : Kind
    , parent : Maybe Int
    , postable : Bool
    , active : Bool
    }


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
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 80 ])
        |> Spec.with (Spec.choice kindIds "Kind" |> Spec.required)
        |> Spec.with (Spec.choice Ids.int "Parent account" |> Spec.serverKey "parentId")
        |> Spec.with (Spec.toggle "Postable")
        |> Spec.with (Spec.toggle "Active")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type ConflictField
    = CCode
    | CName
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

                CKind ->
                    "kind"
        )
        [ CCode, CName, CKind ]


type alias Model =
    { mode : Mode
    , id : Maybe Int
    , account : Remote Api.Accounts.Account
    , recent : Remote ( List Api.Journal.EntryRow, Int )
    , parents : Remote (List (Select.Option Int))
    , form : Form.State ()
    , base : Maybe Api.Accounts.Account
    , latest : Remote Api.Accounts.Account
    , conflict : ConflictResolver.State
    , keys : Api.Keys
    }


type Msg
    = GotAccount (Result Api.Failure Api.Accounts.Account)
    | GotRecent (Result Api.Failure ( List Api.Journal.EntryRow, Int ))
    | GotParents (Result Api.Failure (List Api.Accounts.Account))
    | Reload
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Api.Accounts.Account)
    | GotLatest (Result Api.Failure Api.Accounts.Account)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( ConflictField, Maybe String ))
    | ReloadLatest
    | NoOp


blank : Form.State ()
blank =
    Form.init form
        |> Form.set fields.postable True
        |> Form.set fields.active True
        |> Form.markClean


init : String -> Mode -> Maybe Int -> ( Model, Cmd Msg )
init seed mode id =
    ( { mode = mode
      , id = id
      , account = Remote.NotAsked |> Remote.refresh
      , recent = Remote.NotAsked
      , parents = Remote.NotAsked |> Remote.refresh
      , form = blank
      , base = Nothing
      , latest = Remote.NotAsked
      , conflict = ConflictResolver.init "account-conflict"
      , keys = Api.initKeys seed
      }
    , Cmd.batch
        [ case id of
            Just accountId ->
                loadAccount accountId

            Nothing ->
                Cmd.none
        , if mode == Detail then
            Cmd.none

          else
            Ui.get "/api/accounts?postable=false&pageSize=200&sort=code" (Api.Json.listDecoder Api.Accounts.accountDecoder) GotParents
        , case ( mode, id ) of
            ( Detail, Just accountId ) ->
                Ui.get ("/api/journal?pageSize=8&accountId=" ++ String.fromInt accountId) (Api.Json.itemsDecoder Api.Journal.entryRowDecoder) GotRecent

            _ ->
                Cmd.none
        ]
    )


loadAccount : Int -> Cmd Msg
loadAccount id =
    Ui.get ("/api/accounts/" ++ String.fromInt id) Api.Accounts.accountDecoder GotAccount


toForm : Api.Accounts.Account -> Form.State ()
toForm account =
    Form.init form
        |> Form.set fields.code account.code
        |> Form.set fields.name account.name
        |> Form.set fields.kind (kindFromKey account.kind)
        |> (case account.parentId of
                Just parent ->
                    Form.setOption fields.parent (Select.option parent account.parentName)

                Nothing ->
                    identity
           )
        |> Form.set fields.postable account.postable
        |> Form.set fields.active account.active
        |> Form.markClean


kindFromKey : String -> Maybe Kind
kindFromKey key =
    Ids.fromKey kindIds key


encode : Int -> Values -> Encode.Value
encode revision values =
    Encode.object
        [ ( "code", Encode.string values.code )
        , ( "name", Encode.string values.name )
        , ( "kind", Encode.string (kindKey values.kind) )
        , ( "parentId", Maybe.map Encode.int values.parent |> Maybe.withDefault Encode.null )
        , ( "postable", Encode.bool values.postable )
        , ( "active", Encode.bool values.active )
        , ( "version", Encode.int revision )
        ]


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, NoEffect )

        GotAccount result ->
            let
                ( account, effect ) =
                    Ui.settle model.account result
            in
            ( case result of
                Ok loaded ->
                    { model
                        | account = account
                        , base = Just loaded
                        , form =
                            if model.mode == Edit then
                                toForm loaded

                            else
                                model.form
                    }

                Err _ ->
                    { model | account = account }
            , Cmd.none
            , effect
            )

        GotRecent result ->
            let
                ( recent, effect ) =
                    Ui.settle model.recent result
            in
            ( { model | recent = recent }, Cmd.none, effect )

        GotParents result ->
            let
                ( parents, effect ) =
                    Ui.settle model.parents (Result.map (List.map (\a -> Select.option a.id (a.code ++ " " ++ a.name))) result)
            in
            ( { model | parents = parents }, Cmd.none, effect )

        Reload ->
            case model.id of
                Just id ->
                    ( { model | account = Remote.refresh model.account }
                    , Cmd.batch [ loadAccount id, Klar.focus "account-body" NoOp ]
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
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
                        , body = Just (encode revision r.values)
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
                        (result |> Result.map (\_ -> t settings TextSaved) |> Result.mapError Api.submissionError)
                        form
                        model.form

                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok saved ->
                    ( { model | form = Form.markClean state, keys = keys, base = Just saved }
                    , Cmd.map FormMsg cmd
                    , GoTo (Route.href (Route.AccountDetail saved.id))
                    )

                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Unauthorized )

                    else if failure.status == 409 then
                        ( { model | form = state, keys = keys, latest = Remote.refresh model.latest }
                        , Cmd.batch
                            [ Cmd.map FormMsg cmd
                            , case model.id of
                                Just id ->
                                    Ui.get ("/api/accounts/" ++ String.fromInt id) Api.Accounts.accountDecoder GotLatest

                                Nothing ->
                                    Cmd.none
                            ]
                        , NoEffect
                        )

                    else
                        ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, NoEffect )

        GotLatest result ->
            let
                ( latest, effect ) =
                    Ui.settle model.latest result
            in
            ( { model | latest = latest }, Cmd.none, effect )

        ReloadLatest ->
            case model.id of
                Just id ->
                    ( { model | latest = Remote.refresh model.latest }
                    , Ui.get ("/api/accounts/" ++ String.fromInt id) Api.Accounts.accountDecoder GotLatest
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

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


applyChoice : ( ConflictField, Maybe String ) -> Form.State () -> Form.State ()
applyChoice ( field, value ) state =
    case field of
        CCode ->
            Form.set fields.code (Maybe.withDefault "" value) state

        CName ->
            Form.set fields.name (Maybe.withDefault "" value) state

        CKind ->
            Form.set fields.kind (value |> Maybe.andThen kindFromKey) state


conflictFields : Settings -> Model -> Api.Accounts.Account -> List (ConflictResolver.Field ConflictField)
conflictFields settings model theirs =
    let
        base =
            model.base

        yourKind =
            Form.get fields.kind model.form |> Maybe.map kindKey
    in
    [ ConflictResolver.field CCode
        (t settings ColCode)
        { base = Maybe.map .code base, yours = Just (Form.get fields.code model.form), theirs = Just theirs.code }
    , ConflictResolver.field CName
        (t settings ColName)
        { base = Maybe.map .name base, yours = Just (Form.get fields.name model.form), theirs = Just theirs.name }
    , ConflictResolver.field CKind
        (t settings ColKind)
        { base = Maybe.map .kind base, yours = yourKind, theirs = Just theirs.kind }
    ]



-- VIEW


view : Settings -> List String -> Model -> Html Msg
view settings permissions model =
    case model.mode of
        Detail ->
            viewDetail settings permissions model

        _ ->
            viewForm settings model


viewDetail : Settings -> List String -> Model -> Html Msg
viewDetail settings permissions model =
    let
        title =
            Remote.toMaybe model.account
                |> Maybe.map (\a -> a.code ++ " " ++ a.name)
                |> Maybe.withDefault (t settings PageAccount)

        canPost =
            Ui.roleOf permissions "account.manage"
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = title
            , subtitle = ""
            , back = Just ( Route.href Route.Accounts, t settings PageAccounts )
            , actions =
                case ( model.id, canPost ) of
                    ( Just id, True ) ->
                        [ Button.view
                            [ Button.secondary
                            , Button.icon Icon.edit
                            , Button.href (Link.internal (Route.href (Route.AccountEdit id)))
                            , Button.settings settings
                            ]
                            (t settings ActionEdit)
                        ]

                    _ ->
                        []
            , badges =
                case Remote.toMaybe model.account of
                    Just a ->
                        [ Badge.view [ Badge.tone (Ui.kindTone a.kind), Badge.settings settings ] (kindName settings a.kind) ]

                    Nothing ->
                        []
            }
        , Card.view [ Card.title (t settings Details), Card.headingLevel 2, Card.id "account-body" ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (t settings TextLoading), RemoteView.settings settings ]
                model.account
                (\a -> [ accountList settings a ])
            )
        , Card.view [ Card.title (t settings RecentPostings), Card.headingLevel 2 ]
            [ ListItem.viewRemote
                [ ListItem.ariaLabel (t settings RecentPostings)
                , ListItem.settings settings
                , ListItem.emptyState [ EmptyState.title (t settings NoPostings) ]
                ]
                (Remote.map
                    (\( rows, _ ) ->
                        List.map
                            (\e ->
                                ( String.fromInt e.id
                                , ListItem.view
                                    [ ListItem.href (Route.href (Route.JournalDetail e.id))
                                    , ListItem.secondary e.memo
                                    , ListItem.meta (Ui.date settings e.date ++ " - " ++ Ui.money settings e.baseTotal)
                                    ]
                                    e.number
                                )
                            )
                            rows
                    )
                    model.recent
                )
            ]
        ]


accountList : Settings -> Api.Accounts.Account -> Html Msg
accountList settings a =
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
        [ DescriptionList.text (t settings ColCode) a.code
        , DescriptionList.text (t settings ColName) a.name
        , DescriptionList.text (t settings ColKind) (kindName settings a.kind)
        , DescriptionList.html (t settings ColParent)
            (case a.parentId of
                Just parent ->
                    Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.AccountDetail parent))) a.parentName

                Nothing ->
                    Html.text "-"
            )
        , DescriptionList.text (t settings ColPostable)
            (if a.postable then
                t settings Yes

             else
                t settings Header
            )
        , DescriptionList.text (t settings ColActive)
            (if a.active then
                t settings Yes

             else
                t settings No
            )
        , DescriptionList.text (t settings ColBalance) (Ui.money settings a.balance)
        , DescriptionList.text (t settings ColChildren) (String.fromInt a.children)
        ]


viewForm : Settings -> Model -> Html Msg
viewForm settings model =
    let
        title =
            if model.mode == New then
                t settings NewAccount

            else
                t settings EditAccount

        cancel =
            case model.id of
                Just id ->
                    Route.href (Route.AccountDetail id)

                Nothing ->
                    Route.href Route.Accounts

        loaded =
            model.mode == New || Remote.isLoaded model.account
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = title
            , subtitle = ""
            , back = Just ( cancel, t settings Back )
            , actions = []
            , badges = []
            }
        , if model.mode == New then
            viewFormCard settings model cancel

          else
            Card.view [ Card.title title, Card.headingLevel 2, Card.id "account-body" ]
                (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (t settings TextLoading), RemoteView.settings settings ]
                    model.account
                    (\_ -> [ viewFormBody settings model cancel ])
                )
        , if loaded then
            viewConflict settings model

          else
            Html.text ""
        ]


viewFormCard : Settings -> Model -> String -> Html Msg
viewFormCard settings model cancel =
    Card.view [ Card.title (t settings NewAccount), Card.headingLevel 2 ]
        [ viewFormBody settings model cancel
        , viewConflict settings model
        ]


viewFormBody : Settings -> Model -> String -> Html Msg
viewFormBody settings model cancel =
    Ui.formFrame settings
        { id = "account-form"
        , form = form
        , state = model.form
        , toMsg = FormMsg
        , onSave = Save
        , saveLabel = t settings ActionSave
        , cancel = Just cancel
        , labels =
            [ ( Form.domId fields.code, t settings ColCode )
            , ( Form.domId fields.name, t settings ColName )
            , ( Form.domId fields.kind, t settings ColKind )
            , ( Form.domId fields.parent, t settings ColParent )
            ]
        , body =
            \bound f ->
                [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                    [ Form.textInput bound f.code [ TextInput.label (t settings ColCode), TextInput.hint (t settings CodeHint), TextInput.autofocus, TextInput.inputMode "numeric", TextInput.settings settings ]
                    , Form.textInput bound f.name [ TextInput.label (t settings ColName), TextInput.settings settings ]
                    , Form.select bound
                        f.kind
                        (Remote.Loaded
                            (List.map (\k -> Select.option k (kindName settings (kindKey k))) kinds)
                        )
                        [ Select.label (t settings ColKind), Select.settings settings ]
                    , Form.select bound
                        f.parent
                        model.parents
                        [ Select.label (t settings ColParent)
                        , Select.hint (t settings ParentHint)
                        , Select.clearable
                        , Select.onRetry NoOp
                        , Select.settings settings
                        ]
                    , Form.switch bound f.postable [ Switch.label (t settings ColPostable), Switch.hint (t settings PostableHint), Switch.settings settings ]
                    , Form.switch bound f.active [ Switch.label (t settings ColActive), Switch.settings settings ]
                    ]
                ]
        }


{-| After a 409: the server's version beside yours, field by field.
-}
viewConflict : Settings -> Model -> Html Msg
viewConflict settings model =
    case model.latest of
        Remote.NotAsked ->
            Html.text ""

        _ ->
            Layout.stack [ Layout.gap 3 ]
                [ Alert.view [ Alert.tone Theme.Warning, Alert.title (t settings ConflictTitle), Alert.settings settings ] (t settings ConflictText)
                , ConflictResolver.view ConflictMsg
                    [ ConflictResolver.onApply Merged, ConflictResolver.onRetry ReloadLatest, ConflictResolver.settings settings ]
                    { label = t settings ConflictTitle
                    , ids = conflictIds
                    , fields = Remote.map (conflictFields settings model) model.latest
                    }
                    model.conflict
                ]
