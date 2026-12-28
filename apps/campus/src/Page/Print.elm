module Page.Print exposing (Model, Msg(..), init, update, view)

{-| The pages with no shell: one report card, every card of a group, a transcript,
an invoice and the statement of a payer. The host reads the
document of the address and draws it with its Print button, which asks Main for the `printPage` port.
-}

import Api.Billing as Billing
import Api.ReportCards as Data exposing (Card, Transcript)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Page.PrintFees
import Page.PrintKit as Kit
import Page.PrintReportCard
import Page.PrintTranscript
import Route exposing (Route)
import Ui exposing (Effect(..))


type Model
    = Cards (Remote (List Card))
    | StudentTranscript (Remote Transcript)
    | Invoice (Remote Billing.Document)
    | Statement (Remote Billing.Statement)
    | Nothing_


type Msg
    = GotCards (Result Remote.Problem (List Card))
    | GotTranscript (Result Remote.Problem Transcript)
    | GotInvoice (Result Remote.Problem Billing.Document)
    | GotStatement (Result Remote.Problem Billing.Statement)
    | Retry
    | PrintClicked


init : Context -> Route -> String -> ( Model, Cmd Msg )
init context route query =
    let
        ask path decoder toMsg =
            Ui.get context.settings path decoder toMsg
    in
    case route of
        Route.PrintReportCard id ->
            ( Cards Remote.Loading
            , ask
                ((if Context.can context "portal.read" then
                    "/api/portal/report-cards/"

                  else
                    "/api/report-cards/"
                 )
                    ++ String.fromInt id
                )
                Data.cardDecoder
                (Result.map List.singleton >> GotCards)
            )

        Route.PrintReportCards ->
            ( Cards Remote.Loading, ask ("/api/report-cards/print?" ++ query) Data.cardsDecoder GotCards )

        Route.PrintTranscript id ->
            ( StudentTranscript Remote.Loading, ask ("/api/students/" ++ String.fromInt id ++ "/transcript") Data.transcriptDecoder GotTranscript )

        Route.PrintInvoice id ->
            ( Invoice Remote.Loading
            , ask
                (if Context.can context "portal.read" then
                    "/api/portal/invoices/" ++ String.fromInt id

                 else
                    "/api/invoices/" ++ String.fromInt id ++ "/document"
                )
                Billing.documentDecoder
                GotInvoice
            )

        Route.PrintStatement id ->
            ( Statement Remote.Loading, ask ("/api/guardians/" ++ String.fromInt id ++ "/statement") Billing.statementDecoder GotStatement )

        _ ->
            ( Nothing_, Cmd.none )


update : Context -> Route -> String -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context route query msg model =
    case ( msg, model ) of
        ( GotCards result, Cards old ) ->
            Ui.settle old result |> (\( cards, effect ) -> ( Cards cards, Cmd.none, effect ))

        ( GotTranscript result, StudentTranscript old ) ->
            Ui.settle old result |> (\( transcript, effect ) -> ( StudentTranscript transcript, Cmd.none, effect ))

        ( GotInvoice result, Invoice old ) ->
            Ui.settle old result |> (\( document, effect ) -> ( Invoice document, Cmd.none, effect ))

        ( GotStatement result, Statement old ) ->
            Ui.settle old result |> (\( document, effect ) -> ( Statement document, Cmd.none, effect ))

        ( Retry, _ ) ->
            init context route query |> (\( next, cmd ) -> ( next, cmd, NoEffect ))

        _ ->
            ( model, Cmd.none, NoEffect )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        tx nb en =
            Locale.pick (Settings.locale settings) { nb = nb, en = en }

        remote value draw =
            Layout.stack []
                (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.id "print-loading", RemoteView.settings settings ] value (draw >> List.singleton))
    in
    case model of
        Cards cards ->
            remote cards
                (\list ->
                    Kit.frame settings
                        "print-card"
                        PrintClicked
                        (case list of
                            [] ->
                                [ Html.p [] [ Html.text (tx "Klassen har ingen vitnemål i terminen." "The group has no report cards in this term.") ] ]

                            [ one ] ->
                                [ Page.PrintReportCard.document settings "print-lines" one ]

                            _ ->
                                Html.p [ Attributes.class "print-hide", Attributes.id "print-count" ]
                                    [ Html.text (String.fromInt (List.length list) ++ tx " vitnemål, ett per side" " report cards, one per page") ]
                                    :: List.map (\card -> Page.PrintReportCard.document settings ("print-lines-" ++ String.fromInt card.id) card) list
                        )
                )

        StudentTranscript transcript ->
            remote transcript (\t -> Kit.frame settings "print-transcript" PrintClicked [ Page.PrintTranscript.document settings t ])

        Invoice document ->
            remote document (\d -> Kit.frame settings "print-invoice" PrintClicked [ Page.PrintFees.invoice settings d ])

        Statement document ->
            remote document (\d -> Kit.frame settings "print-statement" PrintClicked [ Page.PrintFees.statement settings d ])

        Nothing_ ->
            Html.text ""
