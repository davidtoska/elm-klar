module Page.Count exposing (Config, Model, Msg, Out(..), enter, init, isDirty, leave, loaded, update, view)

{-| Screen 53, one cycle count (H38, signature I): a sheet with one editable column while the count is
open, and the lines by bin with their differences when it is counted. The warehouse counts blind:
the server leaves out what the ledger says, and the page says so.
-}

import Api exposing (Failure)
import Api.Counts as Counts exposing (Count, Line)
import Api.Records exposing (Action, Outcome)
import Api.Sourcing exposing (money)
import Command
import Context exposing (Context)
import Copy.Counts as T
import Date.Text
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DataGrid as Grid
import Klar.DescriptionList as DescriptionList
import Klar.Form.Layout as FormLayout
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Customer
import Route
import Ui


type alias Model =
    { count : String
    , rows : List Line
    , grid : Grid.State String
    , review : Table.State String
    , saving : Bool
    , sequence : Int
    , problems : List { field : String, message : String, batch : String }
    , notice : Maybe String
    , saved : Bool
    }


type Msg
    = GridMsg Grid.Msg
    | ReviewMsg Table.Msg
    | Save
    | Saved (List ( String, Maybe Int )) (Result Failure Outcome)
    | FocusCell String
    | NoOp


type Out
    = Stay
    | Reload
    | SignedOut Failure


init : Model
init =
    { count = "", rows = [], grid = Grid.init "count-grid", review = Table.init "count-review-table", saving = False, sequence = 0, problems = [], notice = Nothing, saved = False }


{-| The page is left: as new, but the sequence goes on, so no command id is used twice.
-}
leave : Model -> Model
leave model =
    { init | sequence = model.sequence + 1 }


{-| Another count starts empty.
-}
enter : String -> Model -> Model
enter id model =
    if model.count == id then
        model

    else
        { init | count = id, sequence = model.sequence }


{-| The count came, new or changed: what is typed and not saved stays in the sheet.
-}
loaded : Count -> Model -> Model
loaded count model =
    let
        next =
            { model | rows = count.lines, review = Table.clearSelection model.review }
    in
    { next | grid = Grid.accept (attributes Locale.en next) next.grid }


isDirty : Model -> Bool
isDirty model =
    let
        attrs =
            attributes Locale.en model
    in
    not (List.isEmpty (Grid.changes attrs model.grid)) || not (Grid.canSave attrs model.grid)


countedColumn : Grid.ColumnId
countedColumn =
    Grid.columnId "counted"


attributes : Locale -> Model -> List (Grid.Attribute String Line msg)
attributes locale model =
    [ Grid.ariaLabel (T.sheet locale)
    , Grid.rowId Ids.string .batch
    , Grid.remote (Remote.Loaded model.rows)
    , Grid.columns
        [ -- The bin and the number to type are beside each other, so a phone shows both.
          Grid.computed (Grid.columnId "bin") { header = T.binProduct locale, get = \l -> l.bin ++ " · " ++ l.sku } |> Grid.pinned
        , Grid.number countedColumn { header = T.counted locale, get = .counted >> Maybe.map toFloat, set = \value line -> { line | counted = Maybe.map round value } } |> Grid.whole |> Grid.range 0 1000000
        , Grid.computed (Grid.columnId "product") { header = T.product locale, get = .title }
        , Grid.computed (Grid.columnId "batch") { header = T.batch locale, get = .number }
        ]
    ]
        ++ (if List.length model.rows > 100 then
                [ Grid.virtual ]

            else
                []
           )


update : Context -> (String -> String) -> Count -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx scope count msg model =
    let
        attrs =
            attributes ctx.locale model
    in
    case msg of
        GridMsg inner ->
            Grid.update inner model.grid |> (\( grid, cmd ) -> ( { model | grid = grid }, Cmd.map GridMsg cmd, Stay ))

        ReviewMsg inner ->
            Table.update inner model.review |> (\( table, cmd ) -> ( { model | review = table }, Cmd.map ReviewMsg cmd, Stay ))

        Save ->
            let
                sent =
                    Grid.changes attrs model.grid |> List.map (\c -> ( c.id, c.after.counted ))
            in
            if model.saving || List.isEmpty sent || not (Grid.canSave attrs model.grid) then
                ( model, Cmd.none, Stay )

            else
                ( { model | saving = True, problems = [], notice = Nothing, saved = False }
                , Counts.enter scope { key = String.join "-" [ ctx.keySeed, count.id, "count", String.fromInt model.sequence ], id = count.id, revision = count.revision, lines = sent } (Saved sent)
                , Stay
                )

        Saved sent (Ok _) ->
            let
                written =
                    Dict.fromList sent

                next =
                    { model | saving = False, saved = True, sequence = model.sequence + 1, rows = List.map (\l -> Dict.get l.batch written |> Maybe.map (\n -> { l | counted = n }) |> Maybe.withDefault l) model.rows }
            in
            -- "Save" has nothing more to do and is disabled: the focus goes to the word that it is done.
            ( { next | grid = Grid.accept (attributes ctx.locale next) next.grid }, Klar.focus "count-saved" NoOp, Reload )

        Saved sent (Err failure) ->
            let
                found =
                    List.indexedMap (\i ( batch, n ) -> ( batch, n, List.filterMap (\name -> Dict.get ("lines." ++ String.fromInt (i + 1) ++ "." ++ name) failure.fields) [ "counted", "batch" ] )) sent
                        |> List.filterMap
                            (\( batch, n, messages ) ->
                                Maybe.map2 (\l message -> { row = { l | counted = n }, column = countedColumn, problem = message })
                                    (List.filter (\l -> l.batch == batch) model.rows |> List.head)
                                    (List.head messages)
                            )

                grid =
                    Grid.rejected attrs found model.grid
            in
            ( { model
                | saving = False
                , grid = grid
                , notice = Just (Api.message ctx.locale failure)
                , problems = List.map (\p -> { field = Grid.cellId Ids.string grid p.row.batch countedColumn, batch = p.row.batch, message = T.lineProblem ctx.locale (p.row.bin ++ " " ++ p.row.sku) p.problem }) found
                , sequence =
                    -- A lost answer keeps the command id: the next press sends the same command again.
                    if failure.status == 0 then
                        model.sequence

                    else
                        model.sequence + 1
              }
            , if List.isEmpty found then
                Cmd.none

              else
                FormLayout.focusSummary "count-problems" NoOp
            , if failure.status == 401 then
                SignedOut failure

              else
                Stay
            )

        FocusCell id ->
            case List.filter (\p -> p.field == id) model.problems of
                p :: _ ->
                    Grid.focusCell attrs p.batch countedColumn model.grid |> (\( grid, cmd ) -> ( { model | grid = grid }, Cmd.map GridMsg cmd, Stay ))

                [] ->
                    ( model, Klar.focus id NoOp, Stay )

        NoOp ->
            ( model, Cmd.none, Stay )


type alias Config msg =
    { toMsg : Msg -> msg, command : Command.Msg -> msg, refresh : msg, editor : Html msg, blocked : Bool }


view : Context -> Config msg -> Model -> Remote Count -> Html msg
view ctx config model remote =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (Remote.toMaybe remote |> Maybe.map .title |> Maybe.withDefault (T.loading ctx.locale))
            , PageHeader.backLink { href = Route.href (Route.forKind ctx.user.actor.org "counts"), label = T.counts ctx.locale }
            , PageHeader.actions (Remote.toMaybe remote |> Maybe.map (\count -> List.filter (\a -> a.id /= "enter") count.actions |> List.map (actionButton ctx config model count)) |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [ Layout.gap 5 ] (RemoteView.view [ RemoteView.id "count-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] remote (body ctx config model))
        ]


actionButton : Context -> Config msg -> Model -> Count -> Action -> Html msg
actionButton ctx config model count action =
    Button.view
        [ if List.member action.id [ "submit", "approve" ] then
            Button.primary

          else
            Button.secondary
        , Button.id ("action-" ++ action.id)
        , Button.disabled (config.blocked || (action.id == "submit" && (isDirty model || count.counted < count.size)) || (action.id == "recount" && count.over == 0))
        , Button.onClick (config.command (Command.OpenAction { action | fields = List.filter (\f -> f.key /= "lines") action.fields }))
        , Button.settings ctx.settings
        ]
        action.label


body : Context -> Config msg -> Model -> Count -> List (Html msg)
body ctx config model count =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        fact label value =
            if value == "" then
                []

            else
                [ DescriptionList.text label value ]

        alert tone id text =
            Alert.view [ Alert.tone tone, Alert.id id, Alert.settings settings ] text

        may action =
            List.any (\a -> a.id == action) count.actions
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ] [ Badge.status (Ui.statusTone count.status) (T.stateName locale count.status) ]
    , if count.status == "open" && count.recountReason /= "" then
        alert Theme.Warning "count-again" (T.countAgain locale ++ count.recountReason)

      else
        Html.text ""
    , if count.blind then
        alert Theme.Info "count-blind" (T.blind locale)

      else
        Html.text ""
    , if count.status /= "counted" then
        Html.text ""

      else if count.ownCount then
        alert Theme.Warning "count-own" (T.ownCount locale)

      else if count.over > 0 && not (may "approve") then
        alert Theme.Info "count-waiting" (T.waiting locale)

      else if count.over == 0 then
        alert Theme.Success "count-ready" (T.ready locale)

      else
        alert Theme.Warning "count-limit" (T.limit locale)
    , Stat.row
        (Stat.view [ Stat.id "count-progress", Stat.label (T.progress locale), Stat.value (T.ofLines locale count.counted count.size), Stat.settings settings ]
            :: (if count.status == "open" then
                    []

                else
                    [ Stat.view [ Stat.id "count-differences", Stat.label (T.differences locale), Stat.int count.differences, Stat.settings settings ]
                    , Stat.view [ Stat.id "count-over", Stat.label (T.over locale), Stat.int count.over, Stat.settings settings ]
                    ]
               )
        )
    , DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings settings ]
        (fact (T.warehouse locale) count.warehouse
            ++ fact (T.aisle locale)
                (if count.aisle == "" then
                    T.wholeWarehouse locale

                 else
                    count.aisle
                )
            ++ fact (T.due locale) (Date.Text.short locale count.due)
            ++ fact (T.by locale) count.by
            ++ fact (T.approvedBy locale) count.approvedBy
        )
    , if may "enter" then
        sheetCard ctx config model

      else if List.isEmpty count.lines then
        postedCard ctx config model count

      else
        reviewCard ctx config model count
    , if List.isEmpty count.history then
        Html.text ""

      else
        Card.view [ Card.id "count-history" ] [ Page.Customer.historyPanel ctx (T.history locale) count.history ]
    ]


sheetCard : Context -> Config msg -> Model -> Html msg
sheetCard ctx config model =
    let
        locale =
            ctx.locale

        dirty =
            isDirty model

        attrs =
            attributes locale model
    in
    Card.view [ Card.title (T.sheet locale), Card.id "count-sheet" ]
        [ Layout.stack [ Layout.gap 4 ]
            [ FormLayout.errorSummary [ FormLayout.id "count-problems", FormLayout.onFocusField (FocusCell >> config.toMsg), FormLayout.settings ctx.settings ] (List.map (\p -> { field = p.field, message = p.message }) model.problems)
            , case ( model.notice, model.problems ) of
                ( Just notice, [] ) ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.id "count-notice", Alert.settings ctx.settings ] notice

                _ ->
                    Html.text ""
            , if model.saved && not dirty then
                Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "count-saved", Alert.settings ctx.settings ] (T.saved locale)

              else
                Html.text ""
            , Layout.row [ Layout.gap 3, Layout.wrap ]
                [ Button.view
                    [ Button.id "count-save"
                    , Button.primary
                    , Button.loading model.saving
                    , Button.disabled (config.blocked || not dirty || not (Grid.canSave attrs model.grid))
                    , Button.onClick (config.toMsg Save)
                    , Button.settings ctx.settings
                    ]
                    (T.save locale)
                , if dirty then
                    Text.caption (T.unsaved locale)

                  else
                    Html.text ""
                ]
            , Grid.view (GridMsg >> config.toMsg) (Grid.settings ctx.settings :: attrs) model.grid
            ]
        ]


{-| The lines by bin. With "Count again" the reviewer ticks the lines to open; the ids go with the
server's own form as a choice of one, so its text can say how many there are.
-}
reviewCard : Context -> Config msg -> Model -> Count -> Html msg
reviewCard ctx config model count =
    let
        locale =
            ctx.locale

        chosen =
            Table.selectedIds Ids.string model.review

        withLines field =
            if field.key == "lines" then
                let
                    value =
                        E.encode 0 (E.list E.string chosen)
                in
                { field | type_ = "choice", required = True, label = T.whichLines locale, hint = "", value = value, options = [ { value = value, label = T.chosen locale (List.length chosen) } ] }

            else
                field

        number id label get =
            Table.maybeInt (Table.columnId id) label get [ Table.width 110 ]
    in
    Card.view [ Card.title (T.lines locale), Card.id "count-review" ]
        [ Table.view (ReviewMsg >> config.toMsg)
            ([ Table.ariaLabel (T.lines locale)
             , Table.settings ctx.settings
             , Table.rowId Ids.string .batch
             , Table.rowLabel (\l -> l.sku ++ " " ++ l.title)
             , Table.remote (Remote.Loaded count.lines)
             , Table.columns
                ([ Table.text (Table.columnId "bin") (T.bin locale) .bin []
                 , Table.link (Table.columnId "product") (T.product locale) { text = \l -> l.sku ++ " · " ++ l.title, target = \l -> Link.internal (Route.href (Route.forRecord ctx.user.actor.org "stock" l.batch)) } [ Table.minWidth 220 ]
                 , number "counted" (T.counted locale) .counted
                 , Table.text (Table.columnId "by") (T.by locale) .by [ Table.width 110 ]
                 ]
                    ++ (if count.blind || List.all (\l -> l.variance == Nothing) count.lines then
                            []

                        else
                            [ number "expected" (T.expected locale) (\l -> Maybe.map2 (-) l.counted l.variance)
                            , number "variance" (T.difference locale) .variance
                            , Table.status (Table.columnId "check") (T.check locale) (judged locale) [ Table.width 170 ]
                            ]
                                ++ (if List.any (\l -> l.value /= Nothing) count.lines then
                                        [ Table.money (Table.columnId "value") (T.value locale) (.value >> Maybe.withDefault 0 >> money "NOK") [ Table.width 130, Table.footerSum ] ]

                                    else
                                        []
                                   )
                       )
                )
             , Table.groupBy (Table.columnId "bin")
             , Table.searchable
             , Table.pageSizes [ 25, 50, 100 ]
             ]
                ++ (count.actions
                        |> List.filter (\a -> a.id == "recount")
                        |> List.concatMap
                            (\action ->
                                [ Table.selectable
                                , Table.bulkActions [ Button.view [ Button.small, Button.id "count-recount-chosen", Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction { action | fields = List.map withLines action.fields })), Button.settings ctx.settings ] (T.recountChosen locale) ]
                                ]
                            )
                   )
            )
            model.review
        ]


judged : Locale -> Line -> ( Theme.Tone, String )
judged locale line =
    if line.over then
        ( Theme.Danger, T.overLimit locale )

    else if line.variance == Just 0 then
        ( Theme.Success, T.noDifference locale )

    else
        ( Theme.Warning, T.within locale )


postedCard : Context -> Config msg -> Model -> Count -> Html msg
postedCard ctx config model count =
    let
        locale =
            ctx.locale
    in
    Card.view [ Card.title (T.posted locale), Card.id "count-posted" ]
        [ if List.isEmpty count.posted then
            Text.muted (T.nothingPosted locale)

          else
            Table.view (ReviewMsg >> config.toMsg)
                [ Table.ariaLabel (T.posted locale)
                , Table.settings ctx.settings
                , Table.columns
                    [ Table.text (Table.columnId "bin") (T.bin locale) .bin [ Table.width 120 ]
                    , Table.link (Table.columnId "product") (T.product locale) { text = \l -> l.sku ++ " · " ++ l.title, target = \l -> Link.internal (Route.href (Route.forRecord ctx.user.actor.org "stock" l.batch)) } [ Table.minWidth 220 ]
                    , Table.int (Table.columnId "quantity") (T.difference locale) .quantity [ Table.width 110 ]
                    ]
                , Table.rowId Ids.string .batch
                , Table.rowLabel .title
                , Table.remote (Remote.Loaded count.posted)
                , Table.sortableColumns []
                ]
                model.review
        ]
