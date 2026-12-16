module Page.Rooms exposing (Model, Msg, init, overlays, update, view)

{-| Screen 9, the rooms: one client-side table grouped by building, and the drawer that adds or
edits a room (the pattern of `Page.Guardian`).
-}

import Api
import Api.Catalogue exposing (Room)
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConflictResolver as Conflict
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.RoomSpec as Spec
import Ui exposing (Effect(..))


type alias Model =
    { rooms : Remote (List Room)
    , table : Table.State Int
    , drawer : Drawer.State
    , form : Form.State ()
    , editing : Maybe Room
    , latest : Remote Room
    , conflict : Conflict.State
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure (List Room))
    | GotLatest Int (Result Api.Failure (List Room))
    | ConflictMsg Conflict.Msg
    | Merged (List ( String, Maybe String ))
    | Reload
    | TableMsg Table.Msg
    | OpenNew
    | OpenEdit Room
    | CloseEdit
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Room)


init : Context -> String -> ( Model, Cmd Msg )
init context nonce =
    ( { rooms = Remote.Loading
      , table = Table.init "rooms"
      , drawer = Drawer.init "room-drawer"
      , form = blank
      , editing = Nothing
      , latest = Remote.NotAsked
      , conflict = Conflict.init "room-conflict"
      , keys = Api.initKeys nonce
      }
    , load context
    )


blank : Form.State ()
blank =
    Form.init Spec.form
        |> Form.set Spec.fields.roomType (Just "classroom")
        |> Form.set Spec.fields.floor (Just 1)
        |> Form.set Spec.fields.active True
        |> Form.markClean


load : Context -> Cmd Msg
load context =
    Ui.get context.settings "/api/rooms" Api.Catalogue.roomsDecoder Got


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( rooms, effect ) =
                    Ui.settle model.rooms result
            in
            ( { model | rooms = rooms }, Cmd.none, effect )

        Reload ->
            ( { model | rooms = Remote.refresh model.rooms }, load context, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        OpenNew ->
            let
                ( drawer, cmd ) =
                    Drawer.open "room-new" (Drawer.setInitialFocus [ "room-code" ] model.drawer)
            in
            ( { model | drawer = drawer, form = blank, editing = Nothing, latest = Remote.NotAsked, conflict = Conflict.reset model.conflict }, Cmd.map DrawerMsg cmd, NoEffect )

        OpenEdit room ->
            let
                ( drawer, cmd ) =
                    Drawer.open ("room-edit-" ++ String.fromInt room.id) (Drawer.setInitialFocus [ "room-code" ] model.drawer)
            in
            ( { model
                | drawer = drawer
                , form = Form.init Spec.form |> Spec.fill room |> Form.markClean
                , editing = Just room
                , latest = Remote.NotAsked
                , conflict = Conflict.reset model.conflict
              }
            , Cmd.map DrawerMsg cmd
            , NoEffect
            )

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
                        , method =
                            if model.editing == Nothing then
                                "POST"

                            else
                                "PUT"
                        , path = model.editing |> Maybe.map (\room -> "/api/rooms/" ++ String.fromInt room.id) |> Maybe.withDefault "/api/rooms"
                        , key = key
                        , body = Just (Spec.encode (model.editing |> Maybe.map .version |> Maybe.withDefault 0) r.values)
                        , decoder = Api.Catalogue.roomDecoder
                        , toMsg = Saved r.ticket
                        }
            in
            if saving model then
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
                Ok room ->
                    let
                        ( drawer, closeCmd ) =
                            Drawer.close model.drawer
                    in
                    ( { settled
                        | form = Form.markClean state
                        , drawer = drawer
                        , editing = Nothing
                        , latest = Remote.NotAsked
                        , conflict = Conflict.reset model.conflict
                        , rooms = Remote.refresh model.rooms
                      }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closeCmd, load context ]
                    , Notice (text (Settings.locale context.settings) "Rom" "Rooms") room.code
                    )

                Err failure ->
                    case ( failure.status, model.editing ) of
                        ( 409, Just room ) ->
                            ( { settled | latest = Remote.refresh model.latest, conflict = Conflict.reset model.conflict }
                            , Cmd.batch [ Cmd.map FormMsg cmd, Ui.get context.settings "/api/rooms" Api.Catalogue.roomsDecoder (GotLatest room.id) ]
                            , NoEffect
                            )

                        _ ->
                            ( settled
                            , Cmd.map FormMsg cmd
                            , if failure.status == 401 then
                                Unauthorized

                              else
                                NoEffect
                            )

        GotLatest id result ->
            case result of
                Ok rooms ->
                    ( { model
                        | latest =
                            rooms
                                |> List.filter (\r -> r.id == id)
                                |> List.head
                                |> Maybe.map Remote.Loaded
                                |> Maybe.withDefault Remote.NotAsked
                        , rooms = Remote.Loaded rooms
                      }
                    , Cmd.none
                    , NoEffect
                    )

                Err failure ->
                    ( model
                    , Cmd.none
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )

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
                            , editing = Just theirs
                            , latest = Remote.NotAsked
                            , conflict = Conflict.reset model.conflict
                        }

                Nothing ->
                    ( model, Cmd.none, NoEffect )


yesNo : Locale -> Bool -> String
yesNo locale on =
    if on then
        text locale "Ja" "Yes"

    else
        text locale "Nei" "No"


compared : Locale -> List ( String, String, Spec.Values -> String )
compared locale =
    [ ( "code", text locale "Kode" "Code", .code )
    , ( "building", text locale "Bygg" "Building", .building )
    , ( "floor", text locale "Etasje" "Floor", .floor >> String.fromInt )
    , ( "capacity", text locale "Kapasitet" "Capacity", .capacity >> String.fromInt )
    , ( "type", text locale "Type" "Type", .roomType >> typeName locale )
    , ( "active", text locale "Aktiv" "Active", .active >> yesNo locale )
    ]


merge : Locale -> ( String, Maybe String ) -> Form.State () -> Form.State ()
merge locale ( id, value ) state =
    let
        v =
            Maybe.withDefault "" value

        f =
            Spec.fields
    in
    case id of
        "code" ->
            Form.set f.code v state

        "building" ->
            Form.set f.building v state

        "floor" ->
            Form.set f.floor (String.toInt v) state

        "capacity" ->
            Form.set f.capacity (String.toFloat v) state

        "type" ->
            Form.set f.roomType (Spec.roomTypes |> List.filter (\t -> typeName locale t == v) |> List.head) state

        "active" ->
            Form.set f.active (v == yesNo locale True) state

        _ ->
            state


conflictFields : Locale -> Model -> Room -> List (Conflict.Field String)
conflictFields locale model theirs =
    case ( model.editing, Result.toMaybe (Form.toValues locale Spec.form model.form) ) of
        ( Just base, Just yours ) ->
            List.map
                (\( id, label, get ) ->
                    Conflict.field id
                        label
                        { base = Just (get (Spec.fromRoom base))
                        , yours = Just (get yours)
                        , theirs = Just (get (Spec.fromRoom theirs))
                        }
                )
                (compared locale)

        _ ->
            []


viewConflict : Context -> Model -> Html Msg
viewConflict context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        title =
            text locale "Rommet er endret av noen andre" "Someone else changed this room"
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


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


typeName : Locale -> String -> String
typeName locale roomType =
    case roomType of
        "classroom" ->
            text locale "Klasserom" "Classroom"

        "lab" ->
            text locale "Laboratorium" "Laboratory"

        "gym" ->
            text locale "Gymsal" "Gym"

        "music" ->
            text locale "Musikkrom" "Music room"

        "art" ->
            text locale "Formingsrom" "Art room"

        _ ->
            text locale "Aula" "Hall"


columns : Context -> Locale -> List (Table.Column Room Msg)
columns context locale =
    [ Table.text (Table.columnId "code") (text locale "Kode" "Code") .code [ Table.width 120 ]
    , Table.text (Table.columnId "building") (text locale "Bygg" "Building") .building [ Table.width 140 ]
    , Table.int (Table.columnId "floor") (text locale "Etasje" "Floor") .floor [ Table.alignRight, Table.width 90 ]
    , Table.int (Table.columnId "capacity") (text locale "Kapasitet" "Capacity") .capacity [ Table.alignRight, Table.width 110 ]
    , Table.int (Table.columnId "lessonsWeek") (text locale "Timer denne uken" "Lessons this week") .lessonsWeek [ Table.alignRight, Table.width 150 ]
    , Table.text (Table.columnId "type") (text locale "Type" "Type") (\r -> typeName locale r.roomType) [ Table.minWidth 140 ]
    , Table.text (Table.columnId "active")
        (text locale "Status" "Status")
        (\r ->
            if r.active then
                text locale "Aktiv" "Active"

            else
                text locale "Ute av bruk" "Out of use"
        )
        [ Table.width 120 ]
    ]
        ++ (if Context.can context "course.write" then
                [ Table.text (Table.columnId "edit")
                    (text locale "Handling" "Action")
                    (\_ -> "")
                    [ Table.width 110
                    , Table.unsortable
                    , Table.cell
                        (\r ->
                            Button.view
                                [ Button.secondary
                                , Button.small
                                , Button.id ("room-edit-" ++ String.fromInt r.id)
                                , Button.ariaLabel (text locale "Rediger rom " "Edit room " ++ r.code)
                                , Button.onClick (OpenEdit r)
                                , Button.settings context.settings
                                ]
                                (text locale "Rediger" "Edit")
                        )
                    ]
                ]

            else
                []
           )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    ListKit.frame
        { title = text locale "Rom" "Rooms"
        , intro = text locale "Rommene på skolen, gruppert etter bygg." "The school's rooms, grouped by building."
        , actions =
            if Context.can context "course.write" then
                [ Button.view
                    [ Button.primary
                    , Button.icon Icon.plus
                    , Button.id "room-new"
                    , Button.onClick OpenNew
                    , Button.settings settings
                    ]
                    (text locale "Nytt rom" "New room")
                ]

            else
                []
        }
        (Table.view TableMsg
            [ Table.ariaLabel (text locale "Romliste" "Room list")
            , Table.settings settings
            , Table.columns (columns context locale)
            , Table.rowId Ids.int .id
            , Table.remote model.rooms
            , Table.onRetry Reload
            , Table.searchable
            , Table.searchPlaceholder (text locale "Søk etter kode eller bygg" "Search by code or building")
            , Table.groupBy (Table.columnId "building")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.emptyState [ EmptyState.title (text locale "Ingen rom" "No rooms") ]
            ]
            model.table
        )


{-| The drawer, for the shell's overlays.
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
        , Drawer.settings settings
        ]
        model.drawer
        (if model.editing == Nothing then
            text locale "Nytt rom" "New room"

         else
            text locale "Rediger rom" "Edit room"
        )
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
        [ FormLayout.id "room-form", FormLayout.onSubmit Save, FormLayout.saving busy, FormLayout.settings settings ]
        [ FormLayout.requiredNote [ FormLayout.settings settings ]
        , Form.summary bound
        , FormLayout.grid 1
            [ Form.textInput bound f.code [ TextInput.autofocus, TextInput.settings settings ]
            , Form.textInput bound f.building [ TextInput.settings settings ]
            , Form.select bound f.floor (Remote.Loaded (List.map (\n -> Select.option n (String.fromInt n)) (List.range -2 20))) [ Select.settings settings ]
            , Form.numberInput bound f.capacity [ NumberInput.settings settings ]
            , Form.select bound f.roomType (Remote.Loaded (List.map (\t -> Select.option t (typeName locale t)) Spec.roomTypes)) [ Select.settings settings ]
            ]
        , Form.switch bound f.active [ Switch.settings settings ]
        , FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.id "room-cancel", Button.onClick CloseEdit, Button.settings settings ] (Copy.cancel locale)
            , Button.view [ Button.primary, Button.submit, Button.loading busy, Button.id "room-save", Button.settings settings ]
                (text locale "Lagre" "Save")
            ]
        ]
