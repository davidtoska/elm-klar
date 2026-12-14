module Page.OrderForm exposing (Mode(..), Model, Msg, failure, init, update, view)

{-| Create and edit an order: client rules, the server's per-field errors on the
fields (422), and a version conflict (409) resolved field by field.
-}

import Api exposing (Failure)
import Browser.Navigation as Nav
import Copy exposing (Key(..))
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date
import Klar.DateTimePicker as DateTimePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.TimePicker as TimePicker
import Klar.Validate as Validate
import Time
import Ui exposing (Ctx)


type Mode
    = Create
    | Edit Int


type alias Model =
    { mode : Mode
    , base : Remote Api.Order
    , form : Form.State ()
    , depots : Remote (List Api.Depot)
    , latest : Remote Api.Order
    , conflict : ConflictResolver.State
    , merged : Bool
    , attempt : Ui.Attempt
    }


type Msg
    = FormMsg Form.Msg
    | GotOrder (Result Failure Api.Order)
    | GotDepots (Result Failure (List Api.Depot))
    | Save
    | Saved Submission.Ticket (Result Failure Api.Order)
    | GotLatest (Result Failure Api.Order)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( ConflictField, Maybe String ))
    | RetryDepots
    | RetryOrder
    | RetryLatest



-- FORM


type alias Fields =
    { customer : Form.Field String
    , address : Form.Field String
    , city : Form.Field String
    , depot : Form.Field (Maybe Int)
    , windowStart : Form.Field (Maybe DateTimePicker.DateTime)
    , windowEnd : Form.Field (Maybe DateTimePicker.DateTime)
    , weight : Form.Field (Maybe Float)
    , priority : Form.Field (Maybe String)
    }


type alias Values =
    { customer : String
    , address : String
    , city : String
    , depot : Int
    , windowStart : DateTimePicker.DateTime
    , windowEnd : DateTimePicker.DateTime
    , weight : Float
    , priority : String
    }


priorities : List String
priorities =
    [ "low", "normal", "high", "urgent" ]


{-| The labels belong to the declaration, so the declaration is a function of the
language. The handles do not depend on it.
-}
form : Locale -> Form.Form () Fields Values
form locale =
    let
        label key =
            Copy.text locale key
    in
    Spec.define "order" Fields Values
        |> Spec.with (Spec.text (label Customer) |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "customer")
        |> Spec.with (Spec.text (label Address) |> Spec.required |> Spec.serverKey "address")
        |> Spec.with (Spec.text (label City) |> Spec.required |> Spec.serverKey "city")
        |> Spec.with (Spec.choice Ids.int (label Depot) |> Spec.required |> Spec.serverKey "depotId")
        |> Spec.with (Spec.dateTime (label WindowStart) |> Spec.required |> Spec.serverKey "windowStart")
        |> Spec.with (Spec.dateTime (label WindowEnd) |> Spec.required |> Spec.serverKey "windowEnd")
        |> Spec.with (Spec.number (label Weight) |> Spec.range 1 20000 |> Spec.whole |> Spec.required |> Spec.serverKey "weightKg")
        |> Spec.with (Spec.choice Ids.string (label Priority) |> Spec.required |> Spec.serverKey "priority")
        |> Spec.checkFields windowCheck
        |> Spec.build


fields : Fields
fields =
    Form.fields (form Locale.en)


windowCheck : Locale -> Fields -> Form.State () -> List (Form.Problem ())
windowCheck locale handles state =
    case ( Form.get handles.windowStart state, Form.get handles.windowEnd state ) of
        ( Just start, Just end ) ->
            let
                length =
                    minutes end - minutes start
            in
            if length <= 0 then
                [ Form.problem handles.windowEnd (Copy.text locale WindowEndsBefore) ]

            else if length > 720 then
                [ Form.problem handles.windowEnd (Copy.text locale WindowTooLong) ]

            else
                []

        _ ->
            []


minutes : DateTimePicker.DateTime -> Int
minutes moment =
    Date.toEpochDay moment.date * 1440 + TimePicker.toMinutes moment.time


initialState : Form.State ()
initialState =
    Form.init (form Locale.en)
        |> Form.set fields.priority (Just "normal")
        |> Form.markClean


orderState : Time.Zone -> Api.Order -> Form.State ()
orderState zone order =
    Form.init (form Locale.en)
        |> Form.set fields.customer order.customer
        |> Form.set fields.address order.address
        |> Form.set fields.city order.city
        |> Form.set fields.depot (Just order.depotId)
        |> Form.set fields.windowStart (toMoment zone order.windowStart)
        |> Form.set fields.windowEnd (toMoment zone order.windowEnd)
        |> Form.set fields.weight (Just (toFloat order.weightKg))
        |> Form.set fields.priority (Just order.priority)
        |> Form.markClean


toMoment : Time.Zone -> String -> Maybe DateTimePicker.DateTime
toMoment zone iso =
    Date.posixFromIso iso |> Maybe.map (DateTimePicker.fromPosix zone)


fromMoment : Time.Zone -> DateTimePicker.DateTime -> String
fromMoment zone moment =
    DateTimePicker.toPosix zone moment |> Date.posixToIso


encode : Time.Zone -> Maybe Int -> Values -> E.Value
encode zone version values =
    E.object
        ([ ( "customer", E.string values.customer )
         , ( "address", E.string values.address )
         , ( "city", E.string values.city )
         , ( "depotId", E.int values.depot )
         , ( "windowStart", E.string (fromMoment zone values.windowStart) )
         , ( "windowEnd", E.string (fromMoment zone values.windowEnd) )
         , ( "weightKg", E.int (round values.weight) )
         , ( "priority", E.string values.priority )
         ]
            ++ (version |> Maybe.map (\v -> [ ( "version", E.int v ) ]) |> Maybe.withDefault [])
        )



-- CONFLICT


type ConflictField
    = CustomerField
    | AddressField
    | CityField
    | DepotField
    | StartField
    | EndField
    | WeightField
    | PriorityField


conflictKeys : Ids.Ids ConflictField
conflictKeys =
    Ids.list conflictKey [ CustomerField, AddressField, CityField, DepotField, StartField, EndField, WeightField, PriorityField ]


conflictKey : ConflictField -> String
conflictKey field =
    case field of
        CustomerField ->
            "customer"

        AddressField ->
            "address"

        CityField ->
            "city"

        DepotField ->
            "depot"

        StartField ->
            "window-start"

        EndField ->
            "window-end"

        WeightField ->
            "weight"

        PriorityField ->
            "priority"


{-| The editable facts of an order as text, for the three-way comparison.
-}
type alias Snapshot =
    { customer : String
    , address : String
    , city : String
    , depot : Maybe String
    , start : Maybe String
    , end : Maybe String
    , weight : Maybe String
    , priority : Maybe String
    }


fromOrder : Api.Order -> Snapshot
fromOrder order =
    { customer = order.customer
    , address = order.address
    , city = order.city
    , depot = Just order.depotName
    , start = Just order.windowStart
    , end = Just order.windowEnd
    , weight = Just (String.fromInt order.weightKg)
    , priority = Just order.priority
    }


fromForm : Time.Zone -> List Api.Depot -> Form.State () -> Snapshot
fromForm zone depots state =
    { customer = Form.get fields.customer state
    , address = Form.get fields.address state
    , city = Form.get fields.city state
    , depot =
        Form.get fields.depot state
            |> Maybe.andThen (\id -> List.filter (\d -> d.id == id) depots |> List.head)
            |> Maybe.map .name
    , start = Form.get fields.windowStart state |> Maybe.map (fromMoment zone)
    , end = Form.get fields.windowEnd state |> Maybe.map (fromMoment zone)
    , weight = Form.get fields.weight state |> Maybe.map (round >> String.fromInt)
    , priority = Form.get fields.priority state
    }


conflictFields : Locale -> Snapshot -> Snapshot -> Snapshot -> List (ConflictResolver.Field ConflictField)
conflictFields locale base yours theirs =
    let
        pick ( id, key, read ) =
            if read theirs /= read base && read yours /= read theirs then
                Just (ConflictResolver.field id (Copy.text locale key) { base = read base, yours = read yours, theirs = read theirs })

            else
                Nothing
    in
    List.filterMap pick
        [ ( CustomerField, Customer, .customer >> Just )
        , ( AddressField, Address, .address >> Just )
        , ( CityField, City, .city >> Just )
        , ( DepotField, Depot, .depot )
        , ( StartField, WindowStart, .start )
        , ( EndField, WindowEnd, .end )
        , ( WeightField, Weight, .weight )
        , ( PriorityField, Priority, .priority )
        ]


applyChoice : Time.Zone -> List Api.Depot -> ( ConflictField, Maybe String ) -> Form.State () -> Form.State ()
applyChoice zone depots ( field, value ) state =
    case field of
        CustomerField ->
            Form.set fields.customer (Maybe.withDefault "" value) state

        AddressField ->
            Form.set fields.address (Maybe.withDefault "" value) state

        CityField ->
            Form.set fields.city (Maybe.withDefault "" value) state

        DepotField ->
            Form.set fields.depot
                (value |> Maybe.andThen (\name -> List.filter (\d -> d.name == name) depots |> List.head) |> Maybe.map .id)
                state

        StartField ->
            Form.set fields.windowStart (value |> Maybe.andThen (toMoment zone)) state

        EndField ->
            Form.set fields.windowEnd (value |> Maybe.andThen (toMoment zone)) state

        WeightField ->
            Form.set fields.weight (value |> Maybe.andThen String.toFloat) state

        PriorityField ->
            Form.set fields.priority value state



-- INIT AND UPDATE


init : Ctx -> Mode -> ( Model, Cmd Msg )
init _ mode =
    ( { mode = mode
      , base = Remote.NotAsked
      , form = initialState
      , depots = Remote.Loading
      , latest = Remote.NotAsked
      , conflict = ConflictResolver.init "order-conflict"
      , merged = False
      , attempt = Nothing
      }
        |> (\model ->
                case mode of
                    Create ->
                        model

                    Edit _ ->
                        { model | base = Remote.Loading }
           )
    , Cmd.batch
        [ loadDepots
        , case mode of
            Create ->
                Cmd.none

            Edit id ->
                loadOrder id
        ]
    )


loadDepots : Cmd Msg
loadDepots =
    Api.get "/api/depots" Api.depotsDecoder GotDepots


loadOrder : Int -> Cmd Msg
loadOrder id =
    Api.get ("/api/orders/" ++ String.fromInt id) Api.orderDecoder GotOrder


submitting : Model -> Bool
submitting model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


update : Ctx -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    let
        locale =
            Settings.locale ctx.settings

        zone =
            Settings.zone ctx.settings

        depotList =
            Remote.toMaybe model.depots |> Maybe.withDefault []
    in
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update (form locale) inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd )

        GotDepots result ->
            ( { model | depots = Remote.settle model.depots (Result.mapError Api.failureProblem result) }, Cmd.none )

        RetryDepots ->
            ( { model | depots = Remote.refresh model.depots }, loadDepots )

        GotOrder result ->
            let
                base =
                    Remote.settle model.base (Result.mapError Api.failureProblem result)
            in
            case result of
                Ok order ->
                    ( { model | base = base, form = orderState zone order }, Cmd.none )

                Err _ ->
                    ( { model | base = base }, Cmd.none )

        RetryOrder ->
            case model.mode of
                Edit id ->
                    ( { model | base = Remote.refresh model.base }, loadOrder id )

                Create ->
                    ( model, Cmd.none )

        Save ->
            if submitting model then
                ( model, Cmd.none )

            else
                let
                    attempt =
                        Form.submit locale (form locale) model.form

                    next =
                        { model | form = attempt.state, merged = False }
                in
                case attempt.request of
                    Nothing ->
                        ( next, Cmd.map FormMsg attempt.cmd )

                    Just request ->
                        let
                            body =
                                encode zone (Remote.toMaybe model.base |> Maybe.map .version) request.values

                            ( key, remembered ) =
                                Ui.attemptKey ctx model.attempt (E.encode 0 body)

                            ( method, path ) =
                                case model.mode of
                                    Create ->
                                        ( "POST", "/api/orders" )

                                    Edit id ->
                                        ( "PUT", "/api/orders/" ++ String.fromInt id )
                        in
                        ( { next | attempt = remembered }
                        , Cmd.batch
                            [ Cmd.map FormMsg attempt.cmd
                            , Api.send method path (Just key) (Just body) Api.orderDecoder (Saved request.ticket)
                            ]
                        )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> Copy.text locale SavedOk) |> Result.mapError Api.submissionError)
                        (form locale)
                        model.form

                answered =
                    Ui.attemptAnswered (Result.toMaybe (swap result)) model.attempt
            in
            case result of
                Ok order ->
                    ( { model | form = Form.markClean state, base = Remote.Loaded order, attempt = Nothing }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Nav.pushUrl ctx.navKey ("/orders/" ++ String.fromInt order.id) ]
                    )

                Err f ->
                    if f.status == 409 && f.code == "conflict" then
                        ( { model | form = state, attempt = answered, latest = Remote.refresh model.latest }
                        , Cmd.batch [ Cmd.map FormMsg cmd, loadLatest model ]
                        )

                    else
                        ( { model | form = state, attempt = answered }, Cmd.map FormMsg cmd )

        GotLatest result ->
            case result of
                Ok theirs ->
                    let
                        base =
                            Remote.toMaybe model.base |> Maybe.map fromOrder

                        fieldsInConflict =
                            base
                                |> Maybe.map (\b -> conflictFields locale b (fromForm zone depotList model.form) (fromOrder theirs))
                                |> Maybe.withDefault []
                    in
                    if List.isEmpty fieldsInConflict then
                        -- nothing of theirs clashes with what the user changed: take their version and ask for a new save
                        ( { model | base = Remote.Loaded theirs, latest = Remote.NotAsked, merged = True }, Cmd.none )

                    else
                        ( { model | latest = Remote.settle model.latest (Ok theirs) }, Cmd.none )

                Err f ->
                    ( { model | latest = Remote.settle model.latest (Err (Api.failureProblem f)) }, Cmd.none )

        RetryLatest ->
            ( { model | latest = Remote.refresh model.latest }, loadLatest model )

        ConflictMsg inner ->
            let
                ( conflict, cmd ) =
                    ConflictResolver.update inner model.conflict
            in
            ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd )

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model
                        | form = List.foldl (applyChoice zone depotList) model.form choices
                        , base = Remote.Loaded theirs
                        , latest = Remote.NotAsked
                        , conflict = ConflictResolver.reset model.conflict
                        , merged = True
                      }
                    , Cmd.none
                    )

                Nothing ->
                    ( model, Cmd.none )


swap : Result a b -> Result b a
swap result =
    case result of
        Ok a ->
            Err a

        Err b ->
            Ok b


loadLatest : Model -> Cmd Msg
loadLatest model =
    case model.mode of
        Edit id ->
            Api.get ("/api/orders/" ++ String.fromInt id) Api.orderDecoder GotLatest

        Create ->
            Cmd.none


{-| The failure of a reply, so that Main can end the session on a 401.
-}
failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotOrder (Err f) ->
            Just f

        GotDepots (Err f) ->
            Just f

        Saved _ (Err f) ->
            Just f

        GotLatest (Err f) ->
            Just f

        _ ->
            Nothing



-- VIEW


view : Ctx -> Model -> Html Msg
view ctx model =
    let
        s =
            ctx.settings

        t =
            Ui.t s

        title =
            case model.mode of
                Create ->
                    t NewOrder

                Edit _ ->
                    Remote.toMaybe model.base |> Maybe.map (\o -> t EditOrder ++ " " ++ o.number) |> Maybe.withDefault (t EditOrder)

        back =
            case model.mode of
                Create ->
                    "/orders"

                Edit id ->
                    "/orders/" ++ String.fromInt id
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title title, PageHeader.backLink { href = back, label = t Cancel } ]
        , Layout.stack [ Layout.gap 4 ]
            (case model.mode of
                Create ->
                    [ formView ctx model back ]

                Edit _ ->
                    RemoteView.view [ RemoteView.id "order-edit", RemoteView.onRetry RetryOrder, RemoteView.settings s ]
                        model.base
                        (\order ->
                            if order.status == "new" || order.status == "planned" then
                                [ formView ctx model back ]

                            else
                                [ Alert.view [ Alert.tone Theme.Warning, Alert.settings s ] (t OrderLocked) ]
                        )
            )
        ]


formView : Ctx -> Model -> String -> Html Msg
formView ctx model back =
    let
        s =
            ctx.settings

        locale =
            Settings.locale s

        t =
            Ui.t s

        bound =
            Form.bind locale FormMsg (form locale) model.form

        busy =
            submitting model

        depotOptions =
            Remote.map (List.map (\d -> Select.option d.id (d.name ++ " · " ++ d.city))) model.depots

        priorityOptions =
            List.map (\p -> Select.option p (Copy.priority locale p)) priorities

        conflictView =
            case model.latest of
                Remote.NotAsked ->
                    Html.text ""

                _ ->
                    let
                        zone =
                            Settings.zone s

                        depotList =
                            Remote.toMaybe model.depots |> Maybe.withDefault []

                        base =
                            Remote.toMaybe model.base |> Maybe.map fromOrder |> Maybe.withDefault (fromOrder emptyOrder)
                    in
                    Layout.stack [ Layout.gap 3 ]
                        [ Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.title (t ConflictTitle), Alert.settings s ] (t ConflictBody)
                        , ConflictResolver.view ConflictMsg
                            [ ConflictResolver.onApply Merged, ConflictResolver.onRetry RetryLatest, ConflictResolver.settings s ]
                            { label = t ConflictTitle
                            , ids = conflictKeys
                            , fields = Remote.map (\theirs -> conflictFields locale base (fromForm zone depotList model.form) (fromOrder theirs)) model.latest
                            }
                            model.conflict
                        ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ conflictView
        , if model.merged then
            Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings s ] (t MergedNotice)

          else
            Html.text ""
        , FormLayout.view [ FormLayout.id "order-form", FormLayout.settings s, FormLayout.onSubmit Save, FormLayout.saving busy ]
            [ Form.summary bound
            , FormLayout.section (t Delivery)
                ""
                [ FormLayout.grid 2
                    [ Form.textInput bound fields.customer [ TextInput.settings s ]
                    , Form.select bound fields.depot depotOptions [ Select.settings s, Select.onRetry RetryDepots ]
                    , Form.textInput bound fields.address [ TextInput.settings s ]
                    , Form.textInput bound fields.city [ TextInput.settings s ]
                    ]
                ]
            , FormLayout.section (t WindowSection)
                (t WindowHint)
                [ FormLayout.grid 2
                    [ Form.dateTimePicker bound fields.windowStart [ DateTimePicker.settings s ]
                    , Form.dateTimePicker bound fields.windowEnd [ DateTimePicker.settings s ]
                    , Form.numberInput bound fields.weight [ NumberInput.settings s, NumberInput.suffixText "kg" ]
                    , Form.select bound fields.priority (Remote.Loaded priorityOptions) [ Select.settings s ]
                    ]
                ]
            , FormLayout.unsavedFlag [ FormLayout.settings s ] (Form.isDirty model.form)
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings s ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.href (Link.internal back), Button.settings s ] (t Cancel)
                , Button.view [ Button.primary, Button.submit, Button.loading busy, Button.settings s ]
                    (case model.mode of
                        Create ->
                            t CreateOrder

                        Edit _ ->
                            t SaveChanges
                    )
                ]
            ]
        ]


emptyOrder : Api.Order
emptyOrder =
    { id = 0
    , number = ""
    , customer = ""
    , address = ""
    , city = ""
    , depotId = 0
    , depotName = ""
    , status = "new"
    , windowStart = ""
    , windowEnd = ""
    , weightKg = 0
    , priority = "normal"
    , version = 0
    , createdAt = ""
    , updatedAt = ""
    , routeId = Nothing
    , routeCode = Nothing
    , stopId = Nothing
    }
