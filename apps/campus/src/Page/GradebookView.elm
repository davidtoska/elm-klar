module Page.GradebookView exposing (view)

{-| The view of the gradebook page: header, tabs, the scores with their side panel and the cell conflict.
-}

import Api.Scores as Scores exposing (Book, Cell, Row)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.DataGrid as Grid
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings
import Klar.Splitter as Splitter
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.GradebookConflict as Conflict exposing (Conflict)
import Page.GradebookFinal as Final
import Page.GradebookModel exposing (..)
import Page.GradebookPanel as Panel
import Page.TimetableLesson exposing (text)
import Plural
import Route
import Scoring
import Ui exposing (Effect(..))


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        book =
            Remote.toMaybe model.book

        isScores =
            Tabs.active model.tab == ScoresTab
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = tx "Poeng: " "Scores: " ++ (book |> Maybe.map .name |> Maybe.withDefault "")
            , subtitle = book |> Maybe.map .term |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Gradebooks, tx "Karakterbøker" "Gradebooks" )
            , actions =
                if Context.can context "gradebook.write" && isScores then
                    [ Button.view
                        [ Button.id "gradebook-setup"
                        , Button.secondary
                        , Button.href (Link.internal (Route.href (Route.GradebookSetup model.id)))
                        , Button.settings settings
                        ]
                        (tx "Kategorier og vurderinger" "Categories and assessments")
                    , Button.view
                        [ Button.id "gradebook-save"
                        , Button.primary
                        , Button.disabled (not (canSave context model))
                        , Button.loading model.busy
                        , Button.onClick Save
                        , Button.settings settings
                        ]
                        (tx "Lagre" "Save")
                    ]

                else
                    []
            , badges = []
            }
        , Tabs.view TabMsg
            [ Tabs.ariaLabel (tx "Deler av karakterboken" "Parts of the gradebook")
            , Tabs.settings settings
            , Tabs.tabs
                [ Tabs.tab ScoresTab (tx "Poeng" "Scores") |> Tabs.withPanel (\() -> scoresView context model)
                , Tabs.tab FinalTab (tx "Standpunkt" "Final grades") |> Tabs.withPanel (\() -> Html.map FinalMsg (Final.view context model.final))
                ]
            ]
            model.tab
        ]


scoresView : Context -> Model -> Html Msg
scoresView context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        book =
            Remote.toMaybe model.book

        readOnly =
            book |> Maybe.map (locked context) |> Maybe.withDefault True

        problems =
            decimalProblems context model

        average =
            book
                |> Maybe.map (\b -> Scoring.classAverage (Scoring.frame b.categories b.assessments b.bands) (merged context model))
                |> Maybe.withDefault Nothing
                |> Scoring.percentText locale

        status =
            if model.unsaved == 0 then
                tx "Ingen ulagrede celler." "No unsaved cells."

            else
                Plural.count locale model.unsaved { nb = ( "ulagret celle", "ulagrede celler" ), en = ( "unsaved cell", "unsaved cells" ) }
                    ++ tx ". Klassesnitt etter lagring: " ". Class average after save: "
                    ++ (if String.isEmpty average then
                            "–"

                        else
                            average
                       )
                    ++ "."
    in
    Layout.stack [ Layout.gap 4 ]
        [ case book of
            Just b ->
                if readOnly then
                    Alert.view [ Alert.id "gradebook-readonly", Alert.tone Theme.Info, Alert.settings settings ]
                        (if String.isEmpty b.lockedReason then
                            tx "Du kan se, men ikke endre, poengene." "You can read the scores but not change them."

                         else
                            lockText locale b.lockedReason
                        )

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , case book of
            Just b ->
                if b.gradeStatus == "returned" && not (String.isEmpty b.gradeNote) then
                    Alert.view [ Alert.id "gradebook-returned", Alert.tone Theme.Warning, Alert.settings settings ]
                        (tx "Returnert av kontoret: " "Returned by the office: " ++ b.gradeNote)

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , if model.changed then
            Alert.view [ Alert.id "gradebook-changed", Alert.tone Theme.Warning, Alert.settings settings ]
                (tx "Endret på tjeneren: noen andre har lagret poeng mens du skrev. Tallene er lastet på nytt; det du skrev står fortsatt i cellene. Lagre igjen for å beholde dine, eller forkast endringene dine."
                    "Changed on the server: someone else saved scores while you were typing. The saved figures are loaded again and what you typed is still in the cells. Save again to keep yours, or discard your changes."
                )

          else
            Html.text ""
        , if model.changed then
            Layout.row [ Layout.gap 2 ]
                [ Button.view [ Button.id "gradebook-discard", Button.secondary, Button.onClick Discard, Button.settings settings ]
                    (tx "Forkast mine endringer" "Discard my changes")
                ]

          else
            Html.text ""
        , case model.failure of
            Just message ->
                Alert.view [ Alert.id "gradebook-error", Alert.tone Theme.Danger, Alert.onDismiss Dismiss, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , if List.isEmpty problems then
            Html.text ""

          else
            Alert.view [ Alert.id "gradebook-decimals", Alert.tone Theme.Warning, Alert.settings settings ]
                (tx "Poeng kan ha ett desimal. Rett opp: " "Scores have at most one decimal. Correct: " ++ String.join "; " problems)
        , case book of
            Just b ->
                filterControl context model b

            Nothing ->
                Html.text ""
        , Html.p [ Html.Attributes.id "gradebook-status", Html.Attributes.attribute "role" "status" ] [ Text.secondary status ]
        , resolverView context model
        , Splitter.view SplitMsg
            [ Splitter.height 520, Splitter.stackBelow 900, Splitter.settings settings ]
            model.split
            [ Splitter.pane (tx "Poeng" "Scores") (Grid.view GridMsg (attributes context model) model.grid) |> Splitter.minPixels 320
            , Splitter.pane (tx "Detaljer" "Details") (panelView context model) |> Splitter.minPixels 220
            ]
        ]


{-| The side panel: it follows the focused score cell.
-}
panelView : Context -> Model -> Html Msg
panelView context model =
    let
        locale =
            Settings.locale context.settings
    in
    case ( Remote.toMaybe model.book, focusedKey model ) of
        ( Just book, Just ( student, aid ) ) ->
            case ( List.filter (\a -> a.id == aid) book.assessments, List.filter (\r -> r.studentId == student) (merged context model) ) of
                ( assessment :: _, effective :: _ ) ->
                    Panel.view
                        { settings = context.settings
                        , readOnly = locked context book
                        , frame = Scoring.frame book.categories book.assessments book.bands
                        , categories = book.categories
                        , assessment = assessment
                        , saved = List.filter (\r -> r.studentId == student) model.rows |> List.head |> Maybe.withDefault effective
                        , effective = withPending model.pending effective
                        , cell = effectiveCell context model ( student, aid )
                        , onFlag = PanelFlag
                        , onComment = PanelComment
                        }

                _ ->
                    Html.text ""

        _ ->
            Html.p [ Html.Attributes.id "gradebook-panel-empty" ]
                [ Text.secondary (text locale "Velg en poengcelle for å se merke, kommentar og resultat." "Select a score cell to see its flag, comment and result.") ]


{-| The resolver of cell conflicts, one field per conflicting cell.
-}
resolverView : Context -> Model -> Html Msg
resolverView context model =
    case model.conflict of
        Just conflict ->
            let
                locale =
                    Settings.locale context.settings

                list =
                    conflictEntries context model conflict
            in
            Layout.stack [ Layout.gap 2 ]
                [ Alert.view [ Alert.id "gradebook-conflict-alert", Alert.tone Theme.Warning, Alert.settings context.settings ]
                    (text locale "Noen andre har lagret disse cellene mens du skrev. Velg hva som skal gjelde for hver celle." "Someone else saved these cells while you were typing. Choose what applies to each cell.")
                , Conflict.view context.settings
                    { toMsg = ResolverMsg
                    , onApply = ApplyConflict
                    , saving = model.busy
                    , label = text locale "Løs poengkonflikter" "Resolve score conflicts"
                    }
                    (Remote.map (\_ -> Conflict.fields list) model.book)
                    model.resolver
                , Layout.row [ Layout.gap 2 ]
                    [ Button.view [ Button.id "gradebook-discard", Button.secondary, Button.onClick Discard, Button.settings context.settings ]
                        (text locale "Forkast mine endringer" "Discard my changes")
                    ]
                ]

        Nothing ->
            Html.text ""


filterControl : Context -> Model -> Book -> Html Msg
filterControl context model book =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.row [ Layout.gap 3 ]
        [ SegmentedControl.view
            [ SegmentedControl.id "gradebook-category"
            , SegmentedControl.label (text locale "Kategori" "Category")
            , SegmentedControl.labelHidden
            , SegmentedControl.options
                (SegmentedControl.option Nothing (text locale "Alle" "All")
                    :: List.map (\c -> SegmentedControl.option (Just c.id) c.name) book.categories
                )
            , SegmentedControl.selected model.filter
            , SegmentedControl.onChange Filter
            , SegmentedControl.disabled (model.unsaved > 0)
            , SegmentedControl.settings context.settings
            ]
        , if model.unsaved > 0 then
            Text.secondary (text locale "Lagre først for å bytte kategori." "Save first to change category.")

          else
            Html.text ""
        ]


lockText : Locale -> String -> String
lockText locale code =
    case code of
        "termClosed" ->
            text locale "Terminen er avsluttet." "The term is closed."

        _ ->
            text locale "Karakterene er levert til kontoret: poengene kan ikke endres før de er returnert." "The grades are with the office: scores cannot change until they are returned."
