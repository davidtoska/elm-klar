module Page.StudentNotes exposing (Model, Msg, init, loadIf, update, view)

{-| The Notes tab of a student (S26): a `Timeline` of the notes, newest first, and a small form to
add one (category, text, and for the office a "restricted" box). A restricted note is shown to the
office only: the server leaves it out for a homeroom teacher.
-}

import Api
import Api.Followups as Data exposing (Note)
import Context exposing (Context)
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , notes : Remote (List Note)
    , category : String
    , body : String
    , restricted : Bool
    , error : Maybe String
    , busy : Bool
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure (List Note))
    | Reload
    | Category String
    | BodyInput String
    | Restricted Bool
    | Add
    | Added (Result Api.Failure Int)


init : String -> Int -> Model
init nonce id =
    { id = id
    , notes = Remote.Loading
    , category = "pastoral"
    , body = ""
    , restricted = False
    , error = Nothing
    , busy = False
    , keys = Api.initKeys nonce
    }


path : Model -> String
path model =
    "/api/students/" ++ String.fromInt model.id ++ "/notes"


loadIf : Bool -> Context -> Model -> Cmd Msg
loadIf allowed context model =
    if allowed then
        load context model

    else
        Cmd.none


load : Context -> Model -> Cmd Msg
load context model =
    Ui.get context.settings (path model) Data.notesDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        Got result ->
            let
                ( notes, effect ) =
                    Ui.settle model.notes result
            in
            ( { model | notes = notes }, Cmd.none, effect )

        Reload ->
            ( { model | notes = Remote.refresh model.notes }, load context model, NoEffect )

        Category value ->
            ( { model | category = value }, Cmd.none, NoEffect )

        BodyInput value ->
            ( { model | body = value, error = Nothing }, Cmd.none, NoEffect )

        Restricted value ->
            ( { model | restricted = value }, Cmd.none, NoEffect )

        Add ->
            if model.busy then
                ( model, Cmd.none, NoEffect )

            else if String.isEmpty (String.trim model.body) then
                ( { model | error = Just (text locale "Skriv et notat." "Write a note.") }, Cmd.none, NoEffect )

            else
                let
                    ( key, keys ) =
                        Api.takeKey model.keys
                in
                ( { model | busy = True, keys = keys }
                , Api.request
                    { language = Context.language context.settings
                    , method = "POST"
                    , path = path model
                    , key = key
                    , body =
                        Just
                            (Encode.object
                                [ ( "category", Encode.string model.category )
                                , ( "body", Encode.string (String.trim model.body) )
                                , ( "restricted", Encode.bool model.restricted )
                                ]
                            )
                    , decoder = Decode.field "id" Decode.int
                    , toMsg = Added
                    }
                , NoEffect
                )

        Added (Ok _) ->
            ( { model | busy = False, body = "", restricted = False, keys = Api.settleKey (Ok ()) model.keys, notes = Remote.refresh model.notes }
            , load context model
            , NoEffect
            )

        Added (Err failure) ->
            ( { model
                | busy = False
                , keys = Api.settleKey (Err failure) model.keys
                , error =
                    Just
                        (if String.isEmpty failure.message then
                            text locale "Kunne ikke lagre." "Could not save."

                         else
                            Api.reason locale failure
                        )
              }
            , Cmd.none
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


categoryName : Locale -> String -> String
categoryName locale category =
    case category of
        "academic" ->
            text locale "Faglig" "Academic"

        "pastoral" ->
            text locale "Omsorg" "Pastoral"

        "behaviour" ->
            text locale "Atferd" "Behaviour"

        _ ->
            text locale "Kontakt" "Contact"


categories : List String
categories =
    [ "academic", "pastoral", "behaviour", "contact" ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        event note =
            Timeline.event ("note-" ++ String.fromInt note.id)
                note.at
                (categoryName locale note.category
                    ++ (if note.restricted then
                            tx " (kun kontoret)" " (office only)"

                        else
                            ""
                       )
                )
                |> Timeline.withAuthor note.author
                |> Timeline.withDescription note.body
                |> Timeline.withTone
                    (if note.restricted then
                        Theme.Warning

                     else
                        Theme.Neutral
                    )
    in
    Layout.stack [ Layout.gap 3 ]
        [ Layout.stack [ Layout.gap 2 ]
            [ SegmentedControl.view
                [ SegmentedControl.id "notes-category"
                , SegmentedControl.label (tx "Kategori" "Category")
                , SegmentedControl.options (List.map (\c -> SegmentedControl.option c (categoryName locale c)) categories)
                , SegmentedControl.selected model.category
                , SegmentedControl.onChange Category
                , SegmentedControl.settings settings
                ]
            , TextArea.view
                [ TextArea.id "notes-body"
                , TextArea.label (tx "Nytt notat" "New note")
                , TextArea.value model.body
                , TextArea.onInput BodyInput
                , TextArea.errorMaybe model.error
                , TextArea.rows 3
                , TextArea.maxLength 2000
                , TextArea.settings settings
                ]
            , if context.role == "administrator" || context.role == "registrar" then
                Checkbox.view
                    [ Checkbox.id "notes-restricted"
                    , Checkbox.label (tx "Kun for kontoret" "Office only")
                    , Checkbox.checked model.restricted
                    , Checkbox.onCheck Restricted
                    ]

              else
                Html.text ""
            , Button.view [ Button.id "notes-add", Button.primary, Button.loading model.busy, Button.onClick Add, Button.settings settings ] (tx "Legg til notat" "Add note")
            ]
        , Timeline.viewRemote
            [ Timeline.id "student-notes", Timeline.headingLevel 3, Timeline.onRetry Reload, Timeline.emptyTitle (tx "Ingen notater ennå" "No notes yet"), Timeline.settings settings ]
            (Remote.map (List.map event) model.notes)
        ]
