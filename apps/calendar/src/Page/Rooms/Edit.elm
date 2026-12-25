module Page.Rooms.Edit exposing (Model, Msg, enter, init, isDirty, update, view)

{-| The form of a room (screen 22, N11b), for those who run the rooms: a new one, or one that is changed
at the version it was read at. When somebody else saved it first, both versions are shown and the
chosen values go on theirs.
-}

import Api exposing (Failure)
import Api.People
import Api.RoomRecords as Records exposing (Room, Site, Values)
import Api.Write as Write
import Context exposing (Context, Out(..))
import Copy.Admin
import Copy.RoomRecords as Copy
import Copy.Rooms
import Html exposing (Html)
import Json.Decode as Decode
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.MultiSelect as MultiSelect
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Theme as Theme
import Links
import NoSites
import Page.People.Hours as Hours
import Page.Status as Status
import WriteKey



-- THE FORM


type alias Fields =
    { name : Form.Field String
    , site : Form.Field (Maybe String)
    , floor : Form.Field (Maybe Int)
    , capacity : Form.Field (Maybe Float)
    , features : Form.Field (List String)
    , policy : Form.Field (Maybe String)
    , departments : Form.Field (List String)
    , longest : Form.Field (Maybe Float)
    , notice : Form.Field (Maybe Float)
    }


form : Form.Form () Fields Values
form =
    let
        make name site floor capacity features policy departments longest notice =
            { name = name, siteId = site, floor = floor, capacity = round capacity, features = features, policy = policy, departments = departments, maxMinutes = round longest, minNotice = round notice }
    in
    Spec.define "room" Fields make
        |> Spec.with (Spec.text "Name" |> Spec.label Copy.name |> Spec.required |> Spec.serverKey "name")
        |> Spec.with (Spec.choice Ids.string "Site" |> Spec.label Copy.Rooms.site |> Spec.required |> Spec.serverKey "siteId")
        |> Spec.with (Spec.choice Ids.int "Floor" |> Spec.label Copy.Rooms.floor |> Spec.required |> Spec.serverKey "floor")
        |> Spec.with (Spec.number "Seats" |> Spec.label Copy.capacity |> Spec.range 1 500 |> Spec.whole |> Spec.required |> Spec.serverKey "capacity")
        |> Spec.with (Spec.choices Ids.string "Equipment" |> Spec.label Copy.equipment |> Spec.serverKey "features")
        |> Spec.with (Spec.choice Ids.string "Who may book" |> Spec.label Copy.policyHelp |> Spec.required |> Spec.initial (Just "open") |> Spec.serverKey "policy")
        |> Spec.with (Spec.choices Ids.string "Departments" |> Spec.label Copy.departments |> Spec.serverKey "departments")
        |> Spec.with (Spec.number "Longest booking" |> Spec.label Copy.longest |> Spec.range 0 1440 |> Spec.whole |> Spec.required |> Spec.initial (Just 0) |> Spec.serverKey "maxMinutes")
        |> Spec.with (Spec.number "Shortest notice" |> Spec.label Copy.notice |> Spec.range 0 86400 |> Spec.whole |> Spec.required |> Spec.initial (Just 0) |> Spec.serverKey "minNoticeMinutes")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


fill : Room -> Form.State () -> Form.State ()
fill room state =
    List.foldl (\part next -> part.take room next) state parts |> Form.markClean


{-| Every field once: how a stored room shows it, how the form does, and how the form takes the
stored value. The conflict and `fill` are made of it.
-}
parts : List { key : String, stored : Locale -> Room -> String, typed : Locale -> List Site -> Form.State () -> String, take : Room -> Form.State () -> Form.State () }
parts =
    let
        number get =
            Form.get get >> Maybe.map String.fromFloat >> Maybe.withDefault ""
    in
    [ { key = "name", stored = \_ -> .name, typed = \_ _ -> Form.get fields.name, take = .name >> Form.set fields.name }
    , { key = "site"
      , stored = \_ -> .site
      , typed = \_ sites state -> List.filter (\site -> Just site.id == Form.get fields.site state) sites |> List.head |> Maybe.map .name |> Maybe.withDefault ""
      , take = .siteId >> Just >> Form.set fields.site
      }
    , { key = "floor", stored = \_ -> .floor >> String.fromInt, typed = \_ _ -> Form.get fields.floor >> Maybe.map String.fromInt >> Maybe.withDefault "", take = .floor >> Just >> Form.set fields.floor }
    , { key = "capacity", stored = \_ -> .capacity >> String.fromInt, typed = \_ _ -> number fields.capacity, take = .capacity >> toFloat >> Just >> Form.set fields.capacity }
    , { key = "features", stored = \l -> .features >> equipment l, typed = \l _ -> Form.get fields.features >> equipment l, take = .features >> Form.set fields.features }
    , { key = "policy", stored = \l -> .policy >> Copy.policy l, typed = \l _ -> Form.get fields.policy >> Maybe.map (Copy.policy l) >> Maybe.withDefault "", take = .policy >> Just >> Form.set fields.policy }
    , { key = "departments", stored = \_ -> .departments >> String.join ", ", typed = \_ _ -> chosenDepartments >> String.join ", ", take = .departments >> Form.set fields.departments }
    , { key = "maxMinutes", stored = \_ -> .maxMinutes >> String.fromInt, typed = \_ _ -> number fields.longest, take = .maxMinutes >> toFloat >> Just >> Form.set fields.longest }
    , { key = "minNoticeMinutes", stored = \_ -> .minNotice >> String.fromInt, typed = \_ _ -> number fields.notice, take = .minNotice >> toFloat >> Just >> Form.set fields.notice }
    ]


{-| In the order of the choices, whatever order they were chosen in.
-}
equipment : Locale -> List String -> String
equipment l chosen =
    List.filter (\key -> List.member key chosen) Copy.Rooms.features |> List.map (Copy.Rooms.feature l) |> String.join ", "


{-| Only a restricted room has departments: what was chosen before the policy changed is not sent.
-}
chosenDepartments : Form.State () -> List String
chosenDepartments state =
    if Form.get fields.policy state == Just "restricted" then
        Form.get fields.departments state

    else
        []



-- MODEL


type alias Model =
    { id : Maybe String
    , base : Remote Room
    , theirs : Maybe Room
    , conflict : ConflictResolver.State
    , form : Form.State ()
    , sites : Remote (List Site)
    , departments : Remote (List String)
    , keys : WriteKey.State
    }


type Msg
    = GotRoom (Result Failure Records.Detail)
    | GotSites (Result Failure (List Site))
    | GotDepartments (Result Failure (List String))
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Failure Room)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( String, Maybe String ))
    | Told
    | Retry


init : Model
init =
    { id = Nothing
    , base = Remote.NotAsked
    , theirs = Nothing
    , conflict = ConflictResolver.init "room-conflict"
    , form = Form.init form
    , sites = Remote.NotAsked
    , departments = Remote.NotAsked
    , keys = WriteKey.init "room-form"
    }


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


enter : Maybe String -> Model -> ( Model, Cmd Msg )
enter id model =
    ( { init | id = id, base = Remote.Loading, sites = Remote.refresh model.sites, departments = Remote.refresh model.departments, keys = model.keys }
    , Cmd.batch
        [ id |> Maybe.map (\room -> Records.detail room Nothing GotRoom) |> Maybe.withDefault Cmd.none
        , Records.sites GotSites
        , Api.People.options GotDepartments
        ]
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx
    in
    case msg of
        GotRoom result ->
            ( { model
                | base = Remote.settle model.base (Result.map .room result |> Result.mapError Api.toProblem)
                , form = result |> Result.map (\detail -> fill detail.room model.form) |> Result.withDefault model.form
              }
            , Cmd.none
            , []
            )

        GotSites result ->
            ( { model | sites = Remote.settle model.sites (Result.mapError Api.toProblem result) }, Cmd.none, [] )

        GotDepartments result ->
            ( { model | departments = Remote.settle model.departments (Result.mapError Api.toProblem result) }, Cmd.none, [] )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                site =
                    Form.get fields.site state
            in
            ( { model
                | form =
                    if site /= Form.get fields.site model.form && not (List.member (Form.get fields.floor state) (List.map Just (floorsOf site model))) then
                        -- The other site has no such floor.
                        Form.set fields.floor Nothing state

                    else
                        state
              }
            , Cmd.map FormMsg cmd
            , []
            )

        Save ->
            let
                attempt =
                    Form.submit l form model.form
            in
            case attempt.request of
                Just request ->
                    let
                        typed =
                            request.values

                        values =
                            { typed | departments = chosenDepartments model.form }

                        ( keys, cmd ) =
                            Write.send ctx.now
                                (Saved request.ticket)
                                (case Remote.toMaybe model.base of
                                    Just room ->
                                        Records.change room values

                                    Nothing ->
                                        Records.create values
                                )
                                model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )

                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Result.map (.name >> Copy.saved l) result |> Result.mapError refused) form model.form

                refused =
                    Hours.refused (Hours.stored Records.recordDecoder result /= Nothing) l

                next =
                    { model | form = state }
            in
            case result of
                Ok room ->
                    ( { next | form = Form.markClean state, keys = WriteKey.confirm model.keys }
                    , Cmd.map FormMsg cmd
                    , [ Notify Theme.Success (Copy.saved l room.name), Go (Links.roomPage room.id) ]
                    )

                Err failure ->
                    case ( failure.status, Decode.decodeString Records.recordDecoder failure.current ) of
                        ( 409, Ok stored ) ->
                            ( { next | theirs = Just stored, conflict = ConflictResolver.reset model.conflict }, Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "room-elsewhere" Told ], [] )

                        _ ->
                            ( next
                            , Cmd.map FormMsg cmd
                            , if failure.status == 401 then
                                [ SessionLost ]

                              else
                                []
                            )

        ConflictMsg inner ->
            ConflictResolver.update inner model.conflict |> (\( conflict, cmd ) -> ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, [] ))

        Merged chosen ->
            case model.theirs of
                Just stored ->
                    let
                        -- A value that is not the stored one is the typed one, and that is in the form already.
                        apply ( key, text ) state =
                            List.filter (\part -> part.key == key && Just (part.stored l stored) == text) parts
                                |> List.foldl (\part -> part.take stored) state
                    in
                    ( { model | form = List.foldl apply model.form chosen, base = Remote.Loaded stored, theirs = Nothing }, Cmd.map FormMsg (Form.focus fields.name), [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Told ->
            ( model, Cmd.none, [] )

        Retry ->
            enter model.id model |> (\( next, cmd ) -> ( next, cmd, [] ))


{-| The floors of a site that have rooms, the one above them, and the one the room is on.
-}
floorsOf : Maybe String -> Model -> List Int
floorsOf site model =
    let
        known =
            Remote.withDefault [] model.sites |> List.filter (\one -> Just one.id == site) |> List.concatMap .floors

        own =
            Remote.toMaybe model.base |> Maybe.map (\room -> ( Just room.siteId, room.floor ))
    in
    (((List.maximum known |> Maybe.withDefault 0) + 1) :: known)
        ++ (case own of
                Just ( ownSite, floor ) ->
                    if ownSite == site && not (List.member floor known) then
                        [ floor ]

                    else
                        []

                Nothing ->
                    []
           )
        |> List.sort



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    Status.ofRecord ctx { href = "#/rooms/list", label = Copy.back (Context.locale ctx) } model.base (\_ -> viewRecord ctx model)


viewRecord : Context -> Model -> Html Msg
viewRecord ctx model =
    let
        l =
            Context.locale ctx

        ( title, back ) =
            case ( model.id, Remote.toMaybe model.base ) of
                ( Just id, Just room ) ->
                    ( Copy.edit l ++ " " ++ room.name, { href = Links.roomPage id, label = room.name } )

                ( Just id, Nothing ) ->
                    ( Copy.edit l, { href = Links.roomPage id, label = Copy.back l } )

                ( Nothing, _ ) ->
                    ( Copy.newTitle l, { href = "#/rooms/list", label = Copy.back l } )
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view [ PageHeader.title title, PageHeader.backLink back ]
            :: (if model.id == Nothing then
                    [ viewForm ctx model ]

                else
                    RemoteView.view [ RemoteView.id "room-form-read", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                        model.base
                        (\_ -> [ viewForm ctx model ])
               )
        )


viewForm : Context -> Model -> Html Msg
viewForm ctx model =
    let
        l =
            Context.locale ctx

        v =
            Form.bind l FormMsg form model.form

        sites =
            Remote.withDefault [] model.sites
    in
    Layout.stack [ Layout.gap 4 ]
        [ case ( model.theirs, Remote.toMaybe model.base ) of
            ( Just theirs, base ) ->
                Layout.stack [ Layout.gap 3 ]
                    [ Alert.view [ Alert.tone Theme.Warning, Alert.id "room-elsewhere", Alert.settings ctx.settings ] (Copy.conflictHelp l)
                    , ConflictResolver.view ConflictMsg
                        [ ConflictResolver.onApply Merged, ConflictResolver.saving (Submission.status (Form.submission model.form) == FormLayout.Submitting), ConflictResolver.settings ctx.settings ]
                        { label = Copy.changedElsewhere l
                        , ids = Ids.string
                        , fields =
                            Remote.Loaded
                                (List.map
                                    (\part ->
                                        ConflictResolver.field part.key
                                            (Copy.Admin.field l part.key)
                                            { base = Maybe.map (part.stored l) base, yours = Just (part.typed l sites model.form), theirs = Just (part.stored l theirs) }
                                    )
                                    parts
                                )
                        }
                        model.conflict
                    ]

            ( Nothing, _ ) ->
                Html.text ""
        , if Remote.toMaybe model.sites == Just [] then
            NoSites.alert ctx

          else
            Html.text ""
        , Card.view []
            [ FormLayout.view [ FormLayout.id "room-form", FormLayout.onSubmit Save, FormLayout.settings ctx.settings ]
                [ Form.summary v
                , Form.textInput v fields.name []
                , FormLayout.grid 2
                    [ Form.select v fields.site (Remote.map (List.map (\site -> Select.option site.id site.name)) model.sites) [ Select.onRetry Retry ]
                    , Form.select v fields.floor (Remote.Loaded (List.map (\n -> Select.option n (Copy.Rooms.floorName l n)) (floorsOf (Form.get fields.site model.form) model))) [ Select.disabled (Form.get fields.site model.form == Nothing) ]
                    , Form.numberInput v fields.capacity []
                    , Form.multiSelect v fields.features (Remote.Loaded (List.map (\key -> Select.option key (Copy.Rooms.feature l key)) Copy.Rooms.features)) []
                    ]
                , Form.radio v fields.policy (List.map (\key -> Select.option key (Copy.policy l key)) Copy.policies) []
                , if Form.get fields.policy model.form == Just "restricted" then
                    Form.multiSelect v fields.departments (Remote.map (List.map (\name -> Select.option name name)) model.departments) [ MultiSelect.hint (Copy.departmentsHelp l), MultiSelect.onRetry Retry ]

                  else
                    Html.text ""
                , FormLayout.grid 2
                    [ Form.numberInput v fields.longest [ NumberInput.hint (Copy.longestHelp l) ]
                    , Form.numberInput v fields.notice [ NumberInput.hint (Copy.noticeHelp l) ]
                    ]
                , FormLayout.actions
                    [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
                    , Button.view [ Button.primary, Button.submit, Button.id "room-save", Button.disabled (model.theirs /= Nothing), Button.settings ctx.settings ] (Copy.save l)
                    ]
                ]
            ]
        ]
