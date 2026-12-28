module Page.PayRound exposing (Model, Msg, init, isDirty, overlays, update, view)

{-| One pay round (screen 25): a sheet per department as a `DataGrid` with the new salary and
a note, tiles per currency for the budget, Submit, the approval steps and Apply. A manager
gets the sheets of the people below; the server answers 404 for any other.

A sheet can hold several currencies: each amount is in the currency of its row.

-}

import Api
import Api.Round as Round exposing (Line, Sheets)
import Context exposing (Context, Out(..))
import Copy.Leave as L
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DataGrid as Grid
import Klar.Form.Layout as FormLayout
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money exposing (Money)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui
import Ui.Leave
import Ui.Round
import Ui.SheetConflict as SheetConflict


type alias Model =
    { id : Int
    , data : Remote Sheets
    , wanted : Maybe Int
    , select : Select.State Int
    , grid : Grid.State Int
    , clashes : List SheetConflict.Clash
    , dirty : Bool
    , saving : Bool
    , busy : Bool
    , notice : Maybe ( Theme.Tone, String )
    , apply : ConfirmDialog.State
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem Sheets)
    | Retry
    | GridMsg Grid.Msg
    | SheetMsg (Select.Msg Int)
    | Suggest
    | Save
    | Saved (List Line) (KlarApi.Reply ())
    | Discard
    | KeepMine
    | TakeTheirs
    | Submit
    | Submitted (KlarApi.Reply ())
    | ApplyMsg ConfirmDialog.Msg
    | AskApply
    | CloseApply
    | Apply
    | Applied (KlarApi.Reply Round.Applied)
    | NoOp


init : Context -> Int -> String -> ( Model, Cmd Msg )
init ctx id query =
    let
        wanted =
            if String.startsWith "department=" query then
                String.toInt (String.dropLeft 11 query)

            else
                Nothing

        model =
            { id = id
            , data = Remote.Loading
            , wanted = wanted
            , select = Select.init "round-sheet"
            , grid = Grid.init "round-grid"
            , clashes = []
            , dirty = False
            , saving = False
            , busy = False
            , notice = Nothing
            , apply = ConfirmDialog.init "round-apply-dialog"
            , keys = Context.keys ctx "pay-round"
            }
    in
    ( model, load ctx model )


load : Context -> Model -> Cmd Msg
load ctx model =
    Api.get (Ui.lang ctx)
        (Round.path model.id ++ (model.wanted |> Maybe.map (\d -> "?department=" ++ String.fromInt d) |> Maybe.withDefault ""))
        Round.sheetsDecoder
        Got


isDirty : Model -> Bool
isDirty model =
    model.dirty


proposedColumn : Grid.ColumnId
proposedColumn =
    Grid.columnId "proposed"


noteColumn : Grid.ColumnId
noteColumn =
    Grid.columnId "note"


gridAttributes : Context -> Model -> List (Grid.Attribute Int Line Msg)
gridAttributes ctx model =
    let
        t =
            Ui.pick ctx

        lang =
            Ui.lang ctx

        percent value =
            Format.decimal lang 1 value ++ " %"

        proposed l =
            Maybe.withDefault l.current l.proposed

        ratio l =
            if Money.toMinor l.mid > 0 then
                percent (Money.toFloat (proposed l) / Money.toFloat l.mid * 100)

            else
                "-"

        name =
            Grid.text (Grid.columnId "name") { header = t "Navn" "Name", get = .name, set = \_ l -> l } |> Grid.readOnly |> Grid.pinned

        salary =
            Grid.moneyIn .currency proposedColumn { header = t "Ny lønn" "New salary", get = .proposed, set = \v l -> { l | proposed = v } }
                |> Grid.whole
                |> Grid.required
                |> Grid.readOnlyWhen (\l -> not l.canEdit)

        note =
            Grid.text noteColumn { header = t "Merknad" "Note", get = .note, set = \v l -> { l | note = v } } |> Grid.readOnlyWhen (\l -> not l.canEdit)

        facts =
            [ Grid.moneyIn .currency (Grid.columnId "current") { header = t "Dagens lønn" "Current", get = .current >> Just, set = \_ l -> l } |> Grid.readOnly
            , Grid.computed (Grid.columnId "increase") { header = t "Økning" "Increase", get = \l -> percent ((Money.toFloat (proposed l) / Money.toFloat l.current - 1) * 100) }
            , Grid.computed (Grid.columnId "suggested") { header = t "Foreslått" "Suggested", get = \l -> l.suggestedBp |> Maybe.map (\bp -> percent (toFloat bp / 100)) |> Maybe.withDefault "-" }
            , Grid.computed (Grid.columnId "rating")
                { header = t "Vurdering" "Rating"
                , get =
                    \l ->
                        if l.rating == 0 then
                            "-"

                        else
                            String.fromInt l.rating
                }
            , Grid.computed (Grid.columnId "ratio") { header = t "Ny compa-ratio" "New compa-ratio", get = ratio }
            ]
    in
    [ Grid.ariaLabel (t "Lønnsark" "Pay sheet")
    , Grid.settings ctx.settings
    , Grid.rowId Ids.int .id
    , Grid.remote (Remote.map .lines model.data)
    , Grid.onRetry Retry
    , Grid.columns
        (if ctx.phone then
            -- nothing stays pinned there, so the name and the two cells to fill in stand side by side
            [ Grid.width 118 name, Grid.width 112 salary, Grid.width 128 note ] ++ facts

         else
            name :: salary :: facts ++ [ note ]
        )
    ]


changed : Context -> Model -> List Line
changed ctx model =
    Grid.changes (gridAttributes ctx model) model.grid |> List.map .after


markDirty : Context -> Model -> Model
markDirty ctx model =
    { model | dirty = not (List.isEmpty (changed ctx model)) }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Got (Ok data) ->
            ( { model
                | data = Remote.Loaded data
                , wanted = Just data.department
                , select = Select.setValue (Just data.department) model.select
                , grid = Grid.revertAll model.grid
                , clashes = []
                , dirty = False
              }
            , Cmd.none
            , []
            )

        Got (Err failure) ->
            ( { model | data = Remote.settle model.data (Err failure) }, Cmd.none, ended failure )

        Retry ->
            ( { model | data = Remote.refresh model.data }, load ctx model, [] )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.grid
            in
            ( markDirty ctx { model | grid = grid }, Cmd.map GridMsg cmd, [] )

        SheetMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.select

                next =
                    { model | select = select }
            in
            case Select.value select of
                Just id ->
                    if Just id /= model.wanted then
                        let
                            moved =
                                { next | wanted = Just id, data = Remote.refresh model.data, notice = Nothing }
                        in
                        ( moved, Cmd.batch [ Cmd.map SheetMsg cmd, load ctx moved ], [ ReplaceQuery ("department=" ++ String.fromInt id) ] )

                    else
                        ( next, Cmd.map SheetMsg cmd, [] )

                Nothing ->
                    ( next, Cmd.map SheetMsg cmd, [] )

        Suggest ->
            let
                cells =
                    Remote.toMaybe model.data
                        |> Maybe.map .lines
                        |> Maybe.withDefault []
                        |> List.filter .canEdit
                        |> List.filterMap (\l -> suggested l |> Maybe.map (\pay -> { id = l.id, column = proposedColumn, text = Money.toString (Ui.lang ctx) pay }))
            in
            ( markDirty ctx { model | grid = Grid.setCells (gridAttributes ctx model) cells model.grid }, Cmd.none, [] )

        Discard ->
            -- the button is disabled now, so the focus goes to the grid
            ( { model | grid = Grid.revertAll model.grid, clashes = [], dirty = False, notice = Nothing }, Cmd.map GridMsg (Grid.focus model.grid), [] )

        Save ->
            let
                sent =
                    changed ctx model

                versionOf id =
                    Remote.toMaybe model.data |> Maybe.map .lines |> Maybe.withDefault [] |> List.filter (\l -> l.id == id) |> List.head |> Maybe.map .version |> Maybe.withDefault 0

                ( keys, send ) =
                    Api.write (Ui.lang ctx)
                        { method = "PUT", url = Round.path model.id ++ "/lines", body = Just (Round.linesBody versionOf sent) }
                        (D.succeed ())
                        (Saved sent)
                        model.keys
            in
            if List.isEmpty sent || model.saving || not (Grid.canSave (gridAttributes ctx model) model.grid) then
                ( model, Cmd.none, [] )

            else
                ( { model | saving = True, keys = keys, notice = Nothing }, send, [] )

        Saved sent reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                base =
                    { model | saving = False, keys = keys }
            in
            case result of
                Ok () ->
                    let
                        next =
                            { base | notice = Just ( Theme.Success, savedText ctx (List.length sent) ), data = Remote.refresh model.data }
                    in
                    ( next, Cmd.batch [ load ctx next, Klar.focus "round-said" NoOp ], [] )

                Err failure ->
                    let
                        ( next, cmd ) =
                            case Remote.extension "current" Round.currentDecoder failure of
                                Just current ->
                                    conflicted ctx current base

                                Nothing ->
                                    rejectedBy ctx sent failure base
                    in
                    ( markDirty ctx next, cmd, ended failure )

        Submit ->
            run ctx "submit" (D.succeed ()) Submitted model

        Submitted reply ->
            answered ctx (\_ -> Ui.pick ctx "Lønnsoppgjøret er sendt til godkjenning." "The pay round is sent for approval.") reply model

        KeepMine ->
            ( { model
                | grid = SheetConflict.keepMine .id (Remote.toMaybe model.data |> Maybe.map .lines |> Maybe.withDefault []) (gridAttributes ctx model) model.clashes model.grid
                , clashes = []
                , notice = Just ( Theme.Warning, Ui.pick ctx "Verdiene dine er beholdt. Lagre for å erstatte de nye." "Your values are kept. Save to replace the new ones." )
              }
            , Klar.focus "round-said" NoOp
            , []
            )

        TakeTheirs ->
            ( markDirty ctx
                { model
                    | grid = SheetConflict.takeTheirs (gridAttributes ctx model) (SheetConflict.open (gridAttributes ctx model) model.grid model.clashes) model.grid
                    , clashes = []
                    , notice = Just ( Theme.Info, Ui.pick ctx "De nye verdiene står i arket." "The new values are in the sheet." )
                }
            , Klar.focus "round-said" NoOp
            , []
            )

        NoOp ->
            ( model, Cmd.none, [] )

        AskApply ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "round-apply" model.apply
            in
            ( { model | apply = dialog }, Cmd.map ApplyMsg cmd, [] )

        ApplyMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.apply
            in
            ( { model | apply = dialog }, Cmd.map ApplyMsg cmd, [] )

        CloseApply ->
            closeApply model |> (\( next, cmd ) -> ( next, cmd, [] ))

        Apply ->
            let
                ( closed, closeCmd ) =
                    closeApply model

                ( next, cmd, outs ) =
                    run ctx "apply" Round.appliedDecoder Applied closed
            in
            ( next, Cmd.batch [ closeCmd, cmd ], outs )

        Applied reply ->
            let
                text done =
                    Ui.pick ctx "Lønnsoppgjøret er gjennomført. Nye lønninger: " "The pay round is applied. New salaries: "
                        ++ Format.int (Ui.lang ctx) done.applied
                        ++ "."
                        ++ (if List.isEmpty done.skipped then
                                ""

                            else
                                Ui.pick ctx " Hoppet over: " " Skipped: " ++ String.join "; " (List.map (\s -> s.name ++ " (" ++ s.reason ++ ")") done.skipped)
                           )
            in
            answered ctx text reply model


{-| The salary the guide suggests, in whole units of the currency.
-}
suggested : Line -> Maybe Money
suggested l =
    l.suggestedBp
        |> Maybe.andThen (\bp -> Money.fromMajorAndMinor l.currency (round (Money.toFloat l.current * (1 + toFloat bp / 10000))) 0)


savedText : Context -> Int -> String
savedText ctx n =
    Ui.count ctx n ( "linje lagret.", "linjer lagret." ) ( "line saved.", "lines saved." )


closeApply : Model -> ( Model, Cmd Msg )
closeApply model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.apply
    in
    ( { model | apply = dialog }, Cmd.map ApplyMsg cmd )


{-| A step of the round. The version goes along, though the server does not ask for it: a round that was sent
back is sent on again, and that is another write than the one before.
-}
run : Context -> String -> D.Decoder a -> (KlarApi.Reply a -> Msg) -> Model -> ( Model, Cmd Msg, List Out )
run ctx action decoder toMsg model =
    if model.busy || model.dirty then
        ( model, Cmd.none, [] )

    else
        let
            version =
                Remote.toMaybe model.data |> Maybe.map (.round >> .version) |> Maybe.withDefault 0

            ( keys, cmd ) =
                Api.write (Ui.lang ctx) { method = "POST", url = Round.path model.id ++ "/" ++ action, body = Just (E.object [ ( "version", E.int version ) ]) } decoder toMsg model.keys
        in
        ( { model | busy = True, keys = keys, notice = Nothing }, cmd, [] )


answered : Context -> (a -> String) -> KlarApi.Reply a -> Model -> ( Model, Cmd Msg, List Out )
answered ctx text reply model =
    let
        ( keys, result ) =
            KlarApi.settle reply model.keys

        next =
            { model | busy = False, keys = keys }
    in
    case result of
        Ok done ->
            ( { next | notice = Just ( Theme.Success, text done ), data = Remote.refresh model.data }, Cmd.batch [ load ctx next, Klar.focus "round-said" NoOp ], [] )

        Err failure ->
            ( { next | notice = Just ( Theme.Danger, Ui.explain (Ui.lang ctx) failure ) }
            , if Remote.isRetryable failure || Remote.kind failure == Remote.conflict then
                -- it may have gone through, or somebody else was first: the round as it is now
                load ctx next

              else
                Cmd.none
            , ended failure
            )


{-| Where the focus goes when a save is refused: the first marked cell, else the message.
-}
refused : Context -> List { row : Line, column : Grid.ColumnId, problem : String } -> Model -> ( Model, Cmd Msg )
refused ctx cells model =
    case cells of
        first :: _ ->
            let
                ( grid, cmd ) =
                    Grid.focusCell (gridAttributes ctx model) first.row.id first.column model.grid
            in
            ( { model | grid = grid }, Cmd.map GridMsg cmd )

        [] ->
            ( model, Klar.focus "round-said" NoOp )


{-| Rows somebody else saved first: their values come into the grid, what was typed stays, and
the cells both changed are marked.
-}
conflicted : Context -> List Line -> Model -> ( Model, Cmd Msg )
conflicted ctx current model =
    let
        fresh row =
            current |> List.filter (\r -> r.id == row.id) |> List.head |> Maybe.withDefault row

        next =
            { model | data = Remote.map (\d -> { d | lines = List.map fresh d.lines }) model.data }

        found =
            SheetConflict.resolve (Ui.lang ctx)
                (sheetOf ctx)
                { before = gridAttributes ctx model, after = gridAttributes ctx next, current = current }
                model.grid

        marked =
            { next | grid = found.grid, clashes = found.clashes, notice = Just ( Theme.Danger, found.notice ) }
    in
    case found.clashes of
        first :: _ ->
            let
                ( grid, cmd ) =
                    Grid.focusCell (gridAttributes ctx marked) first.id first.column marked.grid
            in
            ( { marked | grid = grid }, Cmd.map GridMsg cmd )

        [] ->
            ( marked, Klar.focus "round-said" NoOp )


sheetOf : Context -> SheetConflict.Sheet Line
sheetOf ctx =
    { id = .id
    , name = .name
    , columns =
        [ { id = proposedColumn, label = Ui.pick ctx "Ny lønn" "The new salary", text = \l -> Money.toString (Ui.lang ctx) (Maybe.withDefault l.current l.proposed) }
        , { id = noteColumn, label = Ui.pick ctx "Merknaden" "The note", text = .note }
        ]
    }


answers : Context -> Model -> List (Html Msg)
answers ctx model =
    if List.isEmpty (SheetConflict.open (gridAttributes ctx model) model.grid model.clashes) then
        []

    else
        [ SheetConflict.actions ctx { keep = KeepMine, take = TakeTheirs } ]


rejectedBy : Context -> List Line -> Remote.Problem -> Model -> ( Model, Cmd Msg )
rejectedBy ctx sent failure model =
    let
        at i =
            List.head (List.drop i sent)

        cells =
            Round.problems failure
                |> List.filterMap
                    (\( i, field, message ) ->
                        at i
                            |> Maybe.map
                                (\row ->
                                    { row = row
                                    , column =
                                        if field == "note" then
                                            noteColumn

                                        else
                                            proposedColumn
                                    , problem = message
                                    }
                                )
                    )
    in
    { model
        | grid = Grid.rejected (gridAttributes ctx model) cells model.grid
        , notice = Just ( Theme.Danger, Ui.explain (Ui.lang ctx) failure )
    }
        |> refused ctx cells


ended : Remote.Problem -> List Out
ended failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        []


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx
    in
    Layout.stack [ Layout.gap 6 ]
        (header ctx model
            :: (case model.notice of
                    Just ( tone, text ) ->
                        Ui.landing "round-said" [ Alert.view [ Alert.tone tone, Alert.id "round-notice", Alert.actions (answers ctx model), Alert.settings ctx.settings ] text ]

                    Nothing ->
                        Html.text ""
               )
            :: RemoteView.view [ RemoteView.id "pay-round", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.data
                (\data ->
                    [ Ui.Round.totals ctx (unsaved ctx model) data.round.totals
                    , if List.isEmpty data.round.steps then
                        Html.text ""

                      else
                        Card.view [ Card.title (t "Godkjenning" "Approval"), Card.id "round-approval" ]
                            [ Layout.stack [ Layout.gap 3 ]
                                [ Ui.Leave.approval ctx data.round
                                , if data.round.canDecide then
                                    Layout.row [] [ Button.view [ Button.primary, Button.id "round-decide", Button.href (Link.internal (Route.href Route.Inbox)), Button.settings ctx.settings ] (t "Avgjør i Innboksen" "Decide in the Inbox") ]

                                  else
                                    Html.text ""
                                ]
                            ]
                    , toolbar ctx model data
                    , Grid.view GridMsg (gridAttributes ctx model) model.grid
                    ]
                )
        )


header : Context -> Model -> Html Msg
header ctx model =
    let
        t =
            Ui.pick ctx

        round =
            Remote.toMaybe model.data |> Maybe.map .round

        attributes =
            [ Button.primary, Button.loading model.busy, Button.disabled model.dirty, Button.settings ctx.settings ]
    in
    PageHeader.view
        ([ PageHeader.title (round |> Maybe.map .name |> Maybe.withDefault (t "Lønnsoppgjør" "Pay round"))
         , PageHeader.backLink { href = Route.href (Route.PayRound Nothing), label = t "Lønnsoppgjør" "Pay rounds" }
         ]
            ++ (case round of
                    Just r ->
                        let
                            ( tone, label ) =
                                Ui.Round.status ctx r.status
                        in
                        [ PageHeader.subtitle (t "Gjelder fra " "Effective from " ++ L.date (Ui.lang ctx) r.effectiveDate ++ t ", ramme " ", budget " ++ Ui.Round.budgetText ctx r.budgetBp)
                        , PageHeader.badges [ Badge.view [ Badge.tone tone, Badge.settings ctx.settings ] label ]
                        , PageHeader.actions
                            (if r.canSubmit then
                                [ Button.view (Button.id "round-submit" :: Button.onClick Submit :: attributes) (t "Send til godkjenning" "Submit for approval") ]

                             else if r.canApply then
                                [ Button.view (Button.id "round-apply" :: Button.onClick AskApply :: attributes) (t "Gjennomfør" "Apply") ]

                             else
                                []
                            )
                        ]

                    Nothing ->
                        []
               )
        )


{-| What the typed cells add to the saved raises, in minor units of a currency.
-}
unsaved : Context -> Model -> String -> Int
unsaved ctx model currency =
    let
        minor line =
            Money.toMinor (Maybe.withDefault line.current line.proposed)
    in
    Grid.changes (gridAttributes ctx model) model.grid
        |> List.filter (\c -> Money.currencyCode c.after.currency == currency)
        |> List.map (\c -> minor c.after - minor c.before)
        |> List.sum


toolbar : Context -> Model -> Sheets -> Html Msg
toolbar ctx model data =
    let
        t =
            Ui.pick ctx

        sheet s =
            Select.option s.id (s.name ++ " (" ++ Format.int (Ui.lang ctx) s.changed ++ "/" ++ Format.int (Ui.lang ctx) s.people ++ ")")
    in
    Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
        (Select.view SheetMsg
            [ Select.label (t "Ark (ny lønn / personer)" "Sheet (new salary / people)")
            , Select.options (List.map sheet data.sheets)
            , Select.disabled (model.dirty || model.saving)
            , Select.settings ctx.settings
            ]
            model.select
            :: (if data.round.canEdit then
                    [ Button.view [ Button.secondary, Button.id "round-suggest", Button.onClick Suggest, Button.settings ctx.settings ] (t "Bruk forslagene" "Use the suggestions")
                    , Layout.spacer
                    , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] model.dirty
                    , Button.view [ Button.secondary, Button.id "round-discard", Button.disabled (not model.dirty || model.saving), Button.onClick Discard, Button.settings ctx.settings ] (t "Forkast" "Discard")
                    , Button.view
                        [ Button.primary
                        , Button.id "round-save"
                        , Button.icon Icon.check
                        , Button.disabled (not model.dirty || not (Grid.canSave (gridAttributes ctx model) model.grid))
                        , Button.loading model.saving
                        , Button.onClick Save
                        , Button.settings ctx.settings
                        ]
                        (t "Lagre arket" "Save the sheet")
                    ]

                else
                    [ Text.muted (t "Lønnsoppgjøret kan ikke endres nå." "The round cannot be changed now.") ]
               )
        )


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        t =
            Ui.pick ctx

        people =
            Remote.toMaybe model.data |> Maybe.map (.round >> .changed) |> Maybe.withDefault 0
    in
    [ ConfirmDialog.view ApplyMsg
        [ ConfirmDialog.body [ Text.paragraph (t "Ny lønn planlegges for " "A new salary is scheduled for " ++ Ui.count ctx people ( "person", "personer" ) ( "person", "people" ) ++ t ". Dette kan bare angres person for person." ". This can only be undone one person at a time.") ]
        , ConfirmDialog.confirmLabel (t "Gjennomfør" "Apply")
        , ConfirmDialog.onConfirm Apply
        , ConfirmDialog.onCancel CloseApply
        , ConfirmDialog.settings ctx.settings
        ]
        model.apply
        (t "Gjennomføre lønnsoppgjøret?" "Apply the pay round?")
    ]
