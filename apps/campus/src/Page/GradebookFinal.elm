module Page.GradebookFinal exposing (Model, Msg, init, isDirty, justSubmitted, refresh, save, startRows, update, view)

{-| The Final grades tab of the gradebook (S17, 5.5): a second `DataGrid` with Name, Percent, Suggested and
Absence (read-only), then the Final mark (a choice), Reason and Comment. A row without a stored mark starts
with the suggestion, so the page sets `dirty` itself (the grid cannot be written to). A mark that differs from
the suggestion needs a reason: an alert names the row and Save and Submit are disabled. Submit saves first
when something is unsaved. The `StateMachine` shows the section's grade status.
-}

import Api
import Api.FinalGrades as Final exposing (Book, Row)
import Context exposing (Context)
import Dict
import Html exposing (Html)
import Html.Attributes
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.DataGrid as Grid
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.StateMachine as Machine
import Klar.Text as Text
import Klar.Theme as Theme
import Page.TimetableLesson exposing (text)
import Scoring
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , book : Remote Book
    , rows : List Row
    , grid : Grid.State Int
    , dirty : Bool
    , busy : Bool
    , submitAfterSave : Bool
    , failure : Maybe String
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure Book)
    | GridMsg Grid.Msg
    | Retry
    | Save
    | Saved (Result Api.Failure Book)
    | Submit
    | Submitted (Result Api.Failure Book)
    | Dismiss


type Event
    = SubmitEvent
    | ApproveEvent
    | ReturnEvent


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , book = Remote.Loading
      , rows = []
      , grid = Grid.init "final-grid"
      , dirty = False
      , busy = False
      , submitAfterSave = False
      , failure = Nothing
      , keys = Api.initKeys (nonce ++ "f")
      }
    , load context id
    )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/sections/" ++ String.fromInt id ++ "/final-grades") Final.bookDecoder Got


{-| Read the figures again: new scores give new suggestions. What is typed stays.
-}
refresh : Context -> Model -> ( Model, Cmd Msg )
refresh context model =
    ( { model | book = Remote.refresh model.book }, load context model.id )


isDirty : Model -> Bool
isDirty model =
    -- typed text that is no mark is not among the changes, and would be lost all the same
    model.dirty
        || List.any (\c -> not (List.isEmpty c.columns)) (Grid.changes (attributes Nothing model) model.grid)
        || not (Grid.canSave (attributes Nothing model) model.grid)


save : Msg
save =
    Save


{-| True when this update turned the section into a submitted one: the scores tab then reloads.
-}
justSubmitted : Model -> Model -> Bool
justSubmitted before after =
    gradeStatus before /= "submitted" && gradeStatus after == "submitted"


gradeStatus : Model -> String
gradeStatus model =
    Remote.toMaybe model.book |> Maybe.map .gradeStatus |> Maybe.withDefault ""



-- GRID


{-| The rows as first shown: a row without a stored mark takes the suggestion, as long as the teacher can still
save it. With the office the tab shows what is stored, also when that is nothing.
-}
startRows : Book -> List Row
startRows book =
    List.map
        (\r ->
            if r.finalMark == "" && book.editable then
                { r | finalMark = r.suggestion }

            else
                r
        )
        book.rows


markOptions : List (Select.Option String)
markOptions =
    List.map (\m -> Select.option m m) [ "6", "5", "4", "3", "2", "1", "IV" ]


readOnlyOf : Context -> Model -> Bool
readOnlyOf context model =
    case Remote.toMaybe model.book of
        Just b ->
            not b.editable || not (Context.can context "gradebook.write")

        Nothing ->
            True


attributes : Maybe Context -> Model -> List (Grid.Attribute Int Row Msg)
attributes maybeContext model =
    let
        settings =
            maybeContext |> Maybe.map .settings |> Maybe.withDefault Settings.default

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        readOnly =
            maybeContext |> Maybe.map (\c -> readOnlyOf c model) |> Maybe.withDefault False

        computed id header get =
            Grid.computed (Grid.columnId id) { header = header, get = get }

        absenceText r =
            Format.decimal locale 1 (toFloat r.absenceBp / 100)
                ++ " % ("
                ++ String.fromInt r.absentLessons
                ++ "/"
                ++ String.fromInt r.heldLessons
                ++ ")"
    in
    [ Grid.ariaLabel (tx "Standpunkt" "Final grades")
    , Grid.settings settings
    , Grid.rowId Ids.int .studentId
    , Grid.remote (Remote.map (\_ -> model.rows) model.book)
    , Grid.onRetry Retry
    , Grid.columns
        [ computed "name" (tx "Navn" "Name") .name |> Grid.pinned
        , computed "percent" (tx "Prosent" "Percent") (\r -> Scoring.percentText locale r.percentBp)
        , computed "suggested" (tx "Forslag" "Suggested") .suggestion
        , computed "absence" (tx "Fravær" "Absence") absenceText
        , Grid.choice Ids.string
            (Grid.columnId "mark")
            { header = tx "Standpunkt" "Final mark"
            , options = markOptions
            , get =
                \r ->
                    if r.finalMark == "" then
                        Nothing

                    else
                        Just r.finalMark
            , set = \v r -> { r | finalMark = Maybe.withDefault "" v }
            }
            |> Grid.readOnlyWhen (\_ -> readOnly)
        , Grid.text (Grid.columnId "reason")
            { header = tx "Begrunnelse" "Reason", get = .reason, set = \v r -> { r | reason = v } }
            |> Grid.readOnlyWhen (\_ -> readOnly)
        , Grid.text (Grid.columnId "comment")
            { header = tx "Kommentar" "Comment", get = .comment, set = \v r -> { r | comment = v } }
            |> Grid.readOnlyWhen (\_ -> readOnly)
        ]
    ]


merged : Context -> Model -> List Row
merged context model =
    let
        edited =
            Grid.changes (attributes (Just context) model) model.grid
                |> List.map (\c -> ( c.id, c.after ))
                |> Dict.fromList
    in
    List.map (\r -> Dict.get r.studentId edited |> Maybe.withDefault r) model.rows


{-| Rows whose mark differs from the suggestion and has no reason.
-}
needReason : List Row -> List Row
needReason =
    List.filter (\r -> r.finalMark /= "" && r.finalMark /= r.suggestion && String.isEmpty (String.trim r.reason))


withoutMark : List Row -> List Row
withoutMark =
    List.filter (\r -> r.finalMark == "")


canSave : Context -> Model -> Bool
canSave context model =
    not (readOnlyOf context model)
        && not model.busy
        && isDirty model
        && Grid.canSave (attributes (Just context) model) model.grid
        && List.isEmpty (needReason (merged context model))


canSubmit : Context -> Model -> Bool
canSubmit context model =
    let
        rows =
            merged context model
    in
    not (readOnlyOf context model)
        && not model.busy
        && List.isEmpty (needReason rows)
        && List.isEmpty (withoutMark rows)
        && not (List.isEmpty rows)
        && Grid.canSave (attributes (Just context) model) model.grid



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        post path toMsg keys key body =
            Api.request
                { language = Context.language settings
                , method = path.method
                , path = "/api/sections/" ++ String.fromInt model.id ++ path.tail
                , key = key
                , body = body
                , decoder = Final.bookDecoder
                , toMsg = toMsg
                }

        failed failure =
            if String.isEmpty failure.message then
                text locale "Kunne ikke lagre." "Could not save."

            else
                String.join " " (failure.message :: List.take 1 (Dict.values failure.fields))

        unauthorized failure =
            if failure.status == 401 then
                Unauthorized

            else
                NoEffect

        startSave next =
            let
                ( key, keys ) =
                    Api.takeKey next.keys
            in
            ( { next | busy = True, failure = Nothing, keys = keys }
            , post { method = "PUT", tail = "/final-grades" }
                Saved
                keys
                key
                (Just (Encode.object [ ( "rows", Encode.list Final.encodeRow (merged context next) ) ]))
            , NoEffect
            )

        startSubmit next =
            let
                ( key, keys ) =
                    Api.takeKey next.keys
            in
            ( { next | busy = True, failure = Nothing, keys = keys }
            , post { method = "POST", tail = "/grades/submit" } Submitted keys key (Just (Encode.object []))
            , NoEffect
            )
    in
    case msg of
        Got result ->
            let
                ( remote, effect ) =
                    Ui.settle model.book result

                loaded =
                    Remote.toMaybe remote

                rows =
                    loaded |> Maybe.map startRows |> Maybe.withDefault model.rows

                defaulted =
                    loaded |> Maybe.map (\b -> List.any (\r -> r.finalMark == "" && r.suggestion /= "") b.rows && b.editable) |> Maybe.withDefault False
            in
            ( { model | book = remote, rows = rows, dirty = defaulted }, Cmd.none, effect )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.grid
            in
            ( { model | grid = grid }, Cmd.map GridMsg cmd, NoEffect )

        Retry ->
            ( { model | book = Remote.refresh model.book }, load context model.id, NoEffect )

        Dismiss ->
            ( { model | failure = Nothing }, Cmd.none, NoEffect )

        Save ->
            if canSave context model then
                startSave model

            else
                ( model, Cmd.none, NoEffect )

        Submit ->
            if canSubmit context model then
                if isDirty model then
                    startSave { model | submitAfterSave = True }

                else
                    startSubmit model

            else
                ( model, Cmd.none, NoEffect )

        Saved (Ok book) ->
            let
                done =
                    { model
                        | rows = startRows book
                        , book = Remote.Loaded book
                        , busy = False
                        , dirty = False
                        , keys = Api.settleKey (Ok book) model.keys
                    }

                settled =
                    { done | grid = Grid.accept (attributes (Just context) done) done.grid }
            in
            if model.submitAfterSave then
                startSubmit { settled | submitAfterSave = False }

            else
                ( settled, Cmd.none, Notice (text locale "Standpunkt lagret" "Final grades saved") "" )

        Saved (Err failure) ->
            ( { model | busy = False, submitAfterSave = False, keys = Api.settleKey (Err failure) model.keys, failure = Just (failed failure) }
            , if failure.status == 409 then
                load context model.id

              else
                Cmd.none
            , unauthorized failure
            )

        Submitted (Ok book) ->
            let
                done =
                    { model | rows = startRows book, book = Remote.Loaded book, busy = False, dirty = False, keys = Api.settleKey (Ok book) model.keys }
            in
            ( { done | grid = Grid.accept (attributes (Just context) done) done.grid }
            , Cmd.none
            , Notice (text locale "Levert til kontoret" "Submitted to the office") book.name
            )

        Submitted (Err failure) ->
            ( { model | busy = False, keys = Api.settleKey (Err failure) model.keys, failure = Just (failed failure) }
            , if failure.status == 409 then
                load context model.id

              else
                Cmd.none
            , unauthorized failure
            )



-- VIEW


machine : Locale.Locale -> String -> Machine.Machine String Event
machine locale current =
    let
        tr nb en =
            Locale.pick locale { nb = nb, en = en }
    in
    { states =
        [ { id = "open", label = tr "Åpen" "Open", terminal = False }
        , { id = "submitted", label = tr "Levert" "Submitted", terminal = False }
        , { id = "returned", label = tr "Returnert" "Returned", terminal = False }
        , { id = "approved", label = tr "Godkjent" "Approved", terminal = True }
        ]
    , transitions =
        [ { from = "open", to = "submitted", event = SubmitEvent, label = tr "Lever til kontoret" "Submit to the office" }
        , { from = "returned", to = "submitted", event = SubmitEvent, label = tr "Lever igjen" "Submit again" }
        , { from = "submitted", to = "approved", event = ApproveEvent, label = tr "Godkjenn" "Approve" }
        , { from = "submitted", to = "returned", event = ReturnEvent, label = tr "Returner" "Return" }
        ]
    , current = current
    }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        rows =
            merged context model

        status =
            gradeStatus model

        names list =
            list |> List.map .name |> String.join ", "

        reasonRows =
            needReason rows

        noMark =
            withoutMark rows

        why =
            tx "Ikke tilgjengelig her: godkjenning gjøres av kontoret." "Not available here: the office approves."
    in
    Layout.stack [ Layout.gap 3 ]
        [ Layout.row [ Layout.gap 3 ]
            [ Machine.view
                [ Machine.id "final-status"
                , Machine.settings settings
                , Machine.notAllowed ApproveEvent why
                , Machine.notAllowed ReturnEvent why
                ]
                (machine locale
                    (if status == "" then
                        "open"

                     else
                        status
                    )
                )
            ]
        , if status == "returned" && (Remote.toMaybe model.book |> Maybe.map (.gradeNote >> String.isEmpty >> not) |> Maybe.withDefault False) then
            Alert.view [ Alert.id "final-returned", Alert.tone Theme.Warning, Alert.settings settings ]
                (tx "Returnert av kontoret: " "Returned by the office: " ++ (Remote.toMaybe model.book |> Maybe.map .gradeNote |> Maybe.withDefault ""))

          else
            Html.text ""
        , case Remote.toMaybe model.book of
            Just b ->
                if readOnlyOf context model && not b.editable then
                    Alert.view [ Alert.id "final-readonly", Alert.tone Theme.Info, Alert.settings settings ]
                        (tx "Karakterene er levert til kontoret: standpunkt kan ikke endres før de er returnert." "The grades are with the office: final marks cannot change until they are returned.")

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , if List.isEmpty reasonRows then
            Html.text ""

          else
            Alert.view [ Alert.id "final-reasons", Alert.tone Theme.Warning, Alert.settings settings ]
                (tx "Standpunkt som avviker fra forslaget trenger en begrunnelse: " "A mark that differs from the suggestion needs a reason: " ++ names reasonRows)
        , if List.isEmpty noMark || readOnlyOf context model then
            Html.text ""

          else
            Alert.view [ Alert.id "final-missing", Alert.tone Theme.Info, Alert.settings settings ]
                (tx "Mangler standpunkt: " "No final mark yet: " ++ names noMark)
        , case model.failure of
            Just message ->
                Alert.view [ Alert.id "final-error", Alert.tone Theme.Danger, Alert.onDismiss Dismiss, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , if Context.can context "gradebook.write" then
            Layout.row [ Layout.gap 2 ]
                [ Button.view
                    [ Button.id "final-save"
                    , Button.secondary
                    , Button.disabled (not (canSave context model))
                    , Button.loading (model.busy && not model.submitAfterSave)
                    , Button.onClick Save
                    , Button.settings settings
                    ]
                    (tx "Lagre standpunkt" "Save final grades")
                , Button.view
                    [ Button.id "final-submit"
                    , Button.primary
                    , Button.disabled (not (canSubmit context model))
                    , Button.onClick Submit
                    , Button.settings settings
                    ]
                    (tx "Lever til kontoret" "Submit to the office")
                ]

          else
            Html.text ""
        , Html.p [ Html.Attributes.id "final-status-line", Html.Attributes.attribute "role" "status" ]
            [ Text.secondary
                (if isDirty model then
                    tx "Ulagrede endringer." "Unsaved changes."

                 else
                    tx "Ingen ulagrede endringer." "No unsaved changes."
                )
            ]
        , Grid.view GridMsg (attributes (Just context) model) model.grid
        ]
