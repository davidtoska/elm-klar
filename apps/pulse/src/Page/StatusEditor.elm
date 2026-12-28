module Page.StatusEditor exposing (Model, Msg, init, isDirty, shortcuts, update, view)

{-| Screen 25, `/status-page`: the editor of the public status page. The components stand in their groups, are put in
order by dragging or with the buttons, renamed in place and linked to services. Every change is a step that can be
undone; Save sends the whole page with the version it was loaded at. Beside it stands the public page as it will be,
drawn by the view of the public page itself. The posts below are published at once (`Page.StatusEditor.Posts`).
-}

import Api
import Api.Catalogue as Catalogue
import Api.Status as Status exposing (Page)
import Context exposing (Context, Out(..))
import Copy.StatusEditor as Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.History as History exposing (History)
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.InlineEdit as InlineEdit
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Sortable as Sortable
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.PublicStatus as PublicStatus
import Page.StatusEditor.Component as Component
import Page.StatusEditor.Posts as Posts
import Route
import StatusDraft exposing (Draft, Part)
import Ui
import Url



-- MODEL


type Burst
    = Title
    | Intro


type alias Model =
    { page : Remote Page
    , version : Int
    , ids : Dict String Int
    , history : History Burst Draft
    , intro : MarkdownEditor.State
    , names : Dict String InlineEdit.State
    , lists : Dict String (Sortable.State String)
    , preview : PublicStatus.Model
    , services : Remote (List ( String, String ))
    , dialog : Modal.State
    , part : Form.State ()
    , editing : Maybe String
    , posts : Posts.Model
    , saving : Bool
    , problems : List String
    , theirs : Maybe Page
    , added : Int
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem Page)
    | Refreshed (Result Remote.Problem Page)
    | GotServices (Result Remote.Problem (List ( String, String )))
    | Retry
    | TitleTyped String
    | IntroMsg MarkdownEditor.Msg
    | NameMsg String InlineEdit.Msg
    | ListMsg String Sortable.Msg
    | MoveGroup Int String
    | OpenPart (Maybe Part)
    | PartMsg Form.Msg
    | DialogMsg Modal.Msg
    | ClosePart
    | ApplyPart
    | Remove String
    | Undo
    | Redo
    | Save
    | Saved Draft (KlarApi.Reply Page)
    | UseTheirs
    | KeepMine
    | PreviewMsg PublicStatus.Msg
    | PostsMsg Posts.Msg
    | Focused


init : Context -> ( Model, Cmd Msg, List Out )
init ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    ( { page = Remote.Loading
      , version = 0
      , ids = Dict.empty
      , history = History.init { title = "", intro = "", parts = [] }
      , intro = MarkdownEditor.init "status-intro"
      , names = Dict.empty
      , lists = Dict.empty
      , preview = PublicStatus.blank ctx.settings
      , services = Remote.Loading
      , dialog = Modal.init "status-component-dialog"
      , part = Form.init Component.form
      , editing = Nothing
      , posts = Posts.init ctx.keySeed
      , saving = False
      , problems = []
      , theirs = Nothing
      , added = 0
      , keys = KlarApi.keys ctx.keySeed
      }
    , Cmd.batch [ Status.getEditorPage l Got, loadServices l ]
    , []
    )


loadServices : Locale -> Cmd Msg
loadServices l =
    Api.get l
        "/services?pageSize=200&sort=name&dir=asc"
        (KlarApi.pageDecoder Catalogue.serviceRowDecoder |> D.map (.rows >> List.map (\r -> ( r.key, r.name ))))
        GotServices


isDirty : Model -> Bool
isDirty model =
    not (History.isAtSavedPoint model.history)


{-| A page from the server becomes what is edited: at the start, and when the person takes the other version.
-}
load : Page -> Model -> Model
load page model =
    { model
        | page = Remote.Loaded page
        , version = page.version
        , ids = StatusDraft.idsOf page
        , history = History.reset (StatusDraft.fromPage page) model.history
        , problems = []
        , theirs = Nothing
    }
        |> sync


{-| The controls that keep a text or a list of their own follow the draft: after a load, an undo and every change of
the list. A name that is being typed is left alone.
-}
sync : Model -> Model
sync model =
    let
        draft =
            History.present model.history

        name part =
            case Dict.get part.key model.names of
                Just state ->
                    if InlineEdit.isEditing state then
                        state

                    else
                        InlineEdit.saved state |> InlineEdit.setValue part.name

                Nothing ->
                    InlineEdit.init ("component-name-" ++ part.key) part.name

        list ( group, parts ) =
            ( group
            , Dict.get group model.lists
                |> Maybe.withDefault (Sortable.init ("status-group-" ++ (List.head parts |> Maybe.map .key |> Maybe.withDefault "none")))
            )
    in
    { model
        | names = Dict.fromList (List.map (\p -> ( p.key, name p )) draft.parts)
        , lists = Dict.fromList (List.map list (StatusDraft.groups draft))
        , intro =
            if MarkdownEditor.value model.intro == draft.intro then
                model.intro

            else
                MarkdownEditor.setValue draft.intro model.intro
    }


record : String -> (Draft -> Draft) -> Model -> Model
record label change model =
    { model | history = History.record [ History.label label ] (change (History.present model.history)) model.history, problems = [] } |> sync


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings

        draft =
            History.present model.history
    in
    case msg of
        Got (Ok page) ->
            ( load page model, Cmd.none, [] )

        Got (Err failure) ->
            ( { model | page = Remote.settle model.page (Err failure) }, Cmd.none, ended failure )

        Refreshed (Ok page) ->
            -- only the live part (states and posts): the draft and the version it started from stay
            ( { model | page = Remote.Loaded page }
            , if Remote.toMaybe model.page |> Maybe.map (\before -> List.length (Posts.shown page) < List.length (Posts.shown before)) |> Maybe.withDefault False then
                -- the post is over, and the button that ended it went away with it
                focus "status-posts"

              else
                Cmd.none
            , []
            )

        Refreshed (Err failure) ->
            ( model, Cmd.none, ended failure )

        GotServices result ->
            case Api.settle model.services result of
                ( services, over ) ->
                    ( { model | services = services }
                    , Cmd.none
                    , if over then
                        [ SessionEnded ]

                      else
                        []
                    )

        Retry ->
            ( { model | page = Remote.Loading }, Status.getEditorPage l Got, [] )

        TitleTyped text ->
            ( { model | history = History.record [ History.label (Copy.didTitle l), History.coalesce Title ] { draft | title = text } model.history, problems = [] }, Cmd.none, [] )

        IntroMsg inner ->
            let
                ( intro, cmd ) =
                    MarkdownEditor.update inner model.intro
            in
            ( { model
                | intro = intro
                , history = History.record [ History.label (Copy.didIntro l), History.coalesce Intro ] { draft | intro = MarkdownEditor.value intro } model.history
              }
            , Cmd.map IntroMsg cmd
            , []
            )

        NameMsg key inner ->
            case Dict.get key model.names of
                Nothing ->
                    ( model, Cmd.none, [] )

                Just before ->
                    let
                        ( state, cmd ) =
                            InlineEdit.update inner before

                        next =
                            { model | names = Dict.insert key state model.names }

                        rename text d =
                            { d
                                | parts =
                                    List.map
                                        (\p ->
                                            if p.key == key then
                                                { p | name = String.trim text }

                                            else
                                                p
                                        )
                                        d.parts
                            }
                    in
                    ( case ( InlineEdit.isSaving state && not (InlineEdit.isSaving before), InlineEdit.pending state ) of
                        ( True, Just text ) ->
                            record (Copy.didRename l) (rename text) next

                        _ ->
                            next
                    , Cmd.map (NameMsg key) cmd
                    , []
                    )

        ListMsg group inner ->
            case Dict.get group model.lists of
                Nothing ->
                    ( model, Cmd.none, [] )

                Just before ->
                    let
                        ( list, cmd ) =
                            Sortable.update inner before

                        ordered =
                            StatusDraft.reorderGroup group (Sortable.reorder Ids.string .key before list) draft

                        next =
                            { model | lists = Dict.insert group list model.lists }
                    in
                    ( if ordered == draft then
                        next

                      else
                        record (Copy.didReorder l) (always ordered) next
                    , Cmd.map (ListMsg group) cmd
                    , []
                    )

        MoveGroup step group ->
            -- the cards stay where they are and their contents move: the focus goes with the group
            ( record (Copy.didReorder l) (StatusDraft.moveGroup step group) model, focus (groupMoveId step group), [] )

        OpenPart target ->
            let
                ( dialog, cmd ) =
                    Modal.open (Maybe.map (.key >> editId) target |> Maybe.withDefault "add-component") model.dialog

                filled =
                    case target of
                        Just part ->
                            Component.fill part

                        Nothing ->
                            Form.init Component.form
            in
            ( { model | dialog = dialog, editing = Maybe.map .key target, part = filled }, Cmd.map DialogMsg cmd, [] )

        PartMsg inner ->
            Form.update Component.form inner model.part |> (\( part, cmd ) -> ( { model | part = part }, Cmd.map PartMsg cmd, [] ))

        DialogMsg inner ->
            Modal.update inner model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] ))

        ClosePart ->
            closeDialog model

        ApplyPart ->
            applyPart ctx model

        Remove key ->
            -- the button that was pressed goes away with its row
            ( record (Copy.didRemove l) (StatusDraft.remove key) model
            , focus (Ui.neighbour .key key (List.concatMap Tuple.second (StatusDraft.groups draft)) |> Maybe.map (.key >> editId) |> Maybe.withDefault "add-component")
            , []
            )

        Undo ->
            ( { model | history = History.undo model.history, problems = [] } |> sync, Cmd.none, [] )

        Redo ->
            ( { model | history = History.redo model.history, problems = [] } |> sync, Cmd.none, [] )

        Save ->
            if model.saving || not (isDirty model) then
                ( model, Cmd.none, [] )

            else if titleProblem l draft /= Nothing then
                ( { model | problems = [ Copy.titleLabel l ++ ": " ++ Copy.titleLength l ] }, Cmd.none, [] )

            else
                save ctx model

        Saved sent reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> wasSaved l sent result { model | keys = keys })

        UseTheirs ->
            ( Maybe.map (\page -> load page model) model.theirs |> Maybe.withDefault model, focus "status-title", [] )

        KeepMine ->
            case model.theirs of
                Just page ->
                    let
                        alive =
                            List.map .id page.components
                    in
                    save ctx { model | page = Remote.Loaded page, version = page.version, theirs = Nothing, ids = Dict.filter (\_ id -> List.member id alive) model.ids }
                        |> (\( next, cmd, outs ) -> ( next, Cmd.batch [ cmd, focus "status-title" ], outs ))

                Nothing ->
                    ( model, Cmd.none, [] )

        PreviewMsg inner ->
            PublicStatus.update inner model.preview |> (\( preview, cmd ) -> ( { model | preview = preview }, Cmd.map PreviewMsg cmd, [] ))

        PostsMsg inner ->
            let
                ( posts, cmd, event ) =
                    Posts.update ctx inner model.posts

                next =
                    { model | posts = posts }
            in
            case event of
                Posts.NoEvent ->
                    ( next, Cmd.map PostsMsg cmd, [] )

                Posts.SessionOver ->
                    ( next, Cmd.map PostsMsg cmd, [ SessionEnded ] )

                Posts.Posted ->
                    ( next, Cmd.batch [ Cmd.map PostsMsg cmd, Status.getEditorPage l Refreshed ], [ Notify Theme.Success (Copy.published l) ] )

        Focused ->
            ( model, Cmd.none, [] )


wasSaved : Locale -> Draft -> Result Remote.Problem Page -> Model -> ( Model, Cmd Msg, List Out )
wasSaved l sent result model =
    case result of
        Ok page ->
            ( { model
                | saving = False
                , page = Remote.Loaded page
                , version = page.version
                , ids = StatusDraft.idsAfterSave sent page
                , history = History.markSavedAs sent model.history
                , problems = []
                , theirs = Nothing
              }
            , Cmd.none
            , [ Notify Theme.Success (Copy.saved l) ]
            )

        Err failure ->
            case ( KlarApi.sessionEnded failure, Remote.extension "current" Status.pageDecoder failure ) of
                ( True, _ ) ->
                    ( { model | saving = False }, Cmd.none, [ SessionEnded ] )

                ( False, Just page ) ->
                    ( { model | saving = False, theirs = Just page, problems = [] }, focus "status-page-conflict", [] )

                ( False, Nothing ) ->
                    ( { model | saving = False, problems = refusals l sent failure }, Cmd.none, [] )


focus : String -> Cmd Msg
focus id =
    Klar.focus id Focused


ended : Remote.Problem -> List Out
ended failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        []


save : Context -> Model -> ( Model, Cmd Msg, List Out )
save ctx model =
    let
        draft =
            History.present model.history

        ( keys, cmd ) =
            Status.savePage (Settings.locale ctx.settings) (StatusDraft.encode model.ids model.version draft) (Saved draft) model.keys
    in
    ( { model | saving = True, problems = [], keys = keys }, cmd, [] )


closeDialog : Model -> ( Model, Cmd Msg, List Out )
closeDialog model =
    Modal.close model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] ))


applyPart : Context -> Model -> ( Model, Cmd Msg, List Out )
applyPart ctx model =
    let
        l =
            Settings.locale ctx.settings

        key =
            Maybe.withDefault ("new-" ++ String.fromInt model.added) model.editing

        apply values =
            if StatusDraft.nameTaken key values.name (History.present model.history) then
                Form.rejected [ Form.problem Component.fields.name (Copy.taken l) ] Component.form model.part
                    |> (\( part, cmd ) -> ( { model | part = part }, Cmd.map PartMsg cmd, [] ))

            else
                { model | added = model.added + 1 }
                    |> record
                        (if model.editing == Nothing then
                            Copy.didAdd l

                         else
                            Copy.didEdit l
                        )
                        (StatusDraft.setPart
                            { key = key
                            , name = String.trim values.name
                            , group = String.trim values.group
                            , description = values.description |> Maybe.withDefault "" |> String.trim
                            , services = values.services
                            }
                        )
                    |> closeDialog
    in
    case Form.toValues l Component.form model.part of
        Ok values ->
            apply values

        Err problems ->
            Form.rejected problems Component.form model.part |> (\( part, cmd ) -> ( { model | part = part }, Cmd.map PartMsg cmd, [] ))


{-| The server's field messages in the words of the page: `components.2.name` is the name of the third component.
-}
refusals : Locale -> Draft -> Remote.Problem -> List String
refusals l sent failure =
    let
        whose field =
            case String.split "." field of
                [ "components", index, _ ] ->
                    String.toInt index
                        |> Maybe.andThen (\i -> List.drop i sent.parts |> List.head)
                        |> Maybe.map (\p -> p.name ++ ": ")
                        |> Maybe.withDefault ""

                _ ->
                    ""
    in
    if Dict.isEmpty (KlarApi.fields failure) then
        [ Api.explain l failure ]

    else
        Dict.toList (KlarApi.fields failure) |> List.map (\( field, message ) -> whose field ++ message)


titleProblem : Locale -> Draft -> Maybe String
titleProblem l draft =
    if StatusDraft.titleFits draft then
        Nothing

    else
        Just (Copy.titleLength l)


{-| Undo and redo by key, also in the title and the introduction, whose every key the history records. They rest
while a dialog is open or a name is being typed: there the field has an undo of its own.
-}
shortcuts : Context -> (Msg -> msg) -> Model -> List (Shortcut.Shortcut msg)
shortcuts ctx wrap model =
    if Modal.isOpen model.dialog || Posts.isOpen model.posts || List.any InlineEdit.isEditing (Dict.values model.names) then
        []

    else
        History.shortcuts [ History.settings ctx.settings ] { onUndo = wrap Undo, onRedo = wrap Redo } |> List.map Shortcut.inInputs



-- VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Route.title l Route.StatusPage)
            , PageHeader.subtitle (Copy.subtitle l)
            , PageHeader.actions
                [ History.controls [ History.settings ctx.settings, History.showShortcuts ] { onUndo = Undo, onRedo = Redo } model.history
                , Button.view [ Button.href (Link.internal (Route.href Route.Status)), Button.newTab, Button.icon Icon.externalLink, Button.settings ctx.settings ] (Copy.openPublic l)
                , Button.view
                    [ Button.primary
                    , Button.id "status-page-save"
                    , Button.onClick Save
                    , Button.loading model.saving
                    , Button.ariaDisabled (not (isDirty model))
                    , Button.settings ctx.settings
                    ]
                    (Copy.save l)
                ]
            ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "status-page-load", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.page
                (\page ->
                    [ notices ctx model
                    , Layout.grid [ Layout.columns 2, Layout.minColumn 420, Layout.gap 5, Layout.alignStart ]
                        [ Layout.stack [ Layout.gap 4 ]
                            (pageCard ctx model
                                :: groupCards ctx model
                                ++ [ Layout.row [] [ Button.view [ Button.icon Icon.plus, Button.id "add-component", Button.onClick (OpenPart Nothing), Button.settings ctx.settings ] (Copy.addComponent l) ]
                                   , Html.map PostsMsg (Posts.view ctx page)
                                   ]
                            )
                        , Layout.stack [ Layout.gap 3, Layout.id "status-preview", Layout.ariaLabel (Copy.previewHeading l) ]
                            [ Text.heading (Copy.previewHeading l)
                            , StatusDraft.preview model.ids page (History.present model.history)
                                |> PublicStatus.preview ctx.settings model.preview
                                |> Html.map PreviewMsg
                            ]
                        ]
                    ]
                )
            )
    , overlays =
        [ Component.view ctx { modal = DialogMsg, form = PartMsg, close = ClosePart, apply = ApplyPart } (History.present model.history) model
        , Posts.viewDialog ctx (Remote.toMaybe model.page) model.posts |> Overlay.map PostsMsg
        ]
    }


notices : Context -> Model -> Html Msg
notices ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 3 ]
        [ if model.theirs == Nothing then
            Html.text ""

          else
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.id "status-page-conflict"
                , Alert.title (Copy.conflictTitle l)
                , Alert.actions
                    [ Button.view [ Button.small, Button.id "status-use-theirs", Button.onClick UseTheirs, Button.settings ctx.settings ] (Copy.useTheirs l)
                    , Button.view [ Button.small, Button.id "status-keep-mine", Button.onClick KeepMine, Button.settings ctx.settings ] (Copy.keepMine l)
                    ]
                , Alert.settings ctx.settings
                ]
                (Copy.conflictBody l)
        , if List.isEmpty model.problems then
            Html.text ""

          else
            Alert.view [ Alert.tone Theme.Danger, Alert.id "status-page-refused", Alert.title (Copy.refused l), Alert.settings ctx.settings ] (String.join " " model.problems)
        ]


pageCard : Context -> Model -> Html Msg
pageCard ctx model =
    let
        l =
            Settings.locale ctx.settings

        draft =
            History.present model.history
    in
    Card.view [ Card.title (Copy.pageHeading l), Card.headingLevel 2, Card.actions [ FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (isDirty model) ] ]
        [ Layout.stack [ Layout.gap 3 ]
            [ TextInput.view
                [ TextInput.id "status-title"
                , TextInput.label (Copy.titleLabel l)
                , TextInput.required
                , TextInput.value draft.title
                , TextInput.onInput TitleTyped
                , TextInput.errorMaybe (titleProblem l draft)
                , TextInput.settings ctx.settings
                ]
            , MarkdownEditor.view IntroMsg
                [ MarkdownEditor.label (Copy.introLabel l)
                , MarkdownEditor.rows 3
                , MarkdownEditor.maxLength 2000
                , MarkdownEditor.tabbed
                , MarkdownEditor.toolbar [ MarkdownEditor.bold, MarkdownEditor.italic, MarkdownEditor.link, MarkdownEditor.bulletList ]
                , MarkdownEditor.settings ctx.settings
                ]
                model.intro
            ]
        ]


groupCards : Context -> Model -> List (Html Msg)
groupCards ctx model =
    let
        l =
            Settings.locale ctx.settings

        all =
            StatusDraft.groups (History.present model.history)

        serviceNames =
            Remote.toMaybe model.services |> Maybe.withDefault [] |> Dict.fromList

        card index ( group, parts ) =
            case Dict.get group model.lists of
                Nothing ->
                    Html.text ""

                Just list ->
                    Card.view
                        [ Card.title group
                        , Card.headingLevel 2
                        , Card.actions
                            [ Button.iconOnly [ Button.ghost, Button.small, Button.id (groupMoveId -1 group), Button.ariaDisabled (index == 0), Button.onClick (MoveGroup -1 group) ] Icon.arrowUp (Copy.groupUp l group)
                            , Button.iconOnly [ Button.ghost, Button.small, Button.id (groupMoveId 1 group), Button.ariaDisabled (index == List.length all - 1), Button.onClick (MoveGroup 1 group) ] Icon.arrowDown (Copy.groupDown l group)
                            ]
                        ]
                        [ Sortable.view (ListMsg group)
                            [ Sortable.ariaLabel (Copy.orderOf l group), Sortable.moveButtons, Sortable.settings ctx.settings ]
                            list
                            (List.map (\part -> Sortable.item Ids.string part.key part.name (partView ctx model serviceNames part)) parts)
                        ]
    in
    List.indexedMap card all


{-| The arrow of a group. It is off at the end of the list and keeps the focus there.
-}
groupMoveId : Int -> String -> String
groupMoveId step group =
    (if step < 0 then
        "group-up-"

     else
        "group-down-"
    )
        ++ Url.percentEncode group


partView : Context -> Model -> Dict String String -> Part -> Html Msg
partView ctx model serviceNames part =
    let
        l =
            Settings.locale ctx.settings

        check text =
            if String.length (String.trim text) < 2 then
                Just (Copy.nameLength l)

            else if StatusDraft.nameTaken part.key text (History.present model.history) then
                Just (Copy.taken l)

            else
                Nothing
    in
    Layout.row [ Layout.gap 2, Layout.justifyBetween, Layout.alignCenter ]
        [ Layout.stack [ Layout.gap 1, Layout.grow ]
            [ case Dict.get part.key model.names of
                Just state ->
                    InlineEdit.view (NameMsg part.key)
                        [ InlineEdit.ariaLabel (Copy.nameOf l part.name)
                        , InlineEdit.required
                        , InlineEdit.maxLength 60
                        , InlineEdit.validate check
                        , InlineEdit.settings ctx.settings
                        ]
                        state

                Nothing ->
                    Html.text part.name
            , Text.caption
                (if List.isEmpty part.services then
                    Copy.noServices l

                 else
                    Copy.linked l (List.map (\key -> Dict.get key serviceNames |> Maybe.withDefault key) part.services)
                )
            ]
        , Layout.row [ Layout.gap 1 ]
            [ Button.iconOnly [ Button.ghost, Button.small, Button.id (editId part.key), Button.onClick (OpenPart (Just part)) ] Icon.edit (Copy.editComponent l part.name)
            , Button.iconOnly [ Button.ghost, Button.small, Button.onClick (Remove part.key) ] Icon.trash (Copy.removeComponent l part.name)
            ]
        ]


editId : String -> String
editId key =
    "edit-component-" ++ key
