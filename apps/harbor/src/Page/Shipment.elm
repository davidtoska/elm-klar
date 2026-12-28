module Page.Shipment exposing (Model, Msg(..), Out(..), init, isDirty, leave, load, update, view)

{-| Screen 19, Shipment (H19): one shipment of a delivery with its state, its pick lines (oldest
batch first, a held batch marked and not pickable), the quantity picked from each batch, and the
two warehouse steps of the page: Start picking, and Confirm picked quantity. What comes after them (send,
record the delivery or a failed one) are the server's own actions, with the day on the delivery board beside. A quantity below
what was ordered is a short pick: the page says so and offers to plan the rest as a new
delivery (a backorder) instead of refusing without a word.
-}

import Api
import Api.Records exposing (Action, Detail, Outcome)
import Command
import Context exposing (Context)
import Copy.Delivery as T
import Date.Text
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Customer
import Route
import Scan
import Wish exposing (Wish)


type alias PickLine =
    { batch : String
    , title : String
    , bin : String
    , codes : List String
    , toPick : Int
    , held : Bool
    }


type alias Model =
    { detail : Remote Detail
    , typed : Dict String String
    , scan : String
    , counting : Bool
    , scanNote : Maybe ( Theme.Tone, String )
    , reason : String
    , backorder : Bool
    , busy : Bool
    , problem : Maybe String
    , wish : Wish
    , filled : String
    , moved : Bool
    }


type Msg
    = Loaded (Result Remote.Problem Detail)
    | Typed String String
    | ScanInput String
    | ScanEnter
    | Reason String
    | Backorder Bool
    | Start
    | Pack
    | Replied (Result Remote.Problem Outcome)
    | NoOp


type Out
    = Stay
    | SignedOut Remote.Problem


init : Model
init =
    { detail = Remote.NotAsked, typed = Dict.empty, scan = "", counting = False, scanNote = Nothing, reason = "", backorder = False, busy = False, problem = Nothing, wish = Wish.first, filled = "", moved = False }


{-| Another page is entered. The wish goes on, so no command id is used twice.
-}
leave : Model -> Model
leave model =
    { init | wish = Wish.next model.wish }


{-| Something is counted or written and the pick is not confirmed, or a step is sent and not answered: the answer
is not heard on another page.
-}
isDirty : Model -> Bool
isDirty model =
    case Remote.toMaybe model.detail of
        Just detail ->
            not model.moved && (model.busy || detail.record.status == "picking" && (model.counting || model.reason /= "" || model.typed /= filledIn detail))

        Nothing ->
            False


{-| The quantities the page starts with: what is to be picked, or what was.
-}
filledIn : Detail -> Dict String String
filledIn detail =
    lines detail |> List.map (\l -> ( l.batch, String.fromInt (Dict.get l.batch (confirmed detail) |> Maybe.withDefault l.toPick) )) |> Dict.fromList


offers : String -> Detail -> Bool
offers id detail =
    List.any (\a -> a.id == id) detail.actions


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
        |> Maybe.andThen (D.decodeValue (D.list (lineDecoder (List.filterMap (\key -> Dict.get key detail.record.data |> Maybe.andThen (D.decodeValue D.string >> Result.toMaybe)) [ "sku", "ean" ]))) >> Result.toMaybe)
        |> Maybe.withDefault []


{-| A line answers to the number of its batch, which the page shows and the label carries, to the whole title and to the codes of the product.
-}
lineDecoder : List String -> Decoder PickLine
lineDecoder codes =
    D.map6 (\batch number title bin toPick held -> PickLine batch title bin (number :: title :: codes) toPick held)
        (D.field "batch" D.string)
        (D.oneOf [ D.field "batchNumber" D.string, D.field "batch" D.string ])
        (D.oneOf [ D.field "batchTitle" D.string, D.field "batch" D.string ])
        (D.oneOf [ D.field "bin" D.string, D.succeed "" ])
        (D.field "toPick" D.int)
        (D.oneOf [ D.field "held" D.bool, D.succeed False ])


{-| What was picked from each batch, once it is confirmed; a batch nothing was taken from has 0.
-}
confirmed : Detail -> Dict String Int
confirmed detail =
    let
        picks =
            Dict.get "picks" detail.record.data
                |> Maybe.andThen (D.decodeValue (D.list (D.map2 Tuple.pair (D.field "batch" D.string) (D.field "quantity" D.int))) >> Result.toMaybe)
                |> Maybe.withDefault []
    in
    if List.isEmpty picks then
        Dict.empty

    else
        List.foldl (\( batch, n ) -> Dict.insert batch n) (lines detail |> List.map (\l -> ( l.batch, 0 )) |> Dict.fromList) picks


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
                        filledIn detail

                    else
                        model.typed
                , counting = model.counting && not fresh
                , scanNote =
                    if fresh then
                        Nothing

                    else
                        model.scanNote
                , filled = detail.record.id ++ "/" ++ detail.record.status
                , busy = False
                , moved = False
              }
            , if model.moved then
                -- The button of the last step is gone; the focus goes to the next one.
                Klar.focus (nextFocus detail) NoOp

              else
                Cmd.none
            , Stay
            )

        Loaded (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, SignedOut failure )

            else
                ( { model | detail = Remote.settle model.detail (Err failure) }, Cmd.none, Stay )

        Typed batch text ->
            ( { model | typed = Dict.insert batch text model.typed, problem = Nothing }, Cmd.none, Stay )

        ScanInput text ->
            ( { model | scan = text }, Cmd.none, Stay )

        ScanEnter ->
            ( scanned ctx.locale model, Klar.focus "shipment-scan" NoOp, Stay )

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
                    if isShort model detail && String.trim model.reason == "" then
                        ( { model | problem = Just (T.whyShort ctx.locale) }, Klar.focus "shipment-reason" NoOp, Stay )

                    else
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
                    load scope detail.record.id { model | problem = Nothing, reason = "", backorder = False, moved = True, wish = Wish.next model.wish } |> (\( m, cmd ) -> ( m, cmd, Stay ))

                Nothing ->
                    ( { model | busy = False }, Cmd.none, Stay )

        Replied (Err failure) ->
            if Api.endsSession failure then
                ( { model | busy = False }, Cmd.none, SignedOut failure )

            else
                ( { model | busy = False, wish = Wish.settle (Err failure) model.wish, problem = Just (Api.message ctx.locale failure) }, Cmd.none, Stay )

        NoOp ->
            ( model, Cmd.none, Stay )


{-| Where the work goes on: the scan field while picking, then the first step that is left, else the board.
-}
nextFocus : Detail -> String
nextFocus detail =
    if detail.record.status == "picking" then
        "shipment-scan"

    else
        List.head (laterSteps detail) |> Maybe.map (\a -> "action-" ++ a.id) |> Maybe.withDefault "shipment-board"


laterSteps : Detail -> List Action
laterSteps detail =
    List.filter (\a -> List.member a.id [ "dispatch", "deliver", "retry-delivery", "fail-delivery", "return" ]) detail.actions


isShort : Model -> Detail -> Bool
isShort model detail =
    (picked model (lines detail) |> List.map Tuple.second |> List.sum) < quantityOf detail


{-| The first scan that fits starts the count from zero; the quantities stand as planned until then.
-}
scanned : Locale -> Model -> Model
scanned locale model =
    let
        rows =
            Remote.toMaybe model.detail |> Maybe.map lines |> Maybe.withDefault []

        before =
            if model.counting then
                picked model rows |> Dict.fromList

            else
                Dict.empty

        ( counted, outcome ) =
            Scan.pick model.scan rows before

        titleOf batch =
            List.filter (\row -> row.batch == batch) rows |> List.head |> Maybe.map .title |> Maybe.withDefault batch

        noted note =
            { model | scan = "", scanNote = Just note, problem = Nothing }
    in
    case outcome of
        Scan.Added batch ->
            noted ( Theme.Success, T.pickScanned locale (titleOf batch) (Dict.get batch counted |> Maybe.withDefault 0) )
                |> (\next -> { next | counting = True, typed = List.map (\row -> ( row.batch, String.fromInt (Dict.get row.batch counted |> Maybe.withDefault 0) )) rows |> Dict.fromList })

        Scan.OverQuantity batch ->
            noted ( Theme.Warning, T.pickFull locale (titleOf batch) )

        Scan.Unknown ->
            noted ( Theme.Danger, T.pickUnknown locale (String.trim model.scan) )


send : Context -> (String -> String) -> Model -> String -> List ( String, String ) -> ( Model, Cmd Msg, Out )
send ctx scope model action fields =
    case Remote.toMaybe model.detail of
        Just detail ->
            if model.busy then
                ( model, Cmd.none, Stay )

            else
                let
                    -- The next step of the shipment is another wish than the one before, on the revision that one made.
                    ( wish, press ) =
                        Wish.begin (detail.record.id ++ "/" ++ action) detail.record.revision model.wish

                    parts =
                        [ ( "action", E.string action )
                        , ( "revision", E.int press.revision )
                        , ( "fields", E.object (List.map (Tuple.mapSecond E.string) fields) )
                        ]
                in
                ( { model | busy = True, wish = wish, problem = Nothing }
                , Api.repeatable (ctx.keySeed ++ "-shipment-" ++ press.number) (scope ("shipments/" ++ detail.record.id ++ "/commands")) parts Api.Records.outcomeDecoder Replied
                , Stay
                )

        Nothing ->
            ( model, Cmd.none, Stay )


type alias Config msg =
    { toMsg : Msg -> msg
    , command : Command.Msg -> msg
    , refresh : msg
    , editor : Html msg
    , blocked : Bool
    }


view : Context -> Config msg -> Model -> Html msg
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
            :: config.editor
            :: RemoteView.view
                [ RemoteView.id "shipment-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ]
                model.detail
                (\detail ->
                    [ DescriptionList.view [ DescriptionList.settings ctx.settings ]
                        (DescriptionList.text (T.stateLabel locale) (T.column locale detail.record.status)
                            :: List.map (\f -> DescriptionList.text f.label (Date.Text.either ctx.settings f.value)) detail.facts
                        )
                    , content ctx config model detail
                    , Card.view [ Card.title (T.history locale), Card.id "shipment-history" ] [ Page.Customer.historyPanel ctx (T.history locale) detail.history ]
                    ]
                )
        )


content : Context -> Config msg -> Model -> Detail -> Html msg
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
    case ( detail.record.status, offers "start-pick" detail, offers "pack" detail ) of
        ( "planned", True, _ ) ->
            Layout.stack [ Layout.gap 3 ]
                [ Button.view [ Button.primary, Button.id "shipment-start", Button.loading model.busy, Button.onClick (config.toMsg Start), Button.settings ctx.settings ] (T.startPicking locale)
                , problemView ctx model
                ]

        ( "picking", _, True ) ->
            Layout.stack [ Layout.gap 3 ]
                [ Layout.stack [ Layout.maxWidth 480 ]
                    [ TextInput.view
                        [ TextInput.id "shipment-scan"
                        , TextInput.label (T.pickScan locale)
                        , TextInput.hint (T.pickScanHint locale)
                        , TextInput.value model.scan
                        , TextInput.onInput (ScanInput >> config.toMsg)
                        , TextInput.onEnter (config.toMsg ScanEnter)
                        , TextInput.verbatim
                        , TextInput.settings ctx.settings
                        ]
                    ]
                , case model.scanNote of
                    Just ( tone, text ) ->
                        Alert.view [ Alert.tone tone, Alert.polite, Alert.id "shipment-scan-result", Alert.settings ctx.settings ] text

                    Nothing ->
                        Html.text ""
                , pickTable ctx config model rows
                , TextArea.view
                    ((if sum < total then
                        [ TextArea.required, TextArea.label (T.evidence locale) ]

                      else
                        [ TextArea.label (T.evidenceOptional locale) ]
                     )
                        ++ [ TextArea.id "shipment-reason"
                           , TextArea.value model.reason
                           , TextArea.onInput (Reason >> config.toMsg)
                           , TextArea.settings ctx.settings
                           ]
                    )
                , if sum < total then
                    Layout.stack [ Layout.gap 2 ]
                        [ Alert.view [ Alert.tone Theme.Warning, Alert.id "shipment-short", Alert.settings ctx.settings ] (T.shortPick locale sum total)
                        , Checkbox.view [ Checkbox.id "shipment-backorder", Checkbox.label (T.backorder locale), Checkbox.checked model.backorder, Checkbox.onCheck (Backorder >> config.toMsg) ]
                        ]

                  else
                    Html.text ""
                , problemView ctx model
                , Button.view [ Button.primary, Button.id "shipment-pack", Button.loading model.busy, Button.onClick (config.toMsg Pack), Button.settings ctx.settings ] (T.confirmPicked locale)
                ]

        _ ->
            Layout.stack [ Layout.gap 4 ]
                [ if detail.record.status == "cancelled" then
                    Html.text ""

                  else
                    nextStep ctx config detail
                , if List.isEmpty rows then
                    Html.text ""

                  else
                    pickTable ctx config model rows
                ]


{-| What the packed delivery waits for, the steps this person may take, and its day on the board.
-}
nextStep : Context -> Config msg -> Detail -> Html msg
nextStep ctx config detail =
    let
        locale =
            ctx.locale

        day =
            Api.Records.stringData "due" detail.record

        step index action =
            Button.view
                [ if index == 0 then
                    Button.primary

                  else
                    Button.secondary
                , Button.id ("action-" ++ action.id)
                , Button.disabled config.blocked
                , Button.onClick (config.command (Command.OpenAction action))
                , Button.settings ctx.settings
                ]
                action.label
    in
    Card.view [ Card.title (T.nextStep locale), Card.id "shipment-next" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.paragraph (T.nextStepOf locale detail.record.status)
            , Layout.row [ Layout.gap 3, Layout.wrap ]
                (List.indexedMap step (laterSteps detail)
                    ++ [ Button.view [ Button.ghost, Button.icon Icon.calendar, Button.id "shipment-board", Button.href (Link.internal (Route.listHref ctx.user.actor.org "delivery-board" ("date=" ++ day))), Button.settings ctx.settings ] (T.openBoardDay locale (Date.Text.short locale day)) ]
                )
            ]
        ]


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
            Remote.toMaybe model.detail |> Maybe.map (\d -> d.record.status == "picking" && offers "pack" d) |> Maybe.withDefault False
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
