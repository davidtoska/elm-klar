module Page.Guardian exposing (Model, Msg, init, openTab, overlays, update, view)

{-| Screen 6, one guardian: the children and the History tab, and the edit in a `Drawer`. The
pattern a later drawer edit copies: one declaration (`Page.GuardianSpec`), one `Form.State`
that is refilled each time the drawer opens, one request per save with its own Idempotency-Key,
the server's field messages on their fields, and a 409 answered by a `ConflictResolver` inside
the open drawer that keeps the draft.
-}

import Api
import Api.Guardians exposing (Child, Guardian)
import Context exposing (Context)
import Copy
import Copy.People as People
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.AuditLog as AuditLog
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as Conflict
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.MaskedInput as MaskedInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.FeesTab as FeesTab
import Page.GuardianSpec as Spec
import Page.ListKit as ListKit
import Page.MessagesTab as MessagesTab
import Page.NoAccess as NoAccess
import Query
import Route
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , guardian : Remote Guardian
    , tabs : Tabs.State Tab
    , children : Table.State Int
    , messages : MessagesTab.Model
    , fees : FeesTab.Model
    , drawer : Drawer.State
    , form : Form.State ()
    , base : Maybe Guardian
    , latest : Remote Guardian
    , conflict : Conflict.State
    , keys : Api.Keys
    }


type Tab
    = OverviewTab
    | MessagesPanel
    | FeesPanel
    | HistoryTab


type Msg
    = Got (Result Api.Failure Guardian)
    | Reload
    | TabsMsg (Tabs.Msg Tab)
    | ChildrenMsg Table.Msg
    | MessagesMsg MessagesTab.Msg
    | FeesMsg FeesTab.Msg
    | OpenEdit
    | CloseEdit
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Guardian)
    | GotLatest (Result Api.Failure Guardian)
    | ConflictMsg Conflict.Msg
    | Merged (List ( String, Maybe String ))


{-| The names of the tabs in the address (`?tab=messages`).
-}
tabNames : ( Tab, List ( String, Tab ) )
tabNames =
    ( OverviewTab, [ ( "messages", MessagesPanel ), ( "fees", FeesPanel ), ( "history", HistoryTab ) ] )


{-| `nonce` makes the page's Idempotency-Keys its own.
-}
init : Context -> String -> String -> Int -> ( Model, Cmd Msg )
init context nonce query id =
    openTab context
        query
        { id = id
        , guardian = Remote.Loading
        , tabs = Tabs.init "guardian-tabs" OverviewTab
        , children = Table.init "guardian-children"
        , messages = MessagesTab.init ("/api/guardians/" ++ String.fromInt id ++ "/messages") "guardian-messages"
        , fees = FeesTab.init (FeesTab.Payer id) ("/api/guardians/" ++ String.fromInt id ++ "/statement") "guardian-fees"
        , drawer = Drawer.init "guardian-drawer"
        , form = Form.init Spec.form |> Form.markClean
        , base = Nothing
        , latest = Remote.NotAsked
        , conflict = Conflict.init "guardian-conflict"
        , keys = Api.initKeys nonce
        }
        |> Tuple.mapSecond (\cmd -> Cmd.batch [ load context id Got, cmd ])


{-| Put the tab of the address in front, also when the address changes while the page is open.
-}
openTab : Context -> String -> Model -> ( Model, Cmd Msg )
openTab context query model =
    let
        tabs =
            Tabs.setActive (Query.tab tabNames query) model.tabs
    in
    activate context { model | tabs = tabs }
        |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Cmd.map TabsMsg (Tabs.reveal tabs) ])


activate : Context -> Model -> ( Model, Cmd Msg )
activate context model =
    case Tabs.active model.tabs of
        MessagesPanel ->
            MessagesTab.activate context model.messages |> (\( next, cmd ) -> ( { model | messages = next }, Cmd.map MessagesMsg cmd ))

        FeesPanel ->
            FeesTab.activate context model.fees |> (\( next, cmd ) -> ( { model | fees = next }, Cmd.map FeesMsg cmd ))

        _ ->
            ( model, Cmd.none )


load : Context -> Int -> (Result Api.Failure Guardian -> Msg) -> Cmd Msg
load context id toMsg =
    Ui.get context.settings ("/api/guardians/" ++ String.fromInt id) Api.Guardians.guardianDecoder toMsg


unauthorized : Api.Failure -> Effect
unauthorized failure =
    if failure.status == 401 then
        Unauthorized

    else
        NoEffect


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( guardian, effect ) =
                    Ui.settle model.guardian result
            in
            ( { model | guardian = guardian }, Cmd.none, effect )

        Reload ->
            ( { model | guardian = Remote.refresh model.guardian }, load context model.id Got, NoEffect )

        FeesMsg inner ->
            FeesTab.update context inner model.fees |> (\( fees, cmd, effect ) -> ( { model | fees = fees }, Cmd.map FeesMsg cmd, effect ))

        MessagesMsg inner ->
            MessagesTab.update context inner model.messages |> (\( messages, cmd, effect ) -> ( { model | messages = messages }, Cmd.map MessagesMsg cmd, effect ))

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                ( next, asked ) =
                    activate context { model | tabs = tabs }
            in
            ( next
            , Cmd.batch [ Cmd.map TabsMsg cmd, asked ]
            , if Tabs.active tabs == Tabs.active model.tabs then
                NoEffect

              else
                ReplaceUrl (Query.withTab tabNames (Tabs.active tabs) (Route.href (Route.GuardianDetail model.id)))
            )

        ChildrenMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.children
            in
            ( { model | children = table }, Cmd.map ChildrenMsg cmd, NoEffect )

        OpenEdit ->
            case Remote.toMaybe model.guardian of
                Just g ->
                    let
                        ( drawer, cmd ) =
                            Drawer.open "guardian-edit" (Drawer.setInitialFocus [ "guardian-firstname" ] model.drawer)
                    in
                    ( { model
                        | drawer = drawer
                        , form = Form.init Spec.form |> Spec.fill g |> Form.markClean
                        , base = Just g
                        , latest = Remote.NotAsked
                        , conflict = Conflict.reset model.conflict
                      }
                    , Cmd.map DrawerMsg cmd
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        CloseEdit ->
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( drawer, cmd ) =
                        Drawer.close model.drawer
                in
                ( { model | drawer = drawer, latest = Remote.NotAsked }, Cmd.map DrawerMsg cmd, NoEffect )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update Spec.form inner model.form
            in
            ( { model | form = form }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale context.settings) Spec.form model.form

                ( key, keys ) =
                    Api.takeKey model.keys

                send r =
                    Api.request
                        { language = Context.language context.settings
                        , method = "PUT"
                        , path = "/api/guardians/" ++ String.fromInt model.id
                        , key = key
                        , body = Just (Spec.encode (model.base |> Maybe.map .version |> Maybe.withDefault 0) r.values)
                        , decoder = Api.Guardians.guardianDecoder
                        , toMsg = Saved r.ticket
                        }
            in
            if saving model then
                -- a second press while the first is on its way is not a second write
                ( model, Cmd.none, NoEffect )

            else
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
                , NoEffect
                )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.submissionError) Spec.form model.form

                settled =
                    { model | form = state, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok g ->
                    let
                        ( drawer, closeCmd ) =
                            Drawer.close model.drawer
                    in
                    ( { settled
                        | form = Form.markClean state
                        , base = Just g
                        , guardian = Remote.Loaded g
                        , latest = Remote.NotAsked
                        , drawer = drawer
                        , conflict = Conflict.reset model.conflict
                      }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closeCmd ]
                    , Notice (Locale.pick (Settings.locale context.settings) { nb = "Den foresatte er lagret", en = "Guardian saved" }) (g.firstName ++ " " ++ g.lastName)
                    )

                Err failure ->
                    if failure.status == 409 then
                        ( { settled | latest = Remote.refresh model.latest, conflict = Conflict.reset model.conflict }
                        , Cmd.batch [ Cmd.map FormMsg cmd, load context model.id GotLatest ]
                        , NoEffect
                        )

                    else
                        ( settled, Cmd.map FormMsg cmd, unauthorized failure )

        GotLatest result ->
            let
                ( latest, effect ) =
                    Ui.settle model.latest result
            in
            ( { model | latest = latest }, Cmd.none, effect )

        ConflictMsg inner ->
            let
                ( conflict, cmd ) =
                    Conflict.update inner model.conflict
            in
            ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, NoEffect )

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    -- the merged draft is saved at once, against the version that was just read
                    update context
                        Save
                        { model
                            | form = List.foldl (merge (Settings.locale context.settings)) model.form choices
                            , base = Just theirs
                            , latest = Remote.NotAsked
                            , conflict = Conflict.reset model.conflict
                        }

                Nothing ->
                    ( model, Cmd.none, NoEffect )


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting



-- THE 409: what is compared, and how a choice is put back in the form


compared : Locale -> List ( String, String, Spec.Values -> String )
compared locale =
    let
        plain pick =
            pick >> Maybe.withDefault ""
    in
    [ ( "firstName", People.fieldName locale "firstName", .firstName )
    , ( "lastName", People.fieldName locale "lastName", .lastName )
    , ( "email", People.fieldName locale "email", plain .email )
    , ( "phone", People.fieldName locale "phone", plain .phone )
    , ( "address", People.fieldName locale "address", plain .address )
    , ( "postalCode", People.fieldName locale "postalCode", plain .postalCode )
    , ( "city", People.fieldName locale "city", plain .city )
    , ( "language", People.fieldName locale "language", .language >> languageName locale )
    ]


conflictFields : Locale -> Model -> Guardian -> List (Conflict.Field String)
conflictFields locale model theirs =
    case ( model.base, Result.toMaybe (Form.toValues locale Spec.form model.form) ) of
        ( Just base, Just yours ) ->
            List.map
                (\( id, label, get ) ->
                    Conflict.field id
                        label
                        { base = Just (get (Spec.fromGuardian base))
                        , yours = Just (get yours)
                        , theirs = Just (get (Spec.fromGuardian theirs))
                        }
                )
                (compared locale)

        _ ->
            []


merge : Locale -> ( String, Maybe String ) -> Form.State () -> Form.State ()
merge locale ( id, value ) state =
    let
        v =
            Maybe.withDefault "" value

        f =
            Spec.fields
    in
    case id of
        "firstName" ->
            Form.set f.firstName v state

        "lastName" ->
            Form.set f.lastName v state

        "email" ->
            Form.set f.email v state

        "phone" ->
            Form.set f.phone v state

        "address" ->
            Form.set f.address v state

        "postalCode" ->
            Form.set f.postalCode (Just v |> Maybe.andThen nonEmpty) state

        "city" ->
            Form.set f.city v state

        "language" ->
            Form.set f.language
                (Just
                    (if v == languageName locale "nb" then
                        "nb"

                     else
                        "en"
                    )
                )
                state

        _ ->
            state


nonEmpty : String -> Maybe String
nonEmpty value =
    if String.isEmpty value then
        Nothing

    else
        Just value



-- VIEW


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    NoAccess.recordOr context model.guardian viewGuardian model


viewGuardian : Context -> Model -> Html Msg
viewGuardian context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        loaded =
            Remote.toMaybe model.guardian
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = Copy.guardian locale
            , subtitle = loaded |> Maybe.map (\g -> g.firstName ++ " " ++ g.lastName) |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Guardians, Copy.guardians locale )
            , actions =
                if Context.can context "guardian.write" && loaded /= Nothing then
                    [ Button.view
                        [ Button.secondary
                        , Button.icon Icon.edit
                        , Button.id "guardian-edit"
                        , Button.onClick OpenEdit
                        , Button.settings settings
                        ]
                        (text locale "Rediger" "Edit")
                    ]

                else
                    []
            , badges = []
            }
        , Tabs.view TabsMsg
            [ Tabs.ariaLabel (Copy.guardian locale)
            , Tabs.settings settings
            , Tabs.tabs
                ([ Tabs.tab OverviewTab (People.overview locale) |> Tabs.withPanel (\() -> overviewPanel context model) ]
                    ++ (if Context.can context "message.read" then
                            [ Tabs.tab MessagesPanel (text locale "Meldinger" "Messages") |> Tabs.withPanel (\() -> Html.map MessagesMsg (MessagesTab.view context model.messages)) ]

                        else
                            []
                       )
                    ++ (if Context.can context "fees.read" then
                            [ Tabs.tab FeesPanel (text locale "Økonomi" "Fees") |> Tabs.withPanel (\() -> Html.map FeesMsg (FeesTab.view context model.fees)) ]

                        else
                            []
                       )
                    ++ [ Tabs.tab HistoryTab (People.history locale) |> Tabs.withPanel (\() -> historyPanel context model) ]
                )
            ]
            model.tabs
        ]


overviewPanel : Context -> Model -> Html Msg
overviewPanel context model =
    Layout.stack [ Layout.gap 4 ]
        (RemoteView.view
            [ RemoteView.onRetry Reload, RemoteView.id "guardian-overview", RemoteView.settings context.settings ]
            model.guardian
            (overview context model)
        )


overview : Context -> Model -> Guardian -> List (Html Msg)
overview context model g =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        dash value =
            if String.isEmpty value then
                "–"

            else
                value

        address =
            [ g.address, String.join " " (List.filter (not << String.isEmpty) [ g.postalCode, g.city ]) ]
                |> List.filter (not << String.isEmpty)
                |> String.join ", "
    in
    [ Card.view [ Card.title (People.overview locale), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
            [ DescriptionList.text (People.name locale) (g.firstName ++ " " ++ g.lastName)
            , DescriptionList.text (People.email locale) (dash g.email)
            , DescriptionList.text (People.phone locale) (dash g.phone)
            , DescriptionList.text (People.postal locale) (dash address)
            , DescriptionList.text (People.fieldName locale "language") (languageName locale g.language)
            ]
        ]
    , Card.view [ Card.title (text locale "Barn" "Children"), Card.headingLevel 2 ]
        [ Table.view ChildrenMsg
            [ Table.ariaLabel (text locale "Barn" "Children")
            , Table.settings settings
            , Table.columns (childColumns settings locale)
            , Table.rowId Ids.int .id
            , Table.remote (Remote.Loaded g.children)
            ]
            model.children
        ]
    ]


languageName : Locale -> String -> String
languageName locale code =
    case code of
        "nb" ->
            text locale "Norsk" "Norwegian"

        _ ->
            text locale "Engelsk" "English"


childColumns : Settings.Settings -> Locale -> List (Table.Column Child Msg)
childColumns settings locale =
    [ Table.text (Table.columnId "name") (People.name locale) .name [ Table.minWidth 200, Table.cell (\c -> ListKit.link settings (Route.StudentDetail c.id) c.name) ]
    , Table.text (Table.columnId "number") (People.number locale) .number [ Table.width 130 ]
    , Table.text (Table.columnId "group") (People.groupLabel locale) .group [ Table.width 100 ]
    , Table.text (Table.columnId "relation") (text locale "Relasjon" "Relation") (\c -> People.relationName locale c.relation) [ Table.width 120 ]
    , Table.text (Table.columnId "primary") (People.primaryGuardian locale) (\c -> primaryText locale c) [ Table.width 140 ]
    ]


primaryText : Locale -> Child -> String
primaryText locale c =
    if c.isPrimary then
        People.primaryGuardian locale

    else
        ""


{-| The History tab: the audit trail of the guardian, newest first, with the fields each change touched.
-}
historyPanel : Context -> Model -> Html Msg
historyPanel context model =
    let
        locale =
            Settings.locale context.settings
    in
    AuditLog.view
        [ AuditLog.id "guardian-history", AuditLog.settings context.settings ]
        { label = People.history locale
        , ids = Ids.int
        , entries = Remote.map (\g -> List.map (Ui.trailEntry context.settings) g.trail) model.guardian
        }


{-| The edit drawer, for the shell's overlays.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseEdit
        , Drawer.busy (saving model)
        , Drawer.large
        , Drawer.settings settings
        ]
        model.drawer
        (text locale "Rediger foresatt" "Edit guardian")
        [ viewForm context model
        , viewConflict context model
        ]
    ]


viewForm : Context -> Model -> Html Msg
viewForm context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg Spec.form model.form

        f =
            Spec.fields

        busy =
            saving model
    in
    FormLayout.view
        [ FormLayout.id "guardian-form", FormLayout.onSubmit Save, FormLayout.saving busy, FormLayout.settings settings ]
        [ FormLayout.requiredNote [ FormLayout.settings settings ]
        , Form.summary bound
        , FormLayout.grid 2
            [ Form.textInput bound f.firstName [ TextInput.autofocus, TextInput.settings settings ]
            , Form.textInput bound f.lastName [ TextInput.settings settings ]
            , Form.textInput bound f.email [ TextInput.email, TextInput.settings settings ]
            , Form.textInput bound f.phone [ TextInput.settings settings ]
            , Form.textInput bound f.address [ TextInput.settings settings ]
            , Form.maskedInput bound f.postalCode [ MaskedInput.settings settings ]
            , Form.textInput bound f.city [ TextInput.settings settings ]
            , Form.select bound
                f.language
                (Remote.Loaded [ Select.option "nb" (languageName locale "nb"), Select.option "en" (languageName locale "en") ])
                [ Select.settings settings ]
            ]
        , FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.id "guardian-cancel", Button.onClick CloseEdit, Button.settings settings ] (Copy.cancel locale)
            , Button.view [ Button.primary, Button.submit, Button.loading busy, Button.id "guardian-save", Button.settings settings ]
                (text locale "Lagre" "Save")
            ]
        ]


viewConflict : Context -> Model -> Html Msg
viewConflict context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        title =
            text locale "Den foresatte er endret av noen andre" "Someone else changed this guardian"
    in
    case model.latest of
        Remote.NotAsked ->
            Html.text ""

        _ ->
            Layout.stack [ Layout.gap 3 ]
                [ Alert.view [ Alert.tone Theme.Warning, Alert.title title, Alert.settings settings ]
                    (text locale "Utkastet ditt er beholdt. Velg verdi for hvert felt dere begge har endret, og bruk valget." "Your draft is kept. Choose a value for each field you both changed, then apply.")
                , Conflict.view ConflictMsg
                    [ Conflict.onApply Merged, Conflict.settings settings ]
                    { label = title
                    , ids = Ids.string
                    , fields = Remote.map (conflictFields locale model) model.latest
                    }
                    model.conflict
                ]
