module Page.Admissions exposing (Model, Msg, enter, init, overlays, update, view)

{-| Screens 34 and 35, admissions (S28, S29): one intake year and one year level, as a board of stages or
as a ranking. The address holds the year and the level, so both views and a shared link show the same.
A move is applied at once and saved behind the person's back; the card goes back when the server
refuses. A stage that needs more fields opens the application's drawer instead.
-}

import Api
import Api.Admissions as Data exposing (Application, Board, Intakes)
import Context exposing (Context)
import Dict
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Kanban as Kanban
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Page.AdmissionsBoard as BoardView
import Page.AdmissionsDetail as Detail
import Page.AdmissionsPlaces as Places
import Page.AdmissionsRanking as Ranking
import Page.AdmissionsSpec as Spec
import Plural
import Route exposing (Route)
import RouteTitle
import Ui exposing (Effect(..))


type alias Model =
    { ranking : Bool
    , asked : Maybe ( Maybe Int, Maybe Int )
    , intakes : Remote Intakes
    , board : Remote Board
    , year : Select.State Int
    , level : Select.State Int
    , kanban : Kanban.State
    , before : Maybe Board
    , pending : Maybe (Kanban.Move Int String)
    , save : Remote ()
    , round : Int
    , problem : Maybe Kanban.Problem
    , table : Table.State Int
    , offer : ConfirmDialog.State
    , note : String
    , detail : Detail.Model
    , moved : Maybe Int
    , places : Places.Model
    , keys : KlarApi.Keys
    }


type Msg
    = GotIntakes (Result Remote.Problem Intakes)
    | GotBoard Int (Result Remote.Problem Board)
    | Reload
    | YearMsg (Select.Msg Int)
    | LevelMsg (Select.Msg Int)
    | Show Bool
    | KanbanMsg Kanban.Msg
    | SavedMove Int (KlarApi.Reply Data.Detail)
    | RetryMove
    | TableMsg Table.Msg
    | OpenCard Int
    | DetailMsg Detail.Msg
    | OpenPlaces
    | PlacesMsg Places.Msg
    | AskOffer
    | OfferMsg ConfirmDialog.Msg
    | SetNote String
    | CancelOffer
    | ConfirmOffer
    | Offered (KlarApi.Reply Int)


boardWith : List String -> Kanban.State
boardWith collapsed =
    Kanban.init "admissions-board" |> Kanban.setCollapsedIds Ids.string collapsed


{-| The board from the start when the drawer that a move opened has closed, or its live region would still say
"move requested to Offered" of a card that stayed where it was.
-}
settledBoard : Kanban.State -> Kanban.State
settledBoard kanban =
    boardWith (Kanban.collapsedIds Ids.string kanban)


init : String -> Model
init nonce =
    { ranking = False
    , asked = Nothing
    , intakes = Remote.Loading
    , board = Remote.Loading
    , year = Select.init "admissions-year"
    , level = Select.init "admissions-level"
    , kanban = boardWith [ "declined", "withdrawn" ]
    , before = Nothing
    , pending = Nothing
    , save = Remote.NotAsked
    , round = 0
    , problem = Nothing
    , table = Table.init "admissions-ranking" |> Table.setSort [ ( Table.columnId "score", Table.Descending ) ]
    , offer = ConfirmDialog.init "offer-dialog"
    , note = ""
    , detail = Detail.init nonce
    , moved = Nothing
    , places = Places.init nonce
    , keys = KlarApi.keys nonce
    }


{-| Called with every address of the two routes; a view switch keeps the board that is already read.
-}
enter : Context -> Bool -> String -> Model -> ( Model, Cmd Msg )
enter context ranking query model =
    let
        wanted =
            fromQuery query

        shown =
            { model | ranking = ranking }
    in
    if model.asked == Just wanted then
        ( shown, Cmd.none )

    else
        ( { shown | asked = Just wanted, board = Remote.refresh model.board }
        , Cmd.batch
            [ loadBoard context model.round wanted
            , if model.asked == Nothing then
                loadIntakes context

              else
                Cmd.none
            ]
        )


fromQuery : String -> ( Maybe Int, Maybe Int )
fromQuery query =
    let
        pairs =
            query
                |> String.split "&"
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                String.toInt value |> Maybe.map (Tuple.pair name)

                            _ ->
                                Nothing
                    )
                |> Dict.fromList
    in
    ( Dict.get "intake" pairs, Dict.get "yearLevel" pairs )


route : Bool -> Route
route ranking =
    if ranking then
        Route.AdmissionsRanking

    else
        Route.Admissions


address : Bool -> ( Maybe Int, Maybe Int ) -> String
address ranking ( year, level ) =
    let
        part name value =
            value |> Maybe.map (\n -> name ++ "=" ++ String.fromInt n)
    in
    Route.href (route ranking)
        ++ (case List.filterMap identity [ part "intake" year, part "yearLevel" level ] of
                [] ->
                    ""

                parts ->
                    "?" ++ String.join "&" parts
           )


loadIntakes : Context -> Cmd Msg
loadIntakes context =
    Ui.get context.settings "/api/intakes" Data.intakesDecoder GotIntakes


loadBoard : Context -> Int -> ( Maybe Int, Maybe Int ) -> Cmd Msg
loadBoard context round ( year, level ) =
    let
        part name value =
            value |> Maybe.map (\n -> name ++ "=" ++ String.fromInt n)
    in
    Ui.get context.settings
        ("/api/applications?" ++ String.join "&" (List.filterMap identity [ part "intake" year, part "yearLevel" level ]))
        Data.boardDecoder
        (GotBoard round)


asked : Model -> ( Maybe Int, Maybe Int )
asked model =
    Maybe.withDefault ( Nothing, Nothing ) model.asked


{-| Read the board again after a write; a kept move no longer fits it.
-}
reload : Context -> Model -> ( Model, Cmd Msg )
reload context model =
    ( { model | board = Remote.refresh model.board, pending = Nothing, before = Nothing, save = Remote.NotAsked, round = model.round + 1 }
    , loadBoard context (model.round + 1) (asked model)
    )


choose : Context -> ( Maybe Int, Maybe Int ) -> Model -> Cmd Msg -> ( Model, Cmd Msg, Effect )
choose context wanted model cmd =
    let
        ( next, load ) =
            reload context { model | asked = Just wanted, table = Table.clearSelection model.table, problem = Nothing }
    in
    ( next, Cmd.batch [ cmd, load ], ReplaceUrl (address model.ranking wanted) )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotIntakes result ->
            let
                ( intakes, effect ) =
                    Ui.settle model.intakes result
            in
            ( { model | intakes = intakes }, Cmd.none, effect )

        GotBoard round result ->
            -- an answer asked for before the last move or choice is older than what is shown
            if round /= model.round then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( board, effect ) =
                        Ui.settle model.board result

                    shown =
                        Remote.toMaybe board
                in
                ( { model
                    | board = board
                    , year = shown |> Maybe.map (\b -> Select.setValue (Just b.intakeYearId) model.year) |> Maybe.withDefault model.year
                    , level = shown |> Maybe.map (\b -> Select.setValue (Just b.yearLevel) model.level) |> Maybe.withDefault model.level
                    , moved = Nothing
                  }
                , model.moved |> Maybe.map (\id -> Cmd.map KanbanMsg (Kanban.focusCard Ids.int id model.kanban)) |> Maybe.withDefault Cmd.none
                , effect
                )

        Reload ->
            let
                ( next, cmd ) =
                    reload context { model | intakes = Remote.refresh model.intakes }
            in
            ( next, Cmd.batch [ cmd, loadIntakes context ], NoEffect )

        YearMsg inner ->
            let
                ( year, cmd ) =
                    Select.update inner model.year

                next =
                    { model | year = year }
            in
            if Select.value year /= Select.value model.year then
                choose context ( Select.value year, Nothing ) next (Cmd.map YearMsg cmd)

            else
                ( next, Cmd.map YearMsg cmd, NoEffect )

        LevelMsg inner ->
            let
                ( level, cmd ) =
                    Select.update inner model.level

                next =
                    { model | level = level }
            in
            if Select.value level /= Select.value model.level then
                choose context ( Select.value model.year, Select.value level ) next (Cmd.map LevelMsg cmd)

            else
                ( next, Cmd.map LevelMsg cmd, NoEffect )

        Show ranking ->
            ( model, Cmd.none, GoTo (address ranking (asked model)) )

        KanbanMsg inner ->
            let
                ( kanban, cmd ) =
                    Kanban.update inner model.kanban

                next =
                    { model | kanban = kanban }

                boardCmd =
                    Cmd.map KanbanMsg cmd
            in
            case ( Kanban.move Ids.int Ids.string model.kanban kanban, Remote.toMaybe model.board ) of
                ( Just change, Just board ) ->
                    case BoardView.needsMore change board of
                        Just application ->
                            let
                                ( detail, detailCmd ) =
                                    Detail.open context "" application (Just { stage = Kanban.target change, position = Kanban.position change }) model.detail
                            in
                            ( { next | detail = detail, problem = Nothing }, Cmd.batch [ boardCmd, Cmd.map DetailMsg detailCmd ], NoEffect )

                        Nothing ->
                            let
                                ( sent, sendCmd ) =
                                    send context change { next | save = Remote.Loading }
                            in
                            ( sent, Cmd.batch [ boardCmd, sendCmd ], NoEffect )

                _ ->
                    ( next, boardCmd, NoEffect )

        RetryMove ->
            case model.pending of
                Just change ->
                    let
                        ( sent, cmd ) =
                            send context change { model | save = Remote.refresh model.save }
                    in
                    ( sent, cmd, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        SavedMove round reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            if round /= model.round then
                ( { model | keys = keys }, Cmd.none, NoEffect )

            else
                let
                    ( save, effect ) =
                        Ui.settle model.save (Result.map (\_ -> ()) result)

                    settled =
                        { model | save = save, keys = keys }
                in
                case result of
                    Ok detail ->
                        ( { settled | board = Remote.map (replace detail.application) model.board }, Cmd.none, effect )

                    Err failure ->
                        let
                            back =
                                { settled | board = model.before |> Maybe.map (\b -> Remote.map (\_ -> b) model.board) |> Maybe.withDefault model.board }

                            focus =
                                model.pending |> Maybe.map (\change -> Cmd.map KanbanMsg (Kanban.focusCard Ids.int (Kanban.cardId change) model.kanban)) |> Maybe.withDefault Cmd.none
                        in
                        if KlarApi.code failure == "conflict" then
                            -- the card is older than the server's: read the board, the message stays on the page
                            ( { back | board = Remote.refresh back.board }, Cmd.batch [ focus, loadBoard context model.round (asked model) ], effect )

                        else
                            ( back, focus, effect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        OpenCard id ->
            case Remote.toMaybe model.board |> Maybe.andThen (\b -> List.concatMap .cards b.stages |> List.filter (\a -> a.id == id) |> List.head) of
                Just application ->
                    let
                        ( detail, cmd ) =
                            Detail.open context "" application Nothing model.detail
                    in
                    ( { model | detail = detail }, Cmd.map DetailMsg cmd, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        DetailMsg inner ->
            let
                ( detail, cmd, ( effect, changed ) ) =
                    Detail.update context inner model.detail
            in
            andReload context
                changed
                ( { model
                    | detail = detail
                    , kanban =
                        if Detail.asksForMove model.detail && not (Detail.asksForMove detail) then
                            settledBoard model.kanban

                        else
                            model.kanban
                    , moved =
                        -- a move made in the drawer: the focus follows the card to its new stage
                        if model.detail.target /= Nothing && detail.target == Nothing && not model.ranking then
                            Just detail.id

                        else
                            model.moved
                  }
                , Cmd.map DetailMsg cmd
                , effect
                )

        OpenPlaces ->
            case Remote.toMaybe model.board of
                Just board ->
                    let
                        ( places, cmd ) =
                            Places.open board model.places
                    in
                    ( { model | places = places }, Cmd.map PlacesMsg cmd, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        PlacesMsg inner ->
            let
                ( places, cmd, ( effect, changed ) ) =
                    Places.update context inner model.places
            in
            andReload context changed ( { model | places = places }, Cmd.map PlacesMsg cmd, effect )

        AskOffer ->
            let
                ( offer, cmd ) =
                    ConfirmDialog.open "ranking-offer" model.offer
            in
            ( { model | offer = offer, note = "" }, Cmd.map OfferMsg cmd, NoEffect )

        OfferMsg inner ->
            let
                ( offer, cmd ) =
                    ConfirmDialog.update inner model.offer
            in
            ( { model | offer = offer }, Cmd.map OfferMsg cmd, NoEffect )

        SetNote note ->
            ( { model | note = note }, Cmd.none, NoEffect )

        CancelOffer ->
            let
                ( offer, cmd ) =
                    ConfirmDialog.close model.offer
            in
            ( { model | offer = offer }, Cmd.map OfferMsg cmd, NoEffect )

        ConfirmOffer ->
            let
                chosen =
                    Table.selectedIds Ids.int model.table

                cards =
                    Remote.toMaybe model.board |> Maybe.map (.stages >> List.concatMap .cards) |> Maybe.withDefault []

                versionOf id =
                    List.filter (\card -> card.id == id) cards |> List.head |> Maybe.map .version |> Maybe.withDefault 0

                -- an applicant moved back may be offered the place again: the versions make that another write
                ( keys, sending ) =
                    Api.write
                        { language = Context.language context.settings
                        , method = "POST"
                        , path = "/api/applications/offer"
                        , body =
                            Just
                                (Encode.object
                                    [ ( "ids", Encode.list Encode.int chosen )
                                    , ( "versions", Encode.list (versionOf >> Encode.int) chosen )
                                    , ( "decisionNote", Encode.string model.note )
                                    ]
                                )
                        , decoder = Decode.field "offered" Decode.int
                        , toMsg = Offered
                        }
                        model.keys
            in
            ( { model | keys = keys, offer = ConfirmDialog.setBusy model.offer }, sending, NoEffect )

        Offered reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }

                locale =
                    Settings.locale context.settings
            in
            case result of
                Ok n ->
                    let
                        ( offer, cmd ) =
                            ConfirmDialog.close model.offer
                    in
                    andReload context
                        True
                        ( { settled | offer = offer, table = Table.clearSelection model.table }
                        , Cmd.map OfferMsg cmd
                        , Ui.Notice (text locale "Plasser tilbudt" "Places offered") (Plural.count locale n { nb = ( "søker har fått tilbud.", "søkere har fått tilbud." ), en = ( "applicant has an offer.", "applicants have an offer." ) })
                        )

                Err failure ->
                    ( { settled | offer = ConfirmDialog.setFailed failure model.offer }, Cmd.none, Ui.ended result )
                        |> andReload context (Remote.kind failure == Remote.conflict)


andReload : Context -> Bool -> ( Model, Cmd Msg, Effect ) -> ( Model, Cmd Msg, Effect )
andReload context changed ( model, cmd, effect ) =
    if changed then
        let
            ( next, load ) =
                reload context model
        in
        ( next, Cmd.batch [ cmd, load ], effect )

    else
        ( model, cmd, effect )


{-| Apply a move to the board and send it as a new round.
-}
send : Context -> Kanban.Move Int String -> Model -> ( Model, Cmd Msg )
send context change model =
    case Remote.toMaybe model.board of
        Just board ->
            case BoardView.applyMove (Settings.locale context.settings) change board of
                Ok moved ->
                    let
                        id =
                            Kanban.cardId change

                        version =
                            board.stages |> List.concatMap .cards |> List.filter (\a -> a.id == id) |> List.head |> Maybe.map .version |> Maybe.withDefault 0

                        ( keys, sending ) =
                            Api.write
                                { language = Context.language context.settings
                                , method = "POST"
                                , path = "/api/applications/" ++ String.fromInt id ++ "/move"
                                , body = Just (Spec.encodeStage { version = version, stage = Kanban.target change, position = Kanban.position change } Nothing)
                                , decoder = Data.detailDecoder
                                , toMsg = SavedMove (model.round + 1)
                                }
                                model.keys
                    in
                    ( { model | board = Remote.Loaded moved, before = Just board, pending = Just change, round = model.round + 1, problem = Nothing, keys = keys }
                    , sending
                    )

                Err problem ->
                    ( { model | problem = Just problem, pending = Nothing, save = Remote.NotAsked }, Cmd.none )

        Nothing ->
            ( model, Cmd.none )


replace : Application -> Board -> Board
replace a board =
    { board
        | stages =
            List.map
                (\stage ->
                    { stage
                        | cards =
                            List.map
                                (\old ->
                                    if old.id == a.id then
                                        a

                                    else
                                        old
                                )
                                stage.cards
                    }
                )
                board.stages
    }



-- VIEW


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tile id label toStat =
            Stat.view [ Stat.label label, Stat.id id, Stat.onRetry Reload, Stat.remote model.board toStat, Stat.settings settings ]

        count stage board =
            board.stages |> List.filter (\s -> s.stage == stage) |> List.head |> Maybe.map .total |> Maybe.withDefault 0
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale (route model.ranking)
            , subtitle = text locale "Søknader om plass fra neste skoleår." "Applications for a place next school year."
            , back = Nothing
            , actions =
                (if Context.can context "school.settings" then
                    [ Button.view [ Button.id "places-open", Button.onClick OpenPlaces, Button.settings settings ] (text locale "Endre plasser" "Change places") ]

                 else
                    []
                )
                    ++ (if Context.can context "admissions.write" then
                            [ Button.view [ Button.id "applications-import", Button.icon Icon.upload, Button.href (Link.internal (Route.href Route.AdmissionsImport)), Button.settings settings ] (text locale "Importer" "Import")
                            , Button.view [ Button.primary, Button.id "application-new", Button.icon Icon.plus, Button.href (Link.internal (Route.href Route.ApplicationNew)), Button.settings settings ] (text locale "Ny søknad" "New application")
                            ]

                        else
                            []
                       )
            , badges = []
            }
        , Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignEnd ]
            [ Select.view YearMsg
                [ Select.label (text locale "Opptak" "Intake")
                , Select.remote (Remote.map (.years >> List.map (\y -> Select.option y.id y.name)) model.intakes)
                , Select.onRetry Reload
                , Select.settings settings
                ]
                model.year
            , Select.view LevelMsg
                [ Select.label (text locale "Trinn" "Year level")
                , Select.remote (Remote.map (levels locale (Select.value model.year)) model.intakes)
                , Select.onRetry Reload
                , Select.settings settings
                ]
                model.level
            , SegmentedControl.view
                [ SegmentedControl.id "admissions-view"
                , SegmentedControl.label (text locale "Visning" "View")
                , SegmentedControl.options [ SegmentedControl.option False (text locale "Tavle" "Board"), SegmentedControl.option True (text locale "Rangering" "Ranking") ]
                , SegmentedControl.selected model.ranking
                , SegmentedControl.onChange Show
                , SegmentedControl.settings settings
                ]
            ]
        , Layout.grid [ Layout.minColumn 150, Layout.gap 4 ]
            [ tile "stat-places-left" (text locale "Plasser igjen" "Places left") (\b -> [ Stat.int (b.places - b.taken), Stat.caption (text locale "av " "of " ++ String.fromInt b.places) ])
            , tile "stat-taken" (text locale "Tilbudt eller tatt" "Offered or taken") (\b -> [ Stat.int b.taken ])
            , tile "stat-interviews" (text locale "Til intervju" "In interview") (\b -> [ Stat.int (count "interview" b), Stat.caption (text locale "høyst " "at most " ++ String.fromInt b.interviewLimit) ])
            , tile "stat-lapsed" (text locale "Utløpte tilbud" "Offers lapsed") (\b -> [ Stat.int (List.concatMap .cards b.stages |> List.filter .lapsed |> List.length) ])
            ]
        , case model.problem of
            Just problem ->
                Alert.view [ Alert.tone Theme.Warning, Alert.id "board-problem", Alert.settings settings ] (Kanban.problemText locale problem)

            Nothing ->
                Html.text ""
        , if model.ranking then
            Ranking.view { toMsg = TableMsg, onOpen = OpenCard, onRetry = Reload, onOffer = AskOffer } context model.board model.table

          else
            BoardView.view
                { toMsg = KanbanMsg
                , onOpen = OpenCard
                , onRetry = Reload
                , onRetrySave = RetryMove
                , saving =
                    \id ->
                        if Maybe.map Kanban.cardId model.pending == Just id then
                            model.save

                        else
                            Remote.NotAsked
                }
                context
                model.board
                model.kanban
        ]


levels : Locale -> Maybe Int -> Intakes -> List (Select.Option Int)
levels locale year intakes =
    intakes.items
        |> List.filter (\i -> Just i.yearId == year)
        |> List.map
            (\i ->
                Select.option i.yearLevel (text locale (String.fromInt i.yearLevel ++ ". trinn") ("Year " ++ String.fromInt i.yearLevel))
                    |> Select.withMeta (text locale (String.fromInt i.applications ++ " søknader") (String.fromInt i.applications ++ " applications"))
            )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        chosen =
            List.length (Table.selectedIds Ids.int model.table)

        left =
            Remote.toMaybe model.board |> Maybe.map (\b -> b.places - b.taken) |> Maybe.withDefault 0
    in
    [ Overlay.map DetailMsg (Detail.overlay context model.detail)
    , Overlay.map PlacesMsg (Places.overlay context model.places)
    , ConfirmDialog.view OfferMsg
        [ ConfirmDialog.message
            (text locale
                (String.fromInt chosen ++ " valgt, ")
                (String.fromInt chosen ++ " chosen, ")
                ++ Plural.count locale left { nb = ( "plass igjen.", "plasser igjen." ), en = ( "place left.", "places left." ) }
                ++ text locale " Alle får tilbud, eller ingen." " Everyone gets an offer, or nobody does."
            )
        , ConfirmDialog.body
            [ TextArea.view
                [ TextArea.id "offer-note"
                , TextArea.label (text locale "Begrunnelse" "Reason for the offer")
                , TextArea.required
                , TextArea.value model.note
                , TextArea.onInput SetNote
                , TextArea.settings settings
                ]
            ]
        , ConfirmDialog.confirmDisabled (String.trim model.note == "" || chosen == 0)
        , ConfirmDialog.confirmLabel (text locale "Tilby plass" "Offer a place")
        , ConfirmDialog.onConfirm ConfirmOffer
        , ConfirmDialog.onCancel CancelOffer
        , ConfirmDialog.settings settings
        ]
        model.offer
        (text locale "Tilby plass til de valgte?" "Offer the chosen applicants a place?")
    ]
