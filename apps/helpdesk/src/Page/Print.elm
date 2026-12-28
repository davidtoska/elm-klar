module Page.Print exposing (Doc, Msg(..), State, init, open, update, view)

{-| The print page of a ticket (screen 36, COMMON 1.19): the conversation without internal
notes, drawn without the shell and always in light mode. The Print button asks Main to
call the `printPage` port.
-}

import Api
import Context exposing (Context, Out(..))
import Copy
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D exposing (Decoder)
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Time


type alias Message =
    { author : String, kind : String, body : String, at : Time.Posix, files : List String }


type alias Doc =
    { id : Int
    , subject : String
    , status : String
    , priority : String
    , queue : String
    , assignee : String
    , customer : String
    , org : String
    , createdAt : Time.Posix
    , messages : List Message
    }


type alias State =
    { id : Int, doc : Remote Doc }


type Msg
    = Got (Result Remote.Problem Doc)
    | PrintNow
    | Retry


init : State
init =
    { id = 0, doc = Remote.NotAsked }


moment : Decoder Time.Posix
moment =
    D.map Time.millisToPosix D.int


decoder : Decoder Doc
decoder =
    D.map8 (\id subject status priority queue assignee customer org -> Doc id subject status priority queue assignee customer org)
        (D.field "id" D.int)
        (D.field "subject" D.string)
        (D.field "status" D.string)
        (D.field "priority" D.string)
        (D.field "queue" D.string)
        (D.field "assignee" D.string)
        (D.field "customer" D.string)
        (D.field "org" D.string)
        |> D.andThen
            (\partial ->
                D.map2 partial
                    (D.field "createdAt" moment)
                    (D.field "messages" (D.list (D.map5 Message (D.field "author" D.string) (D.field "kind" D.string) (D.field "body" D.string) (D.field "at" moment) (D.field "files" (D.list D.string)))))
            )


open : Context -> Int -> State -> ( State, Cmd Msg )
open context id state =
    ( { state | id = id, doc = Remote.refresh state.doc }
    , Api.get (Context.locale context) ("/api/print/ticket/" ++ String.fromInt id) decoder Got
    )


{-| The answer, and whether the person pressed Print (Main calls the port).
-}
update : Msg -> State -> ( State, Maybe Out, Bool )
update msg state =
    case msg of
        Got (Ok doc) ->
            ( { state | doc = Remote.settle state.doc (Ok doc) }, Nothing, False )

        Got (Err failure) ->
            ( { state | doc = Remote.settle state.doc (Err failure) }
            , if KlarApi.sessionEnded failure then
                Just SessionEnded

              else
                Nothing
            , False
            )

        PrintNow ->
            ( state, Nothing, True )

        Retry ->
            -- Main opens the page again.
            ( state, Nothing, False )


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.container [ Layout.padding 6, Layout.id "print-document" ]
        [ Layout.stack [ Layout.gap 4 ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "print-region", RemoteView.settings settings ]
                state.doc
                (document settings l)
            )
        ]


document : Settings -> Locale.Locale -> Doc -> List (Html Msg)
document settings l doc =
    let
        p nb en =
            Locale.pick l { nb = nb, en = en }
    in
    [ Html.div [ Attr.class "print-hide" ]
        [ Button.view [ Button.primary, Button.onClick PrintNow, Button.id "print-now", Button.settings settings ] (p "Skriv ut" "Print") ]
    , Text.title ("#" ++ String.fromInt doc.id ++ " " ++ doc.subject)
    , DescriptionList.view [ DescriptionList.settings settings, DescriptionList.columns 2 ]
        [ DescriptionList.text (p "Status" "Status") (Copy.statusName l doc.status)
        , DescriptionList.text (p "Prioritet" "Priority") (Copy.priorityName l doc.priority)
        , DescriptionList.text (p "Kø" "Queue") doc.queue
        , DescriptionList.text (p "Ansvarlig" "Assignee")
            (if doc.assignee == "" then
                "–"

             else
                doc.assignee
            )
        , DescriptionList.text (p "Kunde" "Customer") doc.customer
        , DescriptionList.text (p "Organisasjon" "Organisation") doc.org
        , DescriptionList.text (p "Opprettet" "Created") (Fmt.dateTime settings doc.createdAt)
        ]
    , Layout.stack [ Layout.gap 3 ]
        (List.map
            (\m ->
                Html.div [ Attr.class "print-row" ]
                    [ Text.strong (m.author ++ " - " ++ Fmt.dateTime settings m.at)
                    , Html.div [ Attr.style "white-space" "pre-wrap" ] [ Text.text m.body ]
                    , if List.isEmpty m.files then
                        Html.text ""

                      else
                        Text.caption (p "Vedlegg: " "Attachments: " ++ String.join ", " m.files)
                    ]
            )
            doc.messages
        )
    ]
