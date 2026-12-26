module Page.Views exposing (Model, Msg, init, overlays, update, view)

{-| Screen 20: the saved views. The person's own views and the ones shared with them: rename in
place, share or stop sharing (by permission), move up or down (the first five of the own views
are in the navigation), delete after a question. Opening one goes to its list. A view someone
else owns can be opened and nothing more: its controls are disabled and say why.
-}

import Api exposing (Failure)
import Api.Views as Views exposing (Record)
import Context exposing (Context, Out(..))
import Copy
import Copy.Failure
import Copy.Views as Text
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as E
import Klar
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
    , seq : Int
    }


type Msg
    = Loaded (Result Failure (List Record))
    | Reload
    | NameMsg Int InlineEdit.Msg
    | Renamed Int (Result Failure Record)
    | Share Record Bool
    | Shared (Result Failure Record)
    | Move Record Int
    | Moved Record Int (Result Failure (List Record))
    | Ask Record
    | DialogMsg ConfirmDialog.Msg
    | ConfirmDelete
    | CancelDelete
    | Deleted (Result Failure ())
    | NoOp


init : ( Model, Cmd Msg )
init =
    ( { views = Remote.Loading
      , names = Dict.empty
      , confirm = ConfirmDialog.init "view-delete-dialog"
      , doomed = Nothing
      , seq = 0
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


key : Context -> Model -> String -> ( Model, String )
key ctx model tag =
    ( { model | seq = model.seq + 1 }, ctx.keySeed ++ "views-" ++ tag ++ String.fromInt model.seq )


ended : Locale -> Failure -> List Out
ended l failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        [ Refused (Copy.Failure.message l failure) ]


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

        Loaded (Err failure) ->
            ( { model | views = Remote.settle model.views (Err (Api.toProblem failure)) }
            , Cmd.none
            , if failure.status == 401 then
                [ SessionEnded ]

              else
                []
            )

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
                                    let
                                        ( m, k ) =
                                            key ctx model ("rename" ++ String.fromInt id)
                                    in
                                    ( m
                                    , Api.send
                                        { method = "PUT"
                                        , path = "views/" ++ String.fromInt id
                                        , body = Just (E.object [ ( "version", E.int record.version ), ( "name", E.string (String.trim text) ) ])
                                        , key = Just k
                                        }
                                        Views.recordDecoder
                                        (Renamed id)
                                    )

                                _ ->
                                    ( model, Cmd.none )
                    in
                    ( { moved | names = Dict.insert id next moved.names }, Cmd.batch [ Cmd.map (NameMsg id) cmd, request ], [] )

                _ ->
                    ( model, Cmd.none, [] )

        Renamed id (Ok _) ->
            ( { model | names = Dict.update id (Maybe.map InlineEdit.saved) model.names }, load, [ RefreshViews ] )

        Renamed id (Err failure) ->
            ( { model | names = Dict.update id (Maybe.map (InlineEdit.failed (Api.toProblem failure))) model.names }
            , Cmd.none
            , if failure.status == 401 then
                [ SessionEnded ]

              else
                []
            )

        Share record on ->
            let
                ( moved, k ) =
                    key ctx model ("share" ++ String.fromInt record.id)
            in
            ( moved
            , Api.send
                { method = "PUT"
                , path = "views/" ++ String.fromInt record.id
                , body = Just (E.object [ ( "version", E.int record.version ), ( "shared", E.bool on ) ])
                , key = Just k
                }
                Views.recordDecoder
                Shared
            , []
            )

        Shared (Ok _) ->
            ( model, load, [ RefreshViews, RefusalOver ] )

        Shared (Err failure) ->
            ( model, load, ended l failure )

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

                ( moved, k ) =
                    key ctx model "order"
            in
            if target == index then
                ( model, Cmd.none, [] )

            else
                ( moved, Views.reorder k reordered (Moved record target), [] )

        Moved record place (Ok list) ->
            let
                own =
                    List.length (List.filter (\r -> r.userId == ctx.me) list)

                -- The view moved away under the keyboard: its button follows it. At an end that button is disabled.
                button =
                    if place == 0 || (place > oldPlace && place < own - 1) then
                        downId

                    else
                        upId

                oldPlace =
                    records model |> List.filter (\r -> r.userId == ctx.me) |> List.indexedMap Tuple.pair |> List.filter (\( _, r ) -> r.id == record.id) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault place
            in
            update ctx (Loaded (Ok list)) model |> (\( m, c, o ) -> ( m, Cmd.batch [ c, Klar.focus (button record.id) NoOp ], RefreshViews :: RefusalOver :: o ))

        Moved _ _ (Err failure) ->
            ( model, load, ended l failure )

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
                    let
                        ( moved, k ) =
                            key ctx model ("delete" ++ String.fromInt record.id)
                    in
                    ( { moved | confirm = ConfirmDialog.setBusy moved.confirm }, Views.remove k record.id Deleted, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Deleted (Ok ()) ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.confirm

                name =
                    Maybe.map .name model.doomed |> Maybe.withDefault ""

                focus =
                    model.doomed
                        |> Maybe.andThen (\record -> Ui.beside .id record.id (records model))
                        |> Maybe.map (\record -> Klar.focus (openId record.id) NoOp)
                        |> Maybe.withDefault Cmd.none
            in
            ( { model | confirm = confirm, doomed = Nothing }, Cmd.batch [ Cmd.map DialogMsg cmd, focus, load ], [ RefreshViews, Notify (Text.deleted l name) ] )

        Deleted (Err failure) ->
            ( { model | confirm = ConfirmDialog.setFailed (Api.toProblem failure) model.confirm }
            , Cmd.none
            , if failure.status == 401 then
                [ SessionEnded ]

              else
                []
            )

        NoOp ->
            ( model, Cmd.none, [] )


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
                        Html.ul [ Attr.attribute "aria-label" (Text.viewsLabel l), Attr.style "list-style" "none", Attr.style "padding" "0", Attr.style "margin" "0" ]
                            (List.map (row ctx model list) list)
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
