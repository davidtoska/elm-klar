module Page.Entry exposing (Model, Msg, init, update, view)

{-| A journal entry: lines, status, the link to its reversal, the audit trail, and (for a
controller) the form that reverses it.
-}

import Api
import Api.Journal
import Copy.Legacy exposing (Key(..), statusBadge, t)
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Ui exposing (Effect(..))


type alias Fields =
    { date : Form.Field (Maybe Date.Date)
    , reason : Form.Field String
    }


type alias Values =
    { date : Date.Date
    , reason : String
    }


form : Form.Form () Fields Values
form =
    Spec.define "reverse" Fields Values
        |> Spec.with (Spec.date "Date" |> Spec.required)
        |> Spec.with (Spec.text "Reason" |> Spec.required |> Spec.rules [ Validate.maxLength 150 ])
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { id : Int
    , entry : Remote Api.Journal.Entry
    , table : Table.State Int
    , form : Form.State ()
    , keys : Api.Keys
    }


type Msg
    = GotEntry (Result Api.Failure Api.Journal.Entry)
    | Reload
    | TableMsg Table.Msg
    | FormMsg Form.Msg
    | Reverse
    | Reversed Submission.Ticket (Result Api.Failure Api.Journal.Entry)
    | NoOp


init : String -> Settings -> Int -> ( Model, Cmd Msg )
init seed settings id =
    ( { id = id
      , entry = Remote.NotAsked |> Remote.refresh
      , table = Table.init "entry-lines"
      , form =
            Form.init form
                |> (case Settings.today settings of
                        Just today ->
                            Form.set fields.date (Just today)

                        Nothing ->
                            identity
                   )
                |> Form.markClean
      , keys = Api.initKeys seed
      }
    , load id
    )


load : Int -> Cmd Msg
load id =
    Ui.get ("/api/journal/" ++ String.fromInt id) Api.Journal.entryDecoder GotEntry


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, NoEffect )

        GotEntry result ->
            let
                ( entry, effect ) =
                    Ui.settle model.entry result
            in
            ( { model | entry = entry }, Cmd.none, effect )

        Reload ->
            ( { model | entry = Remote.refresh model.entry }
            , Cmd.batch [ load model.id, Klar.focus "entry-body" NoOp ]
            , NoEffect
            )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect )

        Reverse ->
            let
                attempt =
                    Form.submit (Settings.locale settings) form model.form

                ( key, keys ) =
                    Api.takeKey model.keys

                send r =
                    Api.requestIn (Settings.locale settings)
                        { method = "POST"
                        , path = "/api/journal/" ++ String.fromInt model.id ++ "/reverse"
                        , key = key
                        , body =
                            Just
                                (Encode.object
                                    [ ( "date", Encode.string (Date.toIso r.values.date) )
                                    , ( "reason", Encode.string r.values.reason )
                                    ]
                                )
                        , decoder = Api.Journal.entryDecoder
                        , toMsg = Reversed r.ticket
                        }
            in
            ( { model | form = attempt.state, keys = keys }
            , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
            , NoEffect
            )

        Reversed ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> t settings TextSaved) |> Result.mapError Api.submissionError)
                        form
                        model.form

                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok reversal ->
                    ( { model | form = Form.markClean state, keys = keys }
                    , Cmd.map FormMsg cmd
                    , GoTo (Route.href (Route.JournalDetail reversal.id))
                    )

                Err failure ->
                    ( { model | form = state, keys = keys }
                    , Cmd.map FormMsg cmd
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )



-- VIEW


lineColumns : Settings -> List (Table.Column Api.Journal.EntryLine Msg)
lineColumns settings =
    [ Table.text (Table.columnId "account") (t settings ColAccount) (\l -> l.accountCode ++ " " ++ l.accountName) [ Table.minWidth 240, Table.unsortable, Table.cell (accountLink settings) ]
    , Table.text (Table.columnId "memo") (t settings ColMemo) .memo [ Table.minWidth 200, Table.unsortable ]
    , Table.money (Table.columnId "debit") (t settings ColDebit) .debit [ Table.unsortable, Table.footerSum ]
    , Table.money (Table.columnId "credit") (t settings ColCredit) .credit [ Table.unsortable, Table.footerSum ]
    ]


accountLink : Settings -> Api.Journal.EntryLine -> Html Msg
accountLink settings l =
    Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.AccountDetail l.accountId))) (l.accountCode ++ " " ++ l.accountName)


view : Settings -> List String -> Model -> Html Msg
view settings permissions model =
    let
        entry =
            Remote.toMaybe model.entry
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = entry |> Maybe.map .number |> Maybe.withDefault (t settings PageEntry)
            , subtitle = entry |> Maybe.map .memo |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Journal, t settings PageJournal )
            , actions = []
            , badges =
                case entry of
                    Just e ->
                        [ statusBadge settings e.status ]

                    Nothing ->
                        []
            }
        , Card.view [ Card.title (t settings Details), Card.headingLevel 2, Card.id "entry-body" ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (t settings TextLoading), RemoteView.settings settings ]
                model.entry
                (\e -> [ details settings e ])
            )
        , Card.view [ Card.title (t settings ColLines), Card.headingLevel 2 ]
            [ Table.view TableMsg
                [ Table.ariaLabel (t settings ColLines)
                , Table.settings settings
                , Table.columns (lineColumns settings)
                , Table.rowId Ids.int .id
                , Table.remote (Remote.map .lines model.entry)
                , Table.onRetry Reload
                ]
                model.table
            ]
        , case entry of
            Just e ->
                if Ui.roleOf permissions "journal.reverse" && e.status == "posted" && e.reversesId == Nothing && e.source == "manual" then
                    viewReverse settings model

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , Card.view [ Card.title (t settings AuditTrail), Card.headingLevel 2 ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (t settings TextLoading), RemoteView.settings settings ]
                model.entry
                (\e -> [ Ui.trail settings (t settings AuditTrail) e.trail ])
            )
        ]


details : Settings -> Api.Journal.Entry -> Html Msg
details settings e =
    let
        entryLink id number =
            Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.JournalDetail id))) number
    in
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
        ([ DescriptionList.text (t settings ColDate) (Ui.date settings e.date)
         , DescriptionList.text (t settings ColMemo) e.memo
         , DescriptionList.text (t settings ColCurrency)
            (if e.currency == "NOK" then
                e.currency

             else
                e.currency ++ " (" ++ rateText e.ratePpm ++ ")"
            )
         , DescriptionList.text (t settings ColTotal) (Ui.money settings e.total)
         , DescriptionList.text (t settings ColBaseTotal) (Ui.money settings e.baseTotal)
         , DescriptionList.text (t settings ColPeriod) e.period
         , DescriptionList.text (t settings ColSource) e.source
         , DescriptionList.text (t settings ColCreatedBy) e.createdBy
         ]
            ++ (case ( e.reversesId, e.reversedById ) of
                    ( Just id, _ ) ->
                        [ DescriptionList.html (t settings ReversesEntry) (entryLink id e.reversesNumber) ]

                    ( _, Just id ) ->
                        [ DescriptionList.html (t settings ReversedBy) (entryLink id e.reversedByNumber) ]

                    _ ->
                        []
               )
        )


rateText : Int -> String
rateText ppm =
    let
        whole =
            ppm // 1000000

        rest =
            String.padLeft 6 '0' (String.fromInt (modBy 1000000 ppm))
    in
    String.fromInt whole ++ "." ++ rest ++ " NOK"


viewReverse : Settings -> Model -> Html Msg
viewReverse settings model =
    Card.view [ Card.title (t settings ReverseEntry), Card.headingLevel 2, Card.id "entry-reverse" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (t settings ReverseHint)
            , Ui.formFrame settings
                { id = "reverse-form"
                , form = form
                , state = model.form
                , toMsg = FormMsg
                , onSave = Reverse
                , saveLabel = t settings ReverseEntry
                , cancel = Nothing
                , labels =
                    [ ( Form.domId fields.date, t settings ColDate )
                    , ( Form.domId fields.reason, t settings ColReason )
                    ]
                , body =
                    \bound f ->
                        [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                            [ Form.datePicker bound f.date [ DatePicker.label (t settings ColDate), DatePicker.settings settings ]
                            , Form.textInput bound f.reason [ TextInput.label (t settings ColReason), TextInput.settings settings ]
                            ]
                        ]
                }
            ]
        ]
