module Page.SectionStatus exposing (Model, Msg, Outcome, hasEnded, init, overlay, put, takesStudents, update, view)

{-| The status card of a section: the `StateMachine`, and the question before the two steps that have
no way back. Closing and cancelling carry more with them than the word says (the waiting list, the
roster, the lessons), so the question names it with the numbers of this section. The server does the
rest in one write (`server/section_status.go`).
-}

import Api
import Api.Sections exposing (Section)
import Context exposing (Context)
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Settings as Settings
import Klar.StateMachine as Machine
import Klar.Theme as Theme
import Page.SectionParts exposing (machine, say)
import Plural
import Ui exposing (Effect(..))


type alias Model =
    { dialog : ConfirmDialog.State
    , asking : String
    , failure : Maybe String
    , keys : Api.Keys
    }


type Msg
    = Step String
    | DialogMsg ConfirmDialog.Msg
    | Confirm
    | Keep
    | Saved String (Result Api.Failure Section)
    | Focused


{-| `section` is the section as the server saved it; `reload` asks the page to read everything again.
-}
type alias Outcome =
    { model : Model, cmd : Cmd Msg, effect : Effect, section : Maybe Section, reload : Bool }


init : String -> Model
init nonce =
    { dialog = ConfirmDialog.init "section-status-dialog"
    , asking = ""
    , failure = Nothing
    , keys = Api.initKeys (nonce ++ "s")
    }


{-| Closed and cancelled have no way back.
-}
hasEnded : Section -> Bool
hasEnded s =
    s.status == "closed" || s.status == "cancelled"


{-| The rule of the server for adding students: a planned or open section of a planned or open term.
-}
takesStudents : Section -> Bool
takesStudents s =
    not (hasEnded s) && (s.termStatus == "planned" || s.termStatus == "open")


{-| Save the capacity and the status of a section, which are one write.
-}
put : Context -> String -> Section -> Int -> String -> (Result Api.Failure Section -> msg) -> Cmd msg
put context key s capacity status toMsg =
    Api.request
        { language = Context.language context.settings
        , method = "PUT"
        , path = "/api/sections/" ++ String.fromInt s.id
        , key = key
        , body = Just (Encode.object [ ( "version", Encode.int s.version ), ( "capacity", Encode.int capacity ), ( "status", Encode.string status ) ])
        , decoder = Api.Sections.sectionDecoder
        , toMsg = toMsg
        }


update : Context -> Msg -> Maybe Section -> Model -> Outcome
update context msg section model =
    let
        locale =
            Settings.locale context.settings

        quiet ( next, cmd ) =
            Outcome next cmd NoEffect Nothing False

        send status s =
            let
                ( key, keys ) =
                    Api.takeKey model.keys
            in
            ( { model | keys = keys, failure = Nothing }, put context key s s.capacity status (Saved status) )
    in
    case msg of
        Step status ->
            case section of
                Just s ->
                    if status == "open" then
                        quiet (send status s)

                    else
                        let
                            ( dialog, cmd ) =
                                ConfirmDialog.open (Machine.eventId cardId status (machine locale s)) model.dialog
                        in
                        quiet ( { model | dialog = dialog, asking = status, failure = Nothing }, Cmd.map DialogMsg cmd )

                Nothing ->
                    quiet ( model, Cmd.none )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            quiet ( { model | dialog = dialog }, Cmd.map DialogMsg cmd )

        Keep ->
            if ConfirmDialog.isBusy model.dialog then
                quiet ( model, Cmd.none )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.dialog
                in
                quiet ( { model | dialog = dialog }, Cmd.map DialogMsg cmd )

        Confirm ->
            case ( ConfirmDialog.isBusy model.dialog, section ) of
                ( False, Just s ) ->
                    let
                        ( next, cmd ) =
                            send model.asking s
                    in
                    quiet ( { next | dialog = ConfirmDialog.setBusy model.dialog }, cmd )

                _ ->
                    quiet ( model, Cmd.none )

        Saved status result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Ok s ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dialog
                    in
                    { model = { settled | dialog = dialog }

                    -- the button that opened the question is gone with the step
                    , cmd = Cmd.batch [ Cmd.map DialogMsg cmd, Klar.focus cardId Focused ]
                    , effect = Notice (doneText locale status) s.name
                    , section = Just s
                    , reload = True
                    }

                Err failure ->
                    { model =
                        if ConfirmDialog.isOpen model.dialog then
                            { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) model.dialog }

                        else
                            { settled | failure = Just (Api.reason (Settings.locale context.settings) failure) }
                    , cmd = Cmd.none
                    , effect =
                        if failure.status == 401 then
                            Unauthorized

                        else
                            NoEffect
                    , section = Nothing
                    , reload = True
                    }

        Focused ->
            quiet ( model, Cmd.none )


cardId : String
cardId =
    "section-status"


doneText : Locale -> String -> String
doneText locale status =
    case status of
        "open" ->
            say "Gruppen er åpnet" "Section opened" locale

        "closed" ->
            say "Gruppen er avsluttet" "Section closed" locale

        _ ->
            say "Gruppen er avlyst" "Section cancelled" locale


view : Context -> Section -> Model -> Html Msg
view context s model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Card.view [ Card.title "Status", Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Machine.view
                (Machine.settings settings
                    :: Machine.id cardId
                    :: (if Context.can context "section.write" && s.termStatus /= "closed" then
                            [ Machine.onTransition Step ]

                        else
                            []
                       )
                )
                (machine locale s)
            , case model.failure of
                Just message ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] message

                Nothing ->
                    Html.text ""
            ]
        ]


{-| "Cancel English 11-1?" with what happens to the students, the waiting list and the lessons.
-}
overlay : Context -> Maybe Section -> Model -> Overlay Msg
overlay context section model =
    let
        locale =
            Settings.locale context.settings

        name =
            section |> Maybe.map .name |> Maybe.withDefault ""

        cancels =
            model.asking == "cancelled"
    in
    ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone
            (if cancels then
                Theme.Danger

             else
                Theme.Warning
            )
        , ConfirmDialog.message
            (if cancels then
                say "En avlyst gruppe kan ikke åpnes igjen." "A cancelled section cannot be opened again." locale

             else
                say "En avsluttet gruppe kan ikke åpnes igjen. Den tar ikke imot flere elever, og antall plasser kan ikke endres."
                    "A closed section cannot be opened again. It takes no more students, and its capacity cannot change."
                    locale
            )
        , ConfirmDialog.consequences (section |> Maybe.map (consequences locale cancels) |> Maybe.withDefault [])
        , ConfirmDialog.confirmLabel
            (if cancels then
                say "Avlys gruppen" "Cancel section" locale

             else
                say "Avslutt gruppen" "Close section" locale
            )
        , ConfirmDialog.cancelLabel (say "Behold gruppen" "Keep the section" locale)
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel Keep
        , ConfirmDialog.settings context.settings
        ]
        model.dialog
        ((if cancels then
            say "Avlyse " "Cancel " locale

          else
            say "Avslutte " "Close " locale
         )
            ++ name
            ++ "?"
        )


consequences : Locale -> Bool -> Section -> List String
consequences locale cancels s =
    let
        line holds n words =
            if holds && n > 0 then
                Just (Plural.count locale n words)

            else
                Nothing
    in
    List.filterMap identity
        [ line cancels
            s.enrolled
            { nb = ( "elev tas av elevlisten og får blokken ledig.", "elever tas av elevlisten og får blokken ledig." )
            , en = ( "student is taken off the roster and gets the block free.", "students are taken off the roster and get the block free." )
            }
        , line (not cancels)
            s.enrolled
            { nb = ( "elev blir stående på elevlisten, og timene blir stående i timeplanen.", "elever blir stående på elevlisten, og timene blir stående i timeplanen." )
            , en = ( "student stays on the roster, and the lessons stay in the timetable.", "students stay on the roster, and the lessons stay in the timetable." )
            }
        , line True
            s.waiting
            { nb = ( "elev på ventelisten mister plassen i køen.", "elever på ventelisten mister plassen i køen." )
            , en = ( "student on the waiting list loses the place in the queue.", "students on the waiting list lose their places in the queue." )
            }
        , line cancels
            s.openLessons
            { nb = ( "time uten ført fravær avlyses i timeplanen. Timer med ført fravær blir stående.", "timer uten ført fravær avlyses i timeplanen. Timer med ført fravær blir stående." )
            , en = ( "lesson without a register is cancelled in the timetable. Lessons with a register stay.", "lessons without a register are cancelled in the timetable. Lessons with a register stay." )
            }
        , if cancels && s.termStatus == "grading" then
            Just (say "Karakterene i gruppen kommer ikke med på noe vitnemål." "Marks given in the section go on no report card." locale)

          else
            Nothing
        ]
