module Page.InspectForm exposing (Exit(..), Model, Msg, init, isDirty, update, view)

{-| The inspection of a return (H31): per line where the goods go (restock and scrap are together all
units) and what the customer gets (replace or credit, together at most all units).
-}

import Api exposing (Failure)
import Api.Quality as Quality exposing (Return)
import Api.Records exposing (Outcome)
import Context exposing (Context)
import Copy.Quality as T
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Text as Text
import Klar.TextArea as TextArea


type alias RowFields =
    { id : Form.Field String
    , title : Form.Field String
    , quantity : Form.Field (Maybe Float)
    , restock : Form.Field (Maybe Float)
    , scrap : Form.Field (Maybe Float)
    , replace : Form.Field (Maybe Float)
    , credit : Form.Field (Maybe Float)
    }


type alias Row =
    { id : Maybe String, title : Maybe String, quantity : Maybe Float, restock : Float, scrap : Float, replace : Float, credit : Float }


type alias Fields =
    { lines : Form.Field (Form.Rows RowFields), reason : Form.Field String }


type alias Values =
    { lines : List Row, reason : String }


row : Form.Form () RowFields Row
row =
    let
        units english label key =
            Spec.number english |> Spec.label label |> Spec.serverKey key |> Spec.whole |> Spec.range 0 1000000 |> Spec.required
    in
    -- id, title and quantity are carried for the save and the rules, and not drawn as controls.
    Spec.define "line" RowFields Row
        |> Spec.with (Spec.text "Id" |> Spec.serverKey "id")
        |> Spec.with (Spec.text "Title")
        |> Spec.with (Spec.number "Quantity")
        |> Spec.with (units "Restock" T.restock "restock")
        |> Spec.with (units "Scrap" T.scrap "scrap")
        |> Spec.with (units "Replace" T.replace "replace")
        |> Spec.with (units "Credit" T.creditUnits "credit")
        |> Spec.checkFields
            (\locale f state ->
                let
                    sum a b =
                        Maybe.map2 (+) (Form.get a state) (Form.get b state)

                    all =
                        Form.get f.quantity state |> Maybe.withDefault 0
                in
                List.filterMap identity
                    [ sum f.restock f.scrap |> Maybe.andThen (\n -> if_ (n /= all) (Form.problem f.restock (T.restockAndScrap locale (round all))))
                    , sum f.replace f.credit |> Maybe.andThen (\n -> if_ (n > all) (Form.problem f.replace (T.replaceAndCredit locale (round all))))
                    ]
            )
        |> Spec.build


if_ : Bool -> a -> Maybe a
if_ yes value =
    if yes then
        Just value

    else
        Nothing


{-| Takes the locale only for the name of a row.
-- KLAR GAP: the `item` of Spec.rows has no `label` that follows the language, as a field has.
-}
form : Locale -> Form.Form () Fields Values
form locale =
    Spec.define "inspect" Fields Values
        |> Spec.with (Spec.rows { label = "Lines", item = T.lineItem locale } row |> Spec.label T.goods |> Spec.serverKey "lines")
        |> Spec.with (Spec.text "Evidence" |> Spec.label T.evidence |> Spec.serverKey "reason" |> Spec.required)
        |> Spec.build


fields : Fields
fields =
    Form.fields (form Locale.en)


type alias Model =
    { form : Form.State ()
    , id : String
    , revision : Int
    , pending : Maybe Submission.Ticket
    , key : String
    , sequence : Int
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved (Result Failure Outcome)
    | Cancel


type Exit
    = Stay
    | Done
    | Cancelled
    | Unauthenticated Failure


{-| Everything back to stock and everything credited is where the form starts.
-}
init : Locale -> String -> Return -> Model
init locale key return =
    { form =
        Form.init (form locale)
            |> Form.fillRows fields.lines
                (\line f ->
                    Form.set f.id line.id
                        >> Form.set f.title line.title
                        >> Form.set f.quantity (Just (toFloat line.quantity))
                        >> Form.set f.restock (Just (toFloat line.quantity))
                        >> Form.set f.scrap (Just 0)
                        >> Form.set f.replace (Just 0)
                        >> Form.set f.credit (Just (toFloat line.quantity))
                )
                return.lines
            |> Form.markClean
    , id = return.id
    , revision = return.revision
    , pending = Nothing
    , key = key
    , sequence = 0
    }


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Exit )
update ctx scope msg model =
    case msg of
        FormMsg inner ->
            Form.update (form ctx.locale) inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, Stay ))

        Cancel ->
            ( model, Cmd.none, Cancelled )

        Save ->
            let
                attempt =
                    Form.submit ctx.locale (form ctx.locale) model.form

                line l =
                    { id = Maybe.withDefault "" l.id, restock = round l.restock, scrap = round l.scrap, replace = round l.replace, credit = round l.credit }
            in
            case attempt.request of
                Just request ->
                    ( { model | form = attempt.state, pending = Just request.ticket }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Quality.dispose scope { key = model.key ++ "-" ++ String.fromInt model.sequence, id = model.id, revision = model.revision } { lines = List.map line request.values.lines, reason = request.values.reason } Saved
                        ]
                    , Stay
                    )

                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Stay )

        Saved result ->
            case model.pending of
                Nothing ->
                    ( model, Cmd.none, Stay )

                Just ticket ->
                    let
                        ( state, cmd ) =
                            Form.finish ticket (result |> Result.map (\_ -> T.decided ctx.locale) |> Result.mapError (Api.toSubmission ctx.locale)) (form ctx.locale) model.form
                    in
                    case result of
                        Ok _ ->
                            ( { model | form = Form.markClean state, pending = Nothing }, Cmd.map FormMsg cmd, Done )

                        Err failure ->
                            ( { model
                                | form = state
                                , pending = Nothing
                                , sequence =
                                    -- A lost answer keeps the command id, so Try again sends the same command.
                                    if failure.status == 0 then
                                        model.sequence

                                    else
                                        model.sequence + 1
                              }
                            , Cmd.map FormMsg cmd
                            , if failure.status == 401 then
                                Unauthenticated failure

                              else
                                Stay
                            )


view : Context -> (Msg -> msg) -> Model -> Html msg
view ctx toMsg model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        v =
            Form.bind locale (FormMsg >> toMsg) (form locale) model.form
    in
    Card.view [ Card.title (T.inspect locale), Card.id "return-inspect" ]
        [ FormLayout.view [ FormLayout.onSubmit (toMsg Save), FormLayout.ariaLabel (T.inspect locale), FormLayout.settings settings ]
            [ Text.paragraph (T.inspectIntro locale)
            , Form.summary v
            , Layout.stack [ Layout.gap 4 ] (List.map (lineView ctx v model) (Form.rowFields fields.lines model.form))
            , Form.textArea v fields.reason [ TextArea.rows 3 ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry (toMsg Save), FormLayout.settings settings ] (Form.submission model.form)
                , Button.view [ Button.primary, Button.id "inspect-save", Button.submit, Button.settings settings ] (T.decide locale)
                , Button.view [ Button.secondary, Button.id "inspect-cancel", Button.onClick (toMsg Cancel), Button.settings settings ] (T.cancel locale)
                ]
            ]
        ]


lineView : Context -> Form.View msg -> Model -> RowFields -> Html msg
lineView ctx v model f =
    let
        quantity =
            Form.get f.quantity model.form |> Maybe.withDefault 0 |> round
    in
    FormLayout.section (String.fromInt quantity ++ " × " ++ Form.get f.title model.form)
        ""
        [ Layout.grid [ Layout.minColumn 130, Layout.gap 4 ]
            [ Form.numberInput v f.restock []
            , Form.numberInput v f.scrap []
            , Form.numberInput v f.replace []
            , Form.numberInput v f.credit []
            ]
        ]
