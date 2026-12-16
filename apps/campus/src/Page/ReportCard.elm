module Page.ReportCard exposing (Model, Msg, init, update, view)

{-| Screen 24, one report card: the snapshot of a term (courses with percent, mark, credits and the
teacher's comment), the absence in days and lessons, and the homeroom comment as `InlineEdit` while
the card is a draft. Print opens the print route in a new tab.
-}

import Api
import Api.ReportCards as Data exposing (Card)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes as Attributes
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.DescriptionList as DescriptionList
import Klar.Ids as Ids
import Klar.InlineEdit as InlineEdit
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , card : Remote Card
    , version : Int
    , comment : InlineEdit.State
    , table : Table.State Int
    , failure : Maybe String
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure Card)
    | CommentMsg InlineEdit.Msg
    | Saved String (Result Api.Failure Int)
    | TableMsg Table.Msg
    | Dismiss
    | Retry


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , card = Remote.Loading
      , version = 0
      , comment = InlineEdit.init "card-comment" ""
      , table = Table.init "card-lines"
      , failure = Nothing
      , keys = Api.initKeys nonce
      }
    , load context id
    )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/report-cards/" ++ String.fromInt id) Data.cardDecoder Got


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    case msg of
        Got result ->
            let
                ( card, effect ) =
                    Ui.settle model.card result
            in
            case Remote.toMaybe card of
                Just c ->
                    ( { model | card = card, version = c.version, comment = InlineEdit.setValue c.homeroomComment model.comment }, Cmd.none, effect )

                Nothing ->
                    ( { model | card = card }, Cmd.none, effect )

        CommentMsg inner ->
            let
                ( comment, cmd ) =
                    InlineEdit.update inner model.comment

                starts =
                    InlineEdit.isSaving comment && not (InlineEdit.isSaving model.comment)
            in
            case ( starts, InlineEdit.pending comment ) of
                ( True, Just value ) ->
                    let
                        ( key, keys ) =
                            Api.takeKey model.keys
                    in
                    ( { model | comment = comment, keys = keys, failure = Nothing }
                    , Cmd.batch
                        [ Cmd.map CommentMsg cmd
                        , Api.request
                            { language = Context.language settings
                            , method = "PUT"
                            , path = "/api/report-cards/" ++ String.fromInt model.id
                            , key = key
                            , body = Just (Encode.object [ ( "homeroomComment", Encode.string value ), ( "version", Encode.int model.version ) ])
                            , decoder = Decode.field "version" Decode.int
                            , toMsg = Saved value
                            }
                        ]
                    , NoEffect
                    )

                _ ->
                    ( { model | comment = comment }, Cmd.map CommentMsg cmd, NoEffect )

        Saved value (Ok version) ->
            ( { model
                | comment = InlineEdit.saved model.comment
                , version = version
                , keys = Api.settleKey (Ok version) model.keys
                , card = Remote.map (\c -> { c | homeroomComment = value }) model.card
              }
            , Cmd.none
            , Notice "card-saved" (text locale "Kommentaren er lagret" "Comment saved")
            )

        Saved _ (Err failure) ->
            ( { model
                | comment = InlineEdit.failed (Api.toProblem failure) model.comment
                , keys = Api.settleKey (Err failure) model.keys
                , failure =
                    Just
                        (if String.isEmpty failure.message then
                            text locale "Kunne ikke lagre." "Could not save."

                         else
                            failure.message
                        )
              }
            , if failure.status == 409 then
                load context model.id

              else
                Cmd.none
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        Dismiss ->
            ( { model | failure = Nothing }, Cmd.none, NoEffect )

        Retry ->
            ( { model | card = Remote.refresh model.card }, load context model.id, NoEffect )


percentText : Maybe Int -> String
percentText bp =
    case bp of
        Just v ->
            String.fromFloat (toFloat (round (toFloat v / 10)) / 10) ++ " %"

        Nothing ->
            ""


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        columns =
            [ Table.text (Table.columnId "course") (tx "Fag" "Course") .courseTitle [ Table.minWidth 200 ]
            , Table.text (Table.columnId "teacher") (tx "Lærer" "Teacher") .teacherName [ Table.width 160 ]
            , Table.text (Table.columnId "percent") (tx "Prosent" "Percent") (.percentBp >> percentText) [ Table.alignRight, Table.width 100 ]
            , Table.text (Table.columnId "mark") (tx "Karakter" "Mark") .mark [ Table.alignRight, Table.width 100 ]
            , Table.int (Table.columnId "credits") (tx "Poeng" "Credits") .credits [ Table.alignRight, Table.width 90 ]
            , Table.text (Table.columnId "comment") (tx "Kommentar" "Comment") .comment [ Table.minWidth 200 ]
            ]

        title =
            model.card |> Remote.toMaybe |> Maybe.map (\c -> c.studentName ++ ", " ++ c.term) |> Maybe.withDefault (Route.title locale (Route.ReportCard model.id))
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = title
            , subtitle = tx "Vitnemålet er en kopi: senere endringer i fag eller lærere endrer det ikke." "The card is a copy: later changes to courses or teachers do not alter it."
            , back = Just ( Route.href Route.ReportCards, tx "Vitnemål" "Report cards" )
            , actions =
                [ Html.a
                    [ Attributes.href (Route.href (Route.PrintReportCard model.id))
                    , Attributes.target "_blank"
                    , Attributes.rel "noopener"
                    , Attributes.id "card-print"
                    ]
                    [ Html.text (tx "Skriv ut" "Print") ]
                ]
            , badges = []
            }
        , case model.failure of
            Just message ->
                Alert.view [ Alert.id "card-error", Alert.tone Theme.Danger, Alert.onDismiss Dismiss, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , case Remote.toMaybe model.card of
            Just c ->
                DescriptionList.view [ DescriptionList.settings settings ]
                    [ DescriptionList.text (tx "Elev" "Student") (c.studentName ++ " (" ++ c.number ++ ")")
                    , DescriptionList.text (tx "Klasse" "Group") c.group
                    , DescriptionList.text (tx "Status" "Status")
                        (if c.status == "published" then
                            tx "Utstedt" "Published"

                         else
                            tx "Kladd" "Draft"
                        )
                    , DescriptionList.text (tx "Fravær" "Absence")
                        (String.fromInt c.days ++ tx " dager, " " days, " ++ String.fromInt c.absentLessons ++ tx " timer ugyldig, " " lessons undocumented, " ++ String.fromInt c.excusedLessons ++ tx " timer gyldig" " lessons documented")
                    ]

            Nothing ->
                Html.text ""
        , Table.view TableMsg
            [ Table.ariaLabel (tx "Fag og karakterer" "Courses and marks")
            , Table.settings settings
            , Table.columns columns
            , Table.rowId Ids.int (.courseCode >> hash)
            , Table.remote (Remote.map .lines model.card)
            , Table.onRetry Retry
            ]
            model.table
        , Layout.stack [ Layout.gap 1 ]
            [ Text.secondary (tx "Kommentar fra kontaktlæreren" "Homeroom teacher's comment")
            , case Remote.toMaybe model.card of
                Just c ->
                    if c.status == "draft" then
                        InlineEdit.view CommentMsg
                            [ InlineEdit.ariaLabel (tx "Kommentar fra kontaktlæreren" "Homeroom comment")
                            , InlineEdit.multiline
                            , InlineEdit.maxLength 600
                            , InlineEdit.placeholder (tx "Skriv en kommentar" "Write a comment")
                            , InlineEdit.emptyText (tx "Ingen kommentar ennå" "No comment yet")
                            , InlineEdit.settings settings
                            ]
                            model.comment

                    else
                        Html.p [ Attributes.id "card-comment-text" ]
                            [ Html.text
                                (if String.isEmpty c.homeroomComment then
                                    tx "Ingen kommentar" "No comment"

                                 else
                                    c.homeroomComment
                                )
                            ]

                Nothing ->
                    Html.text ""
            ]
        ]


hash : String -> Int
hash code =
    String.foldl (\ch acc -> acc * 31 + Char.toCode ch) 7 code
