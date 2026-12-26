module Page.PortalAbsence exposing (Model, Msg, init, update, view)

{-| Screen 27, "Report absence": a guardian tells the school that a child is away, today or up to
five days ahead, for at most five days. The server turns it into an absence notice with source
`guardian`; registers already taken change to excused.
-}

import Api
import Api.Portal as Portal exposing (Child)
import Context exposing (Context)
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.DateRangePicker as DateRangePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.Validate as Validate
import Plural
import Ui exposing (Effect(..))


type alias Fields =
    { child : Form.Field (Maybe Int)
    , period : Form.Field (Maybe ( Date, Date ))
    , reason : Form.Field (Maybe String)
    , text : Form.Field String
    }


type alias Values =
    { child : Int
    , period : ( Date, Date )
    , reason : String
    , text : Maybe String
    }


type alias Model =
    { children : Remote (List Child)
    , form : Form.State ()
    , keys : Api.Keys
    , reported : Maybe Int
    , wanted : Maybe Int
    }


type Msg
    = GotChildren (Result Api.Failure (List Child))
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Portal.AbsenceNotice)
    | Retry


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    Spec.define "portal-absence" Fields Values
        |> Spec.with (Spec.choice Ids.int "child" |> Spec.label (say "Barn" "Child") |> Spec.required |> Spec.serverKey "childId")
        |> Spec.with (Spec.dateRange "period" |> Spec.label (say "Dager" "Days") |> Spec.required |> Spec.serverKey "from")
        |> Spec.with (Spec.choice Ids.string "reason" |> Spec.label (say "Grunn" "Reason") |> Spec.required |> Spec.serverKey "reason")
        |> Spec.with (Spec.text "text" |> Spec.label (say "Merknad" "Remark") |> Spec.rules [ Validate.maxLength 500 ] |> Spec.serverKey "text")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


reasons : List String
reasons =
    [ "illness", "appointment", "family", "other" ]


{-| `wanted` is the child whose page the person came from.
-}
init : Context -> String -> Maybe Int -> ( Model, Cmd Msg )
init context nonce wanted =
    ( { children = Remote.Loading, form = Form.init form |> Form.markClean, keys = Api.initKeys nonce, reported = Nothing, wanted = wanted }
    , load context
    )


load : Context -> Cmd Msg
load context =
    Ui.get context.settings "/api/portal/children" Portal.childrenDecoder GotChildren


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotChildren result ->
            let
                ( children, effect ) =
                    Ui.settle model.children result

                mine =
                    Remote.toMaybe children |> Maybe.withDefault [] |> List.map .id

                chosen =
                    case model.wanted |> Maybe.map (\id -> List.member id mine) of
                        Just True ->
                            model.wanted

                        _ ->
                            List.head mine
            in
            ( { model | children = children, form = Form.set fields.child chosen model.form |> Form.markClean }, Cmd.none, effect )

        Retry ->
            ( { model | children = Remote.refresh model.children }, load context, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale context.settings) form model.form

                ( key, keys ) =
                    Api.takeKey model.keys

                write r =
                    Api.request
                        { language = Context.language context.settings
                        , method = "POST"
                        , path = "/api/portal/children/" ++ String.fromInt r.values.child ++ "/absence"
                        , key = key
                        , body = Just (encode r.values)
                        , decoder = Portal.noticeDecoder
                        , toMsg = Saved r.ticket
                        }
            in
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | form = attempt.state, keys = keys, reported = Nothing }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map write attempt.request |> Maybe.withDefault Cmd.none ]
                , NoEffect
                )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.submissionError) form model.form

                settled =
                    { model | form = state, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok saved ->
                    -- an empty form: the next press is a new report and never the same one again
                    ( { settled
                        | form = Form.init form |> Form.set fields.child (Form.get fields.child model.form) |> Form.markClean
                        , reported = Just saved.marksChanged
                      }
                    , Cmd.map FormMsg cmd
                    , NoEffect
                    )

                Err failure ->
                    ( settled
                    , Cmd.map FormMsg cmd
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )


encode : Values -> Encode.Value
encode v =
    Encode.object
        [ ( "from", Encode.string (Date.toIso (Tuple.first v.period)) )
        , ( "to", Encode.string (Date.toIso (Tuple.second v.period)) )
        , ( "reason", Encode.string v.reason )
        , ( "text", Encode.string (Maybe.withDefault "" v.text) )
        ]


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


reasonName : Locale -> String -> String
reasonName locale reason =
    case reason of
        "illness" ->
            say "Sykdom" "Illness" locale

        "appointment" ->
            say "Avtale" "Appointment" locale

        "family" ->
            say "Familie" "Family" locale

        _ ->
            say "Annet" "Other" locale


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg form model.form

        today =
            Settings.today settings

        options =
            Remote.map (List.map (\c -> Select.option c.id (c.firstName ++ " " ++ c.lastName))) model.children

        limits =
            case today of
                Just d ->
                    [ DateRangePicker.min d, DateRangePicker.max (Date.addDays 9 d) ]

                Nothing ->
                    []
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = say "Meld fravær" "Report absence" locale
            , subtitle = say "Si fra til skolen at barnet er borte, i dag eller opptil fem dager frem." "Tell the school that your child is away, today or up to five days ahead." locale
            , back = Nothing
            , actions = []
            , badges = []
            }
        , case model.reported of
            Just changed ->
                Alert.view [ Alert.tone Theme.Success, Alert.id "absence-reported", Alert.polite, Alert.settings settings ]
                    (say "Fraværet er meldt til skolen." "The school has your report." locale
                        ++ (if changed == 0 then
                                ""

                            else
                                " "
                                    ++ Plural.count locale
                                        changed
                                        { nb = ( "ført liste er oppdatert.", "førte lister er oppdatert." )
                                        , en = ( "register already taken was updated.", "registers already taken were updated." )
                                        }
                           )
                    )

            Nothing ->
                Html.text ""
        , Card.view [ Card.title (say "Fraværsmelding" "Absence report" locale), Card.headingLevel 2 ]
            [ case model.children of
                Remote.Loaded [] ->
                    Text.secondary (say "Ingen barn er koblet til kontoen din." "No children are linked to your account." locale)

                _ ->
                    FormLayout.view
                        [ FormLayout.id "portal-absence-form", FormLayout.onSubmit Save, FormLayout.saving (saving model), FormLayout.settings settings ]
                        [ FormLayout.requiredNote [ FormLayout.settings settings ]
                        , Form.summary bound
                        , Form.select bound fields.child options [ Select.onRetry Retry, Select.settings settings ]
                        , Form.dateRangePicker bound fields.period (DateRangePicker.maxRangeDays 5 :: DateRangePicker.settings settings :: limits)
                        , Form.select bound fields.reason (Remote.Loaded (List.map (\r -> Select.option r (reasonName locale r)) reasons)) [ Select.settings settings ]
                        , Form.textArea bound fields.text [ TextArea.settings settings ]
                        , FormLayout.actions
                            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
                            , Layout.spacer
                            , Button.view [ Button.primary, Button.submit, Button.loading (saving model), Button.id "portal-absence-save", Button.settings settings ]
                                (say "Meld fravær" "Report absence" locale)
                            ]
                        ]
            ]
        ]
