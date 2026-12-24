module Page.Gallery.FormModel.UserName exposing (Model, Msg, code, init, update, view)

{-| Gallery: a question to the server while the user types (`Form.awaiting`,
`Form.answered`). A sign-up with a user name that must be free. The "server" is a
pause of 800 ms that refuses a few names; the answer carries the name it was
about, so an answer about text the user has since changed is dropped by the form.
Pressing Create account while a question is open is refused by the form; the
page remembers the press and creates the account when a free answer comes.
-}

import Html exposing (Html)
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Text as Text
import Klar.Validate as Validate
import Process
import Task


type alias Fields =
    { userName : Form.Field String
    , email : Form.Field String
    }


type alias Account =
    { userName : String
    , email : String
    }


form : Form.Form () Fields Account
form =
    Spec.define "sign-up" Fields Account
        |> Spec.with
            (Spec.text "User name"
                |> Spec.required
                |> Spec.rules [ Validate.minLength 3, Validate.maxLength 30 ]
                |> Spec.hint (\_ -> "At least 3 characters. Try admin, orders or aurora.")
            )
        |> Spec.with (Spec.text "Email" |> Spec.required |> Spec.rules [ Validate.email ])
        |> Spec.build


f : Fields
f =
    Form.fields form


type alias Model =
    { form : Form.State ()
    , saveWanted : Bool
    , saved : Maybe Account
    }


type Msg
    = FormMsg Form.Msg
    | NameAnswered String Bool
    | Save


init : Model
init =
    { form = Form.init form, saveWanted = False, saved = Nothing }


{-| Stands in for the request to the server: is this name free?
-}
askName : String -> Cmd Msg
askName name =
    Process.sleep 800
        |> Task.perform (\_ -> NameAnswered name (not (List.member (String.toLower name) [ "admin", "orders", "aurora" ])))


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                name =
                    String.trim (Form.get f.userName state)
            in
            if name /= String.trim (Form.get f.userName model.form) && String.length name >= 3 then
                ( { model | form = Form.awaiting f.userName state, saveWanted = False }
                , Cmd.batch [ Cmd.map FormMsg cmd, askName name ]
                )

            else
                ( { model | form = state }, Cmd.map FormMsg cmd )

        NameAnswered name True ->
            let
                answered =
                    { model | form = Form.answered f.userName name (Ok ()) model.form }
            in
            if model.saveWanted then
                update Save { answered | saveWanted = False }

            else
                ( answered, Cmd.none )

        NameAnswered name False ->
            ( { model | form = Form.answered f.userName name (Err "This user name is taken.") model.form, saveWanted = False }
            , Cmd.none
            )

        Save ->
            case Form.toValues Locale.default form model.form of
                Ok account ->
                    ( { model | form = Form.markClean model.form, saved = Just account, saveWanted = False }, Cmd.none )

                Err _ ->
                    Form.reveal form model.form |> Tuple.mapBoth (\s -> { model | form = s, saveWanted = True }) (Cmd.map FormMsg)


view : Locale -> Model -> Html Msg
view locale model =
    let
        v =
            Form.bind locale FormMsg form model.form
    in
    Layout.stack [ Layout.gap 3 ]
        [ FormLayout.view [ FormLayout.id "sign-up", FormLayout.onSubmit Save ]
            [ Form.summary v
            , FormLayout.grid 2
                [ Form.textInput v f.userName []
                , Form.textInput v f.email []
                ]
            , FormLayout.actions [ Layout.spacer, Button.view [ Button.primary, Button.submit ] "Create account" ]
            ]
        , Text.caption
            (case model.saved of
                Just account ->
                    "Created: " ++ account.userName ++ "."

                Nothing ->
                    "Nothing created yet."
            )
        ]


code : String
code =
    String.join "\n"
        [ "FormMsg inner ->"
        , "    let"
        , "        ( state, cmd ) ="
        , "            Form.update form inner model.form"
        , ""
        , "        name ="
        , "            String.trim (Form.get f.userName state)"
        , "    in"
        , "    if name /= String.trim (Form.get f.userName model.form) && String.length name >= 3 then"
        , "        ( { model | form = Form.awaiting f.userName state, saveWanted = False }"
        , "        , Cmd.batch [ Cmd.map FormMsg cmd, askName name ]"
        , "        )"
        , ""
        , "    else"
        , "        ( { model | form = state }, Cmd.map FormMsg cmd )"
        , ""
        , "-- the answer carries the name it was about; an answer about older text is dropped"
        , "NameAnswered name True ->"
        , "    saveIfWanted { model | form = Form.answered f.userName name (Ok ()) model.form }"
        , ""
        , "NameAnswered name False ->"
        , "    ( { model | form = Form.answered f.userName name (Err \"This user name is taken.\") model.form, saveWanted = False }, Cmd.none )"
        ]
