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
import Klar.Alert as Alert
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
import Klar.Theme as Theme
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
            ((if Remote.toMaybe model.detail |> Maybe.andThen (refusal ctx) |> (/=) Nothing then
                Html.text ""

              else
                Html.div [ Attributes.class "print-hide" ]
                    [ Button.view [ Button.primary, Button.icon Icon.print, Button.id "print-page", Button.onClick PrintClicked, Button.settings ctx.settings ]
                        (words "Skriv ut" "Print" lang)
                    ]
             )
                :: RemoteView.view [ RemoteView.id "print-confirmation-data", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                    model.detail
                    (\detail ->
                        case refusal ctx detail of
                            Just reason ->
                                [ reason ]

                            Nothing ->
                                [ document ctx detail ]
                    )
            )
        ]


{-| Why no confirmation is issued: the text of the document would not be true, or the viewer is
not the one to vouch for it. The person, a manager above and those who change the record are.
-}
refusal : Context -> Detail -> Maybe (Html Msg)
refusal ctx detail =
    let
        e =
            detail.employee

        name =
            e.firstName ++ " " ++ e.lastName

        note nb en =
            Just (Alert.view [ Alert.tone Theme.Info, Alert.id "no-confirmation", Alert.title (Ui.pick ctx "Ingen bekreftelse" "No confirmation"), Alert.settings ctx.settings ] (Ui.pick ctx nb en))
    in
    if e.status == "terminated" then
        if detail.terminationDate == "" then
            note (name ++ " er ikke lenger ansatt i Nordvik Group AS.") (name ++ " no longer works at Nordvik Group AS.")

        else
            note (name ++ " sluttet i Nordvik Group AS " ++ Ui.day ctx detail.terminationDate ++ ".") (name ++ " left Nordvik Group AS on " ++ Ui.day ctx detail.terminationDate ++ ".")

    else if e.state == "starting" then
        note (name ++ " begynner " ++ Ui.day ctx e.hireDate ++ ". Bekreftelsen kan skrives ut fra den dagen.") (name ++ " starts on " ++ Ui.day ctx e.hireDate ++ ". The confirmation can be printed from that day.")

    else if not detail.can.confirmPrinted then
        note "Bekreftelsen kan skrives ut av personen selv, lederne over og de som endrer ansattopplysninger." "The confirmation can be printed by the person, the managers above and those who change employee records."

    else
        Nothing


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
            ]
                -- What the viewer may not see is left out: "Not provided" would not be true.
                ++ List.filterMap identity
                    [ detail.terminationDate |> nonEmpty |> Maybe.map (date >> DescriptionList.text (words "Siste arbeidsdag" "Last day" lang))
                    , detail.ftePercent |> Maybe.map (\p -> DescriptionList.text (words "Stillingsprosent" "Employment share" lang) (String.fromInt p ++ " %"))
                    , detail.probationEnd |> Maybe.andThen nonEmpty |> Maybe.map (date >> DescriptionList.text (words "Prøvetid til" "Probation until" lang))
                    , detail.salaryMinor |> Maybe.map (money >> DescriptionList.text (words "Årslønn" "Annual salary" lang))
                    ]
    in
    Html.article [ Attributes.class "print-row" ]
        [ Layout.stack [ Layout.gap 6 ]
            [ Text.title "Nordvik Group AS"
            , Text.heading (words "Bekreftelse på ansettelse" "Employment confirmation" lang)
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
