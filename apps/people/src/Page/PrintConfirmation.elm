module Page.PrintConfirmation exposing (Model, Msg, init, update, view)

{-| Employment confirmation (screen 35, COMMON 1.19): the company, the person, the job and
the terms the viewer may see, the date of issue and a signature line. No shell: `Main`
draws this route outside `AppShell`, in light mode whatever the person's mode is. The
Print button asks `Main` for the `printPage` port and is not printed.
-}

import Api exposing (Failure)
import Api.Employee exposing (Detail)
import Context exposing (Context, Out(..))
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Button as Button
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Ports
import Ui


type alias Model =
    { id : Int, detail : Remote Detail }


type Msg
    = Got (Result Failure Detail)
    | PrintClicked
    | Reload


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    ( { id = id, detail = Remote.Loading }, load ctx id )


load : Context -> Int -> Cmd Msg
load ctx id =
    Api.get (Ui.lang ctx) ("/api/employees/" ++ String.fromInt id) Api.Employee.detailDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Got result ->
            ( { model | detail = Ui.settle model.detail result }
            , Cmd.none
            , if Ui.expired result then
                [ SessionEnded ]

              else
                []
            )

        Reload ->
            ( { model | detail = Remote.Loading }, load ctx model.id, [] )

        PrintClicked ->
            ( model, Ports.printPage (), [] )


words : String -> String -> Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view ctx model =
    let
        lang =
            Ui.lang ctx
    in
    Html.main_ [ Attributes.id "print-confirmation", Attributes.style "max-width" "720px", Attributes.style "margin" "0 auto", Attributes.style "padding" "24px" ]
        [ Layout.stack [ Layout.gap 6 ]
            (Html.div [ Attributes.class "print-hide" ]
                [ Button.view [ Button.primary, Button.icon Icon.print, Button.id "print-page", Button.onClick PrintClicked, Button.settings ctx.settings ]
                    (words "Skriv ut" "Print" lang)
                ]
                :: RemoteView.view [ RemoteView.id "print-confirmation-data", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                    model.detail
                    (\detail -> [ document ctx detail ])
            )
        ]


document : Context -> Detail -> Html Msg
document ctx detail =
    let
        lang =
            Ui.lang ctx

        e =
            detail.employee

        date iso =
            Date.fromIso iso |> Maybe.map (Format.date lang) |> Maybe.withDefault iso

        issued =
            Settings.today ctx.settings |> Maybe.map (Format.date lang) |> Maybe.withDefault ""

        money minor =
            Ui.formatAmount lang (minor // 100) ++ " " ++ Maybe.withDefault "" detail.currency

        items =
            [ DescriptionList.text (words "Navn" "Name" lang) (e.firstName ++ " " ++ e.lastName)
            , DescriptionList.text (words "Ansattnummer" "Employee number" lang) e.number
            , DescriptionList.text (words "Stilling" "Job title" lang) e.title
            , DescriptionList.text (words "Avdeling" "Department" lang) e.departmentName
            , DescriptionList.text (words "Arbeidssted" "Location" lang) e.location
            , DescriptionList.text (words "Startdato" "Start date" lang) (date e.hireDate)
            , DescriptionList.maybe (words "Stillingsprosent" "Employment share" lang) (detail.ftePercent |> Maybe.map (\p -> String.fromInt p ++ " %"))
            , DescriptionList.maybe (words "Prøvetid til" "Probation until" lang) (detail.probationEnd |> Maybe.andThen nonEmpty |> Maybe.map date)
            , DescriptionList.maybe (words "Årslønn" "Annual salary" lang) (detail.salaryMinor |> Maybe.map money)
            ]
    in
    Html.article [ Attributes.class "print-row" ]
        [ Layout.stack [ Layout.gap 6 ]
            [ Text.heading "Nordvik Group AS"
            , Text.subheading (words "Bekreftelse på ansettelse" "Employment confirmation" lang)
            , Text.paragraph
                (words "Vi bekrefter at personen under er ansatt i Nordvik Group AS på vilkårene nedenfor."
                    "We confirm that the person below is employed by Nordvik Group AS on the terms below."
                    lang
                )
            , DescriptionList.view [ DescriptionList.columns 1, DescriptionList.bordered, DescriptionList.settings ctx.settings ] items
            , Html.div [ Attributes.class "print-row", Attributes.style "margin-top" "48px" ]
                [ Html.div [ Attributes.style "border-top" "1px solid currentColor", Attributes.style "width" "260px", Attributes.style "padding-top" "4px" ]
                    [ Text.muted (words "Underskrift, personalavdelingen" "Signature, People team" lang) ]
                , Text.muted (words "Utstedt " "Issued " lang ++ issued)
                ]
            ]
        ]


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.isEmpty text then
        Nothing

    else
        Just text
