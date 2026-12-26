module Page.ReportCard exposing (Model, Msg, init, overlays, update, view)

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
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Ids as Ids
import Klar.InlineEdit as InlineEdit
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.NoAccess as NoAccess
import Page.Reissue as Reissue
import Plural
import Route
import RouteTitle
import Scoring
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , card : Remote Card
    , version : Int
    , comment : InlineEdit.State
    , table : Table.State Int
    , failure : Maybe String
    , keys : Api.Keys
    , reissue : Reissue.Model
    }


type Msg
    = Got (Result Api.Failure Card)
    | CommentMsg InlineEdit.Msg
    | Saved String (Result Api.Failure Int)
    | TableMsg Table.Msg
    | Dismiss
    | OpenReissue
    | ReissueMsg Reissue.Msg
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
      , reissue = Reissue.init nonce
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
            , Notice (text locale "Kommentaren er lagret" "Comment saved") (model.card |> Remote.toMaybe |> Maybe.map .studentName |> Maybe.withDefault "")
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
                            Api.reason locale failure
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

        OpenReissue ->
            Reissue.open "card-reissue" model.reissue |> (\( reissue, cmd ) -> ( { model | reissue = reissue }, Cmd.map ReissueMsg cmd, NoEffect ))

        ReissueMsg inner ->
            case Remote.toMaybe model.card of
                Just card ->
                    Reissue.update context card inner model.reissue
                        |> (\( reissue, cmd, ( effect, changed ) ) ->
                                if changed then
                                    ( { model | reissue = reissue, card = Remote.refresh model.card }, Cmd.batch [ Cmd.map ReissueMsg cmd, load context model.id ], effect )

                                else
                                    ( { model | reissue = reissue }, Cmd.map ReissueMsg cmd, effect )
                           )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Dismiss ->
            ( { model | failure = Nothing }, Cmd.none, NoEffect )

        Retry ->
            ( { model | card = Remote.refresh model.card }, load context model.id, NoEffect )


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays context model =
    case Remote.toMaybe model.card of
        Just card ->
            [ Overlay.map ReissueMsg (Reissue.overlay context card model.reissue) ]

        Nothing ->
            []


view : Context -> Model -> Html Msg
view context model =
    NoAccess.recordOr context model.card viewCard model


viewCard : Context -> Model -> Html Msg
viewCard context model =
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
            , Table.text (Table.columnId "percent") (tx "Prosent" "Percent") (.percentBp >> Scoring.percentText locale) [ Table.alignRight, Table.width 100 ]
            , Table.text (Table.columnId "mark") (tx "Karakter" "Mark") .mark [ Table.alignRight, Table.width 100 ]
            , Table.int (Table.columnId "credits") (tx "Poeng" "Credits") .credits [ Table.alignRight, Table.width 90 ]
            , Table.text (Table.columnId "comment") (tx "Kommentar" "Comment") .comment [ Table.minWidth 200 ]
            ]

        title =
            model.card |> Remote.toMaybe |> Maybe.map (\c -> c.studentName ++ ", " ++ c.term) |> Maybe.withDefault (RouteTitle.title locale (Route.ReportCard model.id))
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = title
            , subtitle = tx "Vitnemålet er en kopi: senere endringer i fag eller lærere endrer det ikke." "The card is a copy: later changes to courses or teachers do not alter it."
            , back = Just ( Route.href Route.ReportCards, tx "Vitnemål" "Report cards" )
            , actions =
                [ Button.view
                    [ Button.secondary
                    , Button.href (Link.internal (Route.href (Route.PrintReportCard model.id)))
                    , Button.newTab
                    , Button.id "card-print"
                    , Button.settings settings
                    ]
                    (tx "Skriv ut" "Print")
                ]
                    ++ (if canReissue context model then
                            [ Button.view [ Button.secondary, Button.id "card-reissue", Button.onClick OpenReissue, Button.settings settings ] (tx "Rett og utsted på nytt" "Correct and reissue") ]

                        else
                            []
                       )
            , badges = []
            }
        , case model.failure of
            Just message ->
                Alert.view [ Alert.id "card-error", Alert.tone Theme.Danger, Alert.onDismiss Dismiss, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , case Remote.toMaybe model.card of
            Just c ->
                history settings c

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
                        (String.join ", "
                            [ Plural.count locale c.days { nb = ( "dag", "dager" ), en = ( "day", "days" ) }
                            , Plural.count locale c.absentLessons { nb = ( "time udokumentert", "timer udokumentert" ), en = ( "lesson undocumented", "lessons undocumented" ) }
                            , Plural.count locale c.excusedLessons { nb = ( "time dokumentert", "timer dokumentert" ), en = ( "lesson documented", "lessons documented" ) }
                            ]
                        )
                    ]

            Nothing ->
                Html.text ""
        , Table.view TableMsg
            [ Table.ariaLabel (tx "Fag og karakterer" "Courses and marks")
            , Table.settings settings
            , Table.columns columns
            , Table.rowId Ids.int .id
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


{-| A corrected card says when and why, and links to the one it replaced; a replaced one links on.
-}
history : Settings.Settings -> Card -> Html Msg
history settings c =
    let
        tx nb en =
            text (Settings.locale settings) nb en
    in
    case ( c.supersededBy, c.correctedOn ) of
        ( Just next, _ ) ->
            Layout.stack [ Layout.gap 1 ]
                [ Alert.view [ Alert.id "card-superseded", Alert.tone Theme.Warning, Alert.settings settings ] (tx "Dette vitnemålet er erstattet av et rettet. Foresatte ser det nye." "This card is replaced by a corrected one. Guardians see the new card.")
                , Layout.row [] [ ListKit.link settings (Route.ReportCard next) (tx "Åpne det rettede vitnemålet" "Open the corrected card") ]
                ]

        ( Nothing, Just day ) ->
            Layout.stack [ Layout.gap 1 ]
                (Alert.view [ Alert.id "card-corrected", Alert.settings settings ] (tx "Rettet " "Corrected on " ++ Ui.date settings day ++ ": " ++ c.reissueReason)
                    :: (case c.replaces of
                            Just old ->
                                [ Layout.row [] [ ListKit.link settings (Route.ReportCard old) (tx "Se vitnemålet det erstatter" "See the card it replaces") ] ]

                            Nothing ->
                                []
                       )
                )

        _ ->
            Html.text ""


canReissue : Context -> Model -> Bool
canReissue context model =
    Context.can context "reportcard.publish"
        && (model.card |> Remote.toMaybe |> Maybe.map (\c -> c.status == "published" && c.supersededBy == Nothing) |> Maybe.withDefault False)


hash : String -> Int
hash code =
    String.foldl (\ch acc -> acc * 31 + Char.toCode ch) 7 code
