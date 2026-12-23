module Page.Shipment exposing (Model, Msg, Out(..), init, load, update, view)

{-| Screen 19, Shipment (H19): one shipment of a delivery with its state, its pick lines (oldest
batch first, a held batch marked and not pickable), the quantity picked from each batch, and the
two warehouse steps of the page: Start picking, and Confirm picked quantity. A quantity below
what was ordered is a short pick: the page says so and offers to plan the rest as a new
delivery (a backorder) instead of refusing without a word.
-}

import Api exposing (Failure)
import Api.Records exposing (Detail, Outcome)
import Context exposing (Context)
import Copy.Delivery as T
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.DescriptionList as DescriptionList
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route


type alias PickLine =
    { batch : String
    , title : String
    , bin : String
    , toPick : Int
    , held : Bool
    }


type alias Model =
    { detail : Remote Detail
    , typed : Dict String String
    , reason : String
    , backorder : Bool
    , busy : Bool
    , problem : Maybe String
    , sequence : Int
    , filled : String
    }


type Msg
    = Loaded (Result Failure Detail)
    | Typed String String
    | Reason String
    | Backorder Bool
    | Start
    | Pack
    | Replied (Result Failure Outcome)
    | NoOp


type Out
    = Stay
    | SignedOut Failure


init : Model
init =
    { detail = Remote.NotAsked, typed = Dict.empty, reason = "", backorder = False, busy = False, problem = Nothing, sequence = 0, filled = "" }


load : (String -> String) -> String -> Model -> ( Model, Cmd Msg )
load scope id model =
    ( { model | detail = Remote.refresh model.detail |> loading }
    , Api.get (scope ("shipments/" ++ id)) Api.Records.detailDecoder Loaded
    )


loading : Remote a -> Remote a
loading remote =
    if Remote.isNotAsked remote then
        Remote.Loading

    else
        remote


lines : Detail -> List PickLine
lines detail =
    Dict.get "pickLines" detail.record.data
        |> Maybe.andThen (D.decodeValue (D.list lineDecoder) >> Result.toMaybe)
        |> Maybe.withDefault []


lineDecoder : Decoder PickLine
lineDecoder =
    D.map5 PickLine
        (D.field "batch" D.string)
        (D.oneOf [ D.field "batchTitle" D.string, D.field "batch" D.string ])
        (D.oneOf [ D.field "bin" D.string, D.succeed "" ])
        (D.field "toPick" D.int)
        (D.oneOf [ D.field "held" D.bool, D.succeed False ])


quantityOf : Detail -> Int
quantityOf detail =
    Dict.get "quantity" detail.record.data |> Maybe.andThen (D.decodeValue D.int >> Result.toMaybe) |> Maybe.withDefault 0


picked : Model -> List PickLine -> List ( String, Int )
picked model rows =
    List.map (\l -> ( l.batch, Dict.get l.batch model.typed |> Maybe.andThen String.toInt |> Maybe.withDefault 0 )) rows


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx scope msg model =
    case msg of
        Loaded (Ok detail) ->
            let
                fresh =
                    model.filled /= detail.record.id ++ "/" ++ detail.record.status
            in
            ( { model
                | detail = Remote.Loaded detail
                , typed =
                    if fresh then
                        lines detail |> List.map (\l -> ( l.batch, String.fromInt l.toPick )) |> Dict.fromList

                    else
                        model.typed
                , filled = detail.record.id ++ "/" ++ detail.record.status
                , busy = False
              }
            , Cmd.none
            , Stay
            )

        Loaded (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, SignedOut failure )

            else
                ( { model | detail = Remote.settle model.detail (Err (Api.failureProblem failure)) }, Cmd.none, Stay )

        Typed batch text ->
            ( { model | typed = Dict.insert batch text model.typed, problem = Nothing }, Cmd.none, Stay )

        Reason text ->
            ( { model | reason = text, problem = Nothing }, Cmd.none, Stay )

        Backorder on ->
            ( { model | backorder = on, problem = Nothing }, Cmd.none, Stay )

        Start ->
            send ctx scope model "start-pick" []

        Pack ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        picks =
                            picked model (lines detail) |> List.filter (\( _, q ) -> q > 0)

                        encoded =
                            E.encode 0 (E.list (\( b, q ) -> E.object [ ( "batch", E.string b ), ( "quantity", E.int q ) ]) picks)
                    in
                    send ctx
                        scope
                        model
                        "pack"
                        (( "reason", model.reason )
                            :: ( "picks", encoded )
                            :: (if model.backorder then
                                    [ ( "short", "backorder" ) ]

                                else
                                    []
                               )
                        )

                Nothing ->
                    ( model, Cmd.none, Stay )

        Replied (Ok _) ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    load scope detail.record.id { model | busy = False, problem = Nothing, reason = "", backorder = False } |> (\( m, cmd ) -> ( m, cmd, Stay ))

                Nothing ->
                    ( { model | busy = False }, Cmd.none, Stay )

        Replied (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, SignedOut failure )

            else
                ( { model | busy = False, problem = Just failure.message }, Cmd.none, Stay )

        NoOp ->
            ( model, Cmd.none, Stay )


send : Context -> (String -> String) -> Model -> String -> List ( String, String ) -> ( Model, Cmd Msg, Out )
send ctx scope model action fields =
    case Remote.toMaybe model.detail of
        Just detail ->
            if model.busy then
                ( model, Cmd.none, Stay )

            else
                let
                    key =
                        ctx.keySeed ++ "-shipment-" ++ String.fromInt model.sequence

                    payload =
                        E.object
                            [ ( "id", E.string key )
                            , ( "action", E.string action )
                            , ( "revision", E.int detail.record.revision )
                            , ( "fields", E.object (List.map (\( k, v ) -> ( k, E.string v )) fields) )
                            ]
                in
                ( { model | busy = True, sequence = model.sequence + 1, problem = Nothing }
                , Api.command key (scope ("shipments/" ++ detail.record.id ++ "/commands")) payload Api.Records.outcomeDecoder Replied
                , Stay
                )

        Nothing ->
            ( model, Cmd.none, Stay )


view : Context -> { toMsg : Msg -> msg, refresh : msg } -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view
            [ PageHeader.title (Remote.toMaybe model.detail |> Maybe.map (.record >> .title) |> Maybe.withDefault (T.shipment locale))
            , PageHeader.subtitle (T.shipmentIntro locale)
            , PageHeader.backLink { href = Route.href (Route.forKind ctx.user.actor.org "shipments"), label = T.deliveries locale }
            ]
            :: RemoteView.view
                [ RemoteView.id "shipment-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ]
                model.detail
                (\detail ->
                    [ DescriptionList.view [ DescriptionList.settings ctx.settings ]
                        (DescriptionList.text (T.stateLabel locale) (T.column locale detail.record.status)
                            :: List.map (\f -> DescriptionList.text f.label f.value) detail.facts
                        )
                    , content ctx config model detail
                    ]
                )
        )


content : Context -> { a | toMsg : Msg -> msg } -> Model -> Detail -> Html msg
content ctx config model detail =
    let
        locale =
            ctx.locale

        rows =
            lines detail

        total =
            quantityOf detail

        sum =
            picked model rows |> List.map Tuple.second |> List.sum
    in
    case detail.record.status of
        "planned" ->
            Layout.stack [ Layout.gap 3 ]
                [ Button.view [ Button.primary, Button.id "shipment-start", Button.disabled model.busy, Button.onClick (config.toMsg Start), Button.settings ctx.settings ] (T.startPicking locale)
                , problemView ctx model
                ]

        "picking" ->
            Layout.stack [ Layout.gap 3 ]
                [ pickTable ctx config model rows
                , TextArea.view
                    [ TextArea.id "shipment-reason"
                    , TextArea.label (T.evidence locale)
                    , TextArea.value model.reason
                    , TextArea.onInput (Reason >> config.toMsg)
                    , TextArea.settings ctx.settings
                    ]
                , if sum < total then
                    Layout.stack [ Layout.gap 2 ]
                        [ Alert.view [ Alert.tone Theme.Warning, Alert.id "shipment-short", Alert.settings ctx.settings ] (T.shortPick locale sum total)
                        , Checkbox.view [ Checkbox.id "shipment-backorder", Checkbox.label (T.backorder locale), Checkbox.checked model.backorder, Checkbox.onCheck (Backorder >> config.toMsg) ]
                        ]

                  else
                    Html.text ""
                , problemView ctx model
                , Button.view [ Button.primary, Button.id "shipment-pack", Button.disabled (model.busy || String.trim model.reason == ""), Button.onClick (config.toMsg Pack), Button.settings ctx.settings ] (T.confirmPicked locale)
                ]

        _ ->
            if List.isEmpty rows then
                Html.text ""

            else
                pickTable ctx config model rows


problemView : Context -> Model -> Html msg
problemView ctx model =
    case model.problem of
        Just text ->
            Alert.view [ Alert.tone Theme.Danger, Alert.id "shipment-problem", Alert.settings ctx.settings ] text

        Nothing ->
            Html.text ""


pickTable : Context -> { a | toMsg : Msg -> msg } -> Model -> List PickLine -> Html msg
pickTable ctx config model rows =
    let
        locale =
            ctx.locale

        editable =
            Remote.toMaybe model.detail |> Maybe.map (\d -> d.record.status == "picking") |> Maybe.withDefault False
    in
    Table.view (\_ -> config.toMsg NoOp)
        [ Table.ariaLabel (T.pickListLabel locale)
        , Table.settings ctx.settings
        , Table.columns
            [ Table.text (Table.columnId "bin") (T.bin locale) .bin [ Table.width 100, Table.unsortable ]
            , Table.text (Table.columnId "batch") (T.batch locale) (\l -> l.title ++ heldMark locale l) [ Table.minWidth 200, Table.unsortable ]
            , Table.text (Table.columnId "toPick") (T.toPick locale) (.toPick >> String.fromInt) [ Table.alignRight, Table.width 90, Table.unsortable ]
            , Table.text (Table.columnId "picked")
                (T.picked locale)
                (\l -> Dict.get l.batch model.typed |> Maybe.withDefault "")
                [ Table.width 140
                , Table.unsortable
                , Table.cell
                    (\l ->
                        if editable && not l.held then
                            TextInput.view
                                [ TextInput.id ("pick-" ++ l.batch)
                                , TextInput.label (T.pickedFrom locale l.title)
                                , TextInput.labelHidden
                                , TextInput.value (Dict.get l.batch model.typed |> Maybe.withDefault "")
                                , TextInput.onInput (Typed l.batch >> config.toMsg)
                                , TextInput.settings ctx.settings
                                ]

                        else
                            Html.text (Dict.get l.batch model.typed |> Maybe.withDefault "")
                    )
                ]
            ]
        , Table.rowId Ids.string .batch
        , Table.rowLabel .title
        , Table.remote (Remote.Loaded rows)
        ]
        (Table.init "shipment-picks")


heldMark : Locale -> PickLine -> String
heldMark locale line =
    if line.held then
        " (" ++ T.onHold locale ++ ")"

    else
        ""
