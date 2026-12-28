module Page.Views exposing (Model, Msg, init, overlays, update, view)

{-| Screen 20: the saved views. The person's own views and the ones shared with them: rename in
place, share or stop sharing (by permission), move up or down (the first five of the own views
are in the navigation), delete after a question. Opening one goes to its list. A view someone
else owns can be opened and nothing more: its controls are disabled and say why.
-}

import Api
import Api.Views as Views exposing (Record)
import Context exposing (Context, Out(..))
import Copy
import Copy.Failure
import Copy.Views as Text
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed
import Json.Encode as E
import Klar
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.ErrorState as ErrorState
import Klar.Icon as Icon
import Klar.InlineEdit as InlineEdit
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Text as KText
import Klar.Theme as Theme
import Klar.Tooltip as Tooltip
import Ui
import Url


type alias Model =
    { views : Remote (List Record)
    , names : Dict Int InlineEdit.State
    , confirm : ConfirmDialog.State
    , doomed : Maybe Record
    , keys : KlarApi.Keys
    }


type Msg
    = Loaded (Result Remote.Problem (List Record))
    | Reload
    | NameMsg Int InlineEdit.Msg
    | Renamed Int (KlarApi.Reply Record)
    | Share Record Bool
    | Shared (KlarApi.Reply Record)
    | Move Record Int
    | Moved Record Int (KlarApi.Reply (List Record))
    | Ask Record
    | DialogMsg ConfirmDialog.Msg
    | ConfirmDelete
    | CancelDelete
    | Deleted (KlarApi.Reply ())
    | NoOp


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { views = Remote.Loading
      , names = Dict.empty
      , confirm = ConfirmDialog.init "view-delete-dialog"
      , doomed = Nothing
      , keys = KlarApi.keys (ctx.keySeed ++ "views")
      }
    , load
    )


load : Cmd Msg
load =
    Api.get "views" Views.listDecoder Loaded


{-| The own views come first, in the order of their positions: the navigation shows the first five.
-}
records : Model -> List Record
records model =
    Remote.toMaybe model.views |> Maybe.withDefault []


{-| A refusal that has no field or dialog to stand in.
-}
refusal : Locale -> Remote.Problem -> List Out
refusal l problem =
    if KlarApi.sessionEnded problem then
        [ SessionEnded ]

    else
        [ Refused (Copy.Failure.message l problem) ]


ended : Remote.Problem -> List Out
ended problem =
    if KlarApi.sessionEnded problem then
        [ SessionEnded ]

    else
        []


{-| A change of one view, from the version it was read in.
-}
change : Record -> ( String, E.Value ) -> (KlarApi.Reply Record -> Msg) -> Model -> ( Model, Cmd Msg )
change record field =
    Api.write
        { method = "PUT"
        , path = "views/" ++ String.fromInt record.id
        , body = Just (E.object [ ( "version", E.int record.version ), field ])
        }
        Views.recordDecoder


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        Loaded (Ok list) ->
            ( { model
                | views = Remote.settle model.views (Ok list)
                , names = List.foldl (\r names -> Dict.update r.id (\old -> Just (keepName r old)) names) Dict.empty list
              }
            , Cmd.none
            , []
            )

        Loaded (Err problem) ->
            ( { model | views = Remote.settle model.views (Err problem) }, Cmd.none, ended problem )

        Reload ->
            ( { model | views = Remote.refresh model.views }, load, [] )

        NameMsg id inner ->
            case ( Dict.get id model.names, List.filter (\r -> r.id == id) (records model) |> List.head ) of
                ( Just state, Just record ) ->
                    let
                        ( next, cmd ) =
                            InlineEdit.update inner state

                        starts =
                            InlineEdit.isSaving next && not (InlineEdit.isSaving state)

                        ( moved, request ) =
                            case ( starts, InlineEdit.pending next ) of
                                ( True, Just text ) ->
                                    change record ( "name", E.string (String.trim text) ) (Renamed id) model

                                _ ->
                                    ( model, Cmd.none )
                    in
                    ( { moved | names = Dict.insert id next moved.names }, Cmd.batch [ Cmd.map (NameMsg id) cmd, request ], [] )

                _ ->
                    ( model, Cmd.none, [] )

        Renamed id reply ->
            case Api.settle reply model of
                ( settled, Ok _ ) ->
                    ( { settled | names = Dict.update id (Maybe.map InlineEdit.saved) settled.names }, load, [ RefreshViews ] )

                ( settled, Err problem ) ->
                    ( { settled | names = Dict.update id (Maybe.map (InlineEdit.failed problem)) settled.names }, Cmd.none, ended problem )

        Share record on ->
            change record ( "shared", E.bool on ) Shared model |> (\( sent, cmd ) -> ( sent, cmd, [] ))

        Shared reply ->
            case Api.settle reply model of
                ( settled, Ok _ ) ->
                    ( settled, load, [ RefreshViews, RefusalOver ] )

                ( settled, Err problem ) ->
                    ( settled, load, refusal l problem )

        Move record step ->
            let
                own =
                    List.filter (\r -> r.userId == ctx.me) (records model)

                ids =
                    List.map .id own

                index =
                    List.indexedMap Tuple.pair ids |> List.filter (\( _, id ) -> id == record.id) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 0

                target =
                    clamp 0 (List.length ids - 1) (index + step)

                without =
                    List.filter (\id -> id /= record.id) ids

                reordered =
                    List.take target without ++ [ record.id ] ++ List.drop target without
            in
            if target == index then
                ( model, Cmd.none, [] )

            else
                Views.reorder reordered (Moved record target) model |> (\( sent, cmd ) -> ( sent, cmd, [] ))

        Moved record place reply ->
            case Api.settle reply model of
                ( settled, Ok list ) ->
                    afterMove ctx record place list settled

                ( settled, Err problem ) ->
                    ( settled, load, refusal l problem )

        Ask record ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open (deleteId record.id) model.confirm
            in
            ( { model | confirm = confirm, doomed = Just record }, Cmd.map DialogMsg cmd, [] )

        DialogMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map DialogMsg cmd, [] )

        CancelDelete ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.confirm
            in
            ( { model | confirm = confirm, doomed = Nothing }, Cmd.map DialogMsg cmd, [] )

        ConfirmDelete ->
            case model.doomed of
                Just record ->
                    Views.remove record.id Deleted { model | confirm = ConfirmDialog.setBusy model.confirm } |> (\( sent, cmd ) -> ( sent, cmd, [] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        Deleted reply ->
            case Api.settle reply model of
                ( settled, Ok () ) ->
                    let
                        ( confirm, cmd ) =
                            ConfirmDialog.close settled.confirm

                        name =
                            Maybe.map .name settled.doomed |> Maybe.withDefault ""

                        focus =
                            settled.doomed
                                |> Maybe.andThen (\record -> Ui.beside .id record.id (records settled))
                                |> Maybe.map (\record -> Klar.focus (openId record.id) NoOp)
                                |> Maybe.withDefault Cmd.none
                    in
                    ( { settled | confirm = confirm, doomed = Nothing }, Cmd.batch [ Cmd.map DialogMsg cmd, focus, load ], [ RefreshViews, Notify (Text.deleted l name) ] )

                ( settled, Err problem ) ->
                    ( { settled | confirm = ConfirmDialog.setFailed problem settled.confirm }, Cmd.none, ended problem )

        NoOp ->
            ( model, Cmd.none, [] )


{-| The list in its new order. The view moved away under the keyboard: its button follows it. At an end that
button is disabled.
-}
afterMove : Context -> Record -> Int -> List Record -> Model -> ( Model, Cmd Msg, List Out )
afterMove ctx record place list model =
    let
        own =
            List.filter (\r -> r.userId == ctx.me)

        oldPlace =
            own (records model) |> List.indexedMap Tuple.pair |> List.filter (\( _, r ) -> r.id == record.id) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault place

        button =
            if place == 0 || (place > oldPlace && place < List.length (own list) - 1) then
                downId

            else
                upId
    in
    update ctx (Loaded (Ok list)) model |> (\( m, c, o ) -> ( m, Cmd.batch [ c, Klar.focus (button record.id) NoOp ], RefreshViews :: RefusalOver :: o ))


keepName : Record -> Maybe InlineEdit.State -> InlineEdit.State
keepName record old =
    case old of
        Just state ->
            if InlineEdit.isEditing state || InlineEdit.isSaving state then
                state

            else
                InlineEdit.init (nameId record) record.name

        Nothing ->
            InlineEdit.init (nameId record) record.name


nameId : Record -> String
nameId record =
    "view-name-" ++ String.fromInt record.id


openId : Int -> String
openId id =
    "view-open-" ++ String.fromInt id


upId : Int -> String
upId id =
    "view-up-" ++ String.fromInt id


downId : Int -> String
downId id =
    "view-down-" ++ String.fromInt id


deleteId : Int -> String
deleteId id =
    "view-delete-" ++ String.fromInt id


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Settings.locale ctx.settings

        name =
            Maybe.map .name model.doomed |> Maybe.withDefault ""
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.message (Text.deleteMessage l name)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.confirmLabel (Text.deleteLabel l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.onConfirm ConfirmDelete
        , ConfirmDialog.onCancel CancelDelete
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (Text.deleteTitle l)
    ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Text.viewsTitle l), PageHeader.subtitle (Text.viewsHint l) ]
        , case model.views of
            Remote.Failed problem ->
                ErrorState.view [ ErrorState.onRetry Reload, ErrorState.settings ctx.settings ] problem

            _ ->
                case records model of
                    [] ->
                        if Remote.isLoading model.views then
                            Html.text ""

                        else
                            EmptyState.view [ EmptyState.title (Text.empty l), EmptyState.description (Text.emptyHint l), EmptyState.settings ctx.settings ]

                    list ->
                        -- keyed: the focus stays with its view when a view above it goes away
                        Html.Keyed.ul [ Attr.attribute "aria-label" (Text.viewsLabel l), Attr.style "list-style" "none", Attr.style "padding" "0", Attr.style "margin" "0" ]
                            (List.map (\record -> ( String.fromInt record.id, row ctx model list record )) list)
        ]


row : Context -> Model -> List Record -> Record -> Html Msg
row ctx model all record =
    let
        l =
            Settings.locale ctx.settings

        mine =
            record.userId == ctx.me

        own =
            List.filter (\r -> r.userId == ctx.me) all |> List.map .id

        first =
            List.head own == Just record.id

        last =
            List.head (List.reverse own) == Just record.id

        lock =
            Text.sharedBy l record.ownerName

        withReason reason control =
            if mine then
                control

            else
                Tooltip.wrap [ Tooltip.focusable, Tooltip.settings ctx.settings ] reason (\attrs -> Html.span attrs [ control ])
    in
    Html.li [ Attr.id ("view-row-" ++ String.fromInt record.id), Attr.style "padding" "0.5rem 0" ]
        [ Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
            [ if mine then
                case Dict.get record.id model.names of
                    Just state ->
                        InlineEdit.view (NameMsg record.id)
                            [ InlineEdit.ariaLabel (Text.renameLabel l record.name), InlineEdit.maxLength 60, InlineEdit.required, InlineEdit.settings ctx.settings ]
                            state

                    Nothing ->
                        Html.text record.name

              else
                -- Someone else's view: the name is plain text, with the owner beside it.
                Layout.row [ Layout.gap 2, Layout.alignCenter ]
                    [ Html.text record.name
                    , KText.caption (Text.sharedBy l record.ownerName)
                    ]
            , KText.caption (Text.scopeName l record.scope)
            , withReason lock
                (Switch.view
                    [ Switch.checked record.shared
                    , Switch.ariaLabel (Text.sharedLabel l record.name)
                    , Switch.disabled (not mine || not (ctx.can "view.share"))
                    , Switch.onCheck (Share record)
                    , Switch.settings ctx.settings
                    ]
                )
            , Button.view
                [ Button.small
                , Button.secondary
                , Button.id (openId record.id)
                , Button.href (Link.internal (openAddress record))
                , Button.ariaLabel (Text.open l record.name)
                , Button.settings ctx.settings
                ]
                (Text.openLabel l)
            , if mine then
                Layout.row [ Layout.gap 1 ]
                    [ Button.iconOnly [ Button.small, Button.ghost, Button.id (upId record.id), Button.disabled first, Button.onClick (Move record -1), Button.settings ctx.settings ] Icon.arrowUp (Text.moveUp l record.name)
                    , Button.iconOnly [ Button.small, Button.ghost, Button.id (downId record.id), Button.disabled last, Button.onClick (Move record 1), Button.settings ctx.settings ] Icon.arrowDown (Text.moveDown l record.name)
                    ]

              else
                Html.text ""
            , withReason lock
                (Button.iconOnly
                    [ Button.small
                    , Button.ghost
                    , Button.danger
                    , Button.id (deleteId record.id)
                    , Button.disabled (not mine)
                    , Button.onClick (Ask record)
                    , Button.settings ctx.settings
                    ]
                    Icon.trash
                    (Text.delete l record.name)
                )
            ]
        ]


{-| A view opens in its own list, by name: the list applies it when the views have come.
-}
openAddress : Record -> String
openAddress record =
    (if record.scope == "my" then
        "/my"

     else
        "/issues"
    )
        ++ "?view="
        ++ Url.percentEncode record.name
